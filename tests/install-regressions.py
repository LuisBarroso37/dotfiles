"""Exercise installer logic and startup checks without installing packages."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]


class InstallRegressions(unittest.TestCase):
    def test_neovim_version_floor(self):
        linux = (ROOT / "install.linux.sh").read_text()
        minimum = re.search(r'^min_version\(\).*?^}$', linux, re.M | re.S)[0]
        result = subprocess.run(["bash", "-eu", "-c", minimum + "\nmin_version neovim\n"],
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "0.13.0")
        common = (ROOT / "install.common.sh").read_text()
        finish = re.search(r'^finish_install\(\).*?^}$', common, re.M | re.S)[0]
        for supported in (False, True):
            with self.subTest(supported=supported):
                script = r'''
nvim() { [[ "$*" == *'has("nvim-0.13")'* ]] && return "$STATUS"; }
run_shared_tail() { echo applied; }
verify_install() { :; }
print_next_steps() { :; }
''' + finish + "\nfinish_install\n"
                result = subprocess.run(["bash", "-eu", "-c", script],
                                        env=dict(os.environ, STATUS=str(int(not supported))),
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, int(not supported), result.stderr)
                self.assertEqual("applied" in result.stdout, supported)

    def test_macos_runner_font_directory(self):
        workflow = (ROOT / ".github/workflows/dotfiles.yml").read_text()
        setup = textwrap.dedent(workflow.rsplit("run: |\n", 1)[1])
        setup = setup.split("# Public downloads", 1)[0]
        setup = setup.replace("bash tests/prepare-macos-runner.sh", ":")
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / "runner home"
            home.mkdir()
            env = dict(os.environ, HOME=str(home), RUNNER_TEMP=directory, HOMEBREW_CASK_OPTS="")
            script = setup + '\nprintf "%s\\n%s\\n%s\\n" "$HOME" "$XDG_CONFIG_HOME" "$HOMEBREW_CASK_OPTS"\n'
            result = subprocess.run(["bash", "-eu", "-c", script], env=env,
                                    capture_output=True, text=True, check=True)
            isolated_home, config, cask_options = result.stdout.splitlines()
            self.assertNotEqual(isolated_home, str(home))
            self.assertEqual(config, isolated_home + "/.config")
            self.assertEqual(cask_options, "--fontdir=/Library/Fonts")

    def test_macos_runner_openssl_backup(self):
        source = (ROOT / "tests/prepare-macos-runner.sh").read_text()
        function = re.search(r'^prepare_macos_runner\(\).*?^}$', source, re.M | re.S)[0]
        for state in ("absent", "unmanaged", "managed", "directory"):
            with self.subTest(state=state), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "bin").mkdir()
                command = root / "bin/openssl"
                if state == "unmanaged":
                    command.write_text("original binary")
                if state == "managed":
                    library = root / "Cellar/openssl@4/library"
                    library.parent.mkdir(parents=True)
                    library.write_text("keep this library")
                    command.symlink_to(library)
                if state == "directory":
                    command.mkdir()
                script = r'''
uname() { echo Darwin; }
brew() {
  case "$1" in
    --prefix) echo "$RUNNER_TEMP" ;;
    list) printf '%s\n' jq openssl@4 ;;
    unlink) [ "$2" = openssl@4 ]; if [ -L "$RUNNER_TEMP/bin/openssl" ]; then rm "$RUNNER_TEMP/bin/openssl"; fi ;;
    tap) printf '%s\n' aws/tap azure/bicep hashicorp/tap ;;
    untap) [ "$2" = --force ]; case "$3" in aws/tap|azure/bicep|hashicorp/tap) : ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
}
''' + function + "\nprepare_macos_runner\n"
                env = dict(os.environ, RUNNER_OS="macOS", RUNNER_TEMP=directory)
                result = subprocess.run(["bash", "-eu", "-c", script], env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, int(state == "directory"), result.stderr)
                backups = list(root.glob("dotfiles-openssl.*/openssl"))
                self.assertEqual(len(backups), int(state == "unmanaged"))
                if state == "unmanaged":
                    self.assertEqual(backups[0].read_text(), "original binary")
                if state == "managed":
                    self.assertEqual(library.read_text(), "keep this library")

    def test_desktop_download_checksums(self):
        source = (ROOT / "install.linux.sh").read_text()
        function = re.search(r'^download_desktop_asset\(\).*?^}$', source, re.M | re.S)[0]
        for state in ("valid", "mismatch", "missing", "unsafe-url", "http-error"):
            with self.subTest(state=state), tempfile.TemporaryDirectory() as directory:
                script = r'''
gh_api_get() { printf 'fixture\n%s' "$HTTP_STATUS"; }
jq() { case "$*" in *browser_download_url*) echo "$ASSET_URL" ;; *) echo "$DIGEST" ;; esac; }
curl() { printf 'download' >"$3"; }
sha256sum() { cat >/dev/null; return "$CHECKSUM_STATUS"; }
''' + function + '\ndownload_desktop_asset example/repo v1 font.zip "$DEST"\n'
                env = dict(os.environ, DIGEST="" if state == "missing" else "sha256:" + "a" * 64,
                           ASSET_URL="https://example.invalid/asset" if state == "unsafe-url" else
                           "https://github.com/example/repo/releases/download/v1/font.zip",
                           HTTP_STATUS="403" if state == "http-error" else "200",
                           CHECKSUM_STATUS="1" if state == "mismatch" else "0",
                           DEST=str(Path(directory) / "asset"))
                result = subprocess.run(["bash", "-eu", "-c", script], env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, state == "valid", result.stderr)

    def test_github_token_headers(self):
        source = (ROOT / "install.linux.sh").read_text()
        token_setup = re.search(r'^GH_API_TOKEN=.*?^GH_RATE_LIMITED=[^\n]*$', source, re.M | re.S)[0]
        request = re.search(r'^gh_api_get\(\).*?^}$', source, re.M | re.S)[0]
        script = r'''
gh() { return 1; }
''' + token_setup + "\n" + request + r'''
[ "$GH_API_TOKEN" = "$EXPECTED_TOKEN" ]
curl() {
  if [ -n "$EXPECTED_TOKEN" ]; then
    [ "$4" = --config ] && [ "$5" = - ]
    IFS= read -r header
    [ "$header" = "header = \"Authorization: Bearer $EXPECTED_TOKEN\"" ]
  else
    [ "$4" = https://example.invalid ]
  fi
}
gh_api_get https://example.invalid
'''
        for token, accepted in (
            ("ghp_example123", True),
            ("ghs_123_eyJhbGciOiJSUzI1NiJ9.payload-with_underscore.signature", True),
            ('bad"token', False), ("bad\\token", False),
            ("bad token", False), ("bad\nheader", False), ("bad\rheader", False),
        ):
            with self.subTest(accepted=accepted):
                env = dict(os.environ, GITHUB_TOKEN=token, EXPECTED_TOKEN=token if accepted else "")
                result = subprocess.run(["bash", "-eu", "-c", script], env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn(token, result.stdout + result.stderr)

    @unittest.skipUnless(shutil.which("nvim"), "Neovim is not installed yet")
    def test_plugin_checkouts(self):
        runner = (ROOT / "tests/install-neovim-plugins.sh").read_text()
        lua = re.search(r"<<'LUA'\n(.*?)\nLUA", runner, re.S)[1]
        for state in ("fresh", "complete", "missing", "interrupted", "modified", "untracked", "fetch-failure"):
            with self.subTest(state=state), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)

                def git(*args):
                    return subprocess.check_output(["git", *map(str, args)], text=True,
                                                   stderr=subprocess.STDOUT).strip()

                source = root / "fixture-source"
                git("init", source)
                (source / "plugin.lua").write_text("return {}\n")
                git("-C", source, "add", ".")
                git("-C", source, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                    "-c", "commit.gpgsign=false", "commit", "-m", "Fixture")
                rev = git("-C", source, "rev-parse", "HEAD")
                config = root / ".config/nvim"
                (config / "lua/config").mkdir(parents=True)
                plugins = {}
                for name in ("one", "two"):
                    src = f"https://example.invalid/{name}.git"
                    plugins[name] = {"src": src, "rev": rev}
                    checkout = root / f".local/share/nvim/site/pack/core/opt/{name}"
                    if state == "fresh" or (name == "one" and state in ("missing", "fetch-failure")):
                        continue
                    args = ["clone", "--quiet"]
                    if name == "one" and state in ("interrupted", "untracked"):
                        args.append("--no-checkout")
                    git(*args, source, checkout)
                    git("-C", checkout, "remote", "set-url", "origin", src)
                    if name == "one" and state == "modified":
                        (checkout / "plugin.lua").write_text("user changes\n")
                    if name == "one" and state == "untracked":
                        (checkout / "notes.txt").write_text("user notes\n")
                lock = root / "home/private_dot_config/nvim/nvim-pack-lock.json"
                lock.parent.mkdir(parents=True)
                lock.write_text(json.dumps({"plugins": plugins}))
                (config / lock.name).write_text(lock.read_text())
                (config / "lua/config/pack.lua").write_text(
                    "vim.pack.add({{name='one',src='https://example.invalid/one.git'},"
                    "{name='two',src='https://example.invalid/two.git'}}, {confirm=false})")
                # Use local Git objects for fetches, while preserving the declared origin.
                (root / "bin").mkdir()
                wrapper = root / "bin/git"
                wrapper.write_text('''#!/usr/bin/env bash
if [ "$3" = fetch ]; then
  if [ "$FORCE_FETCH_FAILURE" = 1 ]; then exit 1; fi
  exec "$REAL_GIT" -C "$2" fetch --quiet --depth=1 "$FIXTURE_SOURCE" "$7"
fi
exec "$REAL_GIT" "$@"
''')
                wrapper.chmod(0o755)
                mock = "vim.pack.add = function() error('unexpected batch download') end\n"
                env = dict(os.environ, HOME=directory, XDG_CONFIG_HOME=str(root / ".config"),
                           XDG_DATA_HOME=str(root / ".local/share"),
                           PATH=str(root / "bin") + ":" + os.environ["PATH"],
                           REAL_GIT=shutil.which("git"), FIXTURE_SOURCE=str(source),
                           FORCE_FETCH_FAILURE="1" if state == "fetch-failure" else "0")
                env.pop("NVIM_APPNAME", None)
                result = subprocess.run(["nvim", "--headless", "-u", "NONE", "-i", "NONE",
                                         "-l", "/dev/stdin", directory], input=mock + lua, env=env,
                                        capture_output=True, text=True, timeout=30)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, int(state in ("modified", "untracked", "fetch-failure")), output)
                if state != "fetch-failure":
                    for name in ("one", "two"):
                        self.assertEqual(output.count("Provisioning " + name), 1, output)
                self.assertEqual("Preserved interrupted clone" in output, state == "interrupted")
                one = root / ".local/share/nvim/site/pack/core/opt/one"
                if state == "interrupted":
                    backups = list((one.parent.parent / "interrupted").glob("one-*"))
                    self.assertEqual(len(backups), 1)
                    self.assertTrue((backups[0] / ".git").is_dir())
                if state in ("fresh", "missing", "interrupted"):
                    self.assertEqual((one / "plugin.lua").read_text(), "return {}\n")
                if state == "fetch-failure":
                    self.assertIn("cannot fetch locked plugin: one", output)
                    self.assertFalse(one.exists())
                    self.assertEqual(len(list((one.parent.parent / "downloads").glob("one-*/.git"))), 1)
                if state == "modified":
                    self.assertEqual((one / "plugin.lua").read_text(), "user changes\n")
                if state == "untracked":
                    self.assertEqual((one / "notes.txt").read_text(), "user notes\n")

    def test_worktrunk_runtime_fallback(self):
        shared = (ROOT / "install.common.sh").read_text()
        linux = (ROOT / "install.linux.sh").read_text()
        functions = "\n".join(
            re.search(rf"^{name}\(\).*?^}}$", source, re.M | re.S)[0]
            for source, name in ((shared, "tool_bins"), (shared, "bin_name"),
                                 (shared, "have_tool"), (linux, "tool_ok"),
                                 (linux, "install_tool"))
        )
        script = functions + r'''
LOG=/dev/null; PM=pacman; FAILED_PKGS=""; MISSING=(); calls=""; WT_STATUS=139
wt() { return "$WT_STATUS"; }
zsh() { return 139; }
pkg_name() { echo "$1"; }; min_version() { :; }
pm_install() { calls+="native "; }
aur_name() { echo "$1"; }; aur_install() { calls+="aur "; return 1; }
gh_release_repo() { echo max-sixty/worktrunk; }
# A present but crashing Worktrunk must reach the release fallback.
if have_tool worktrunk; then exit 1; fi
have_tool zsh
gh_release_install() { calls+="release "; WT_STATUS=0; }
install_tool worktrunk
[ "$calls" = "native aur release " ]
have_tool worktrunk
[ ${#MISSING[@]} -eq 0 ]
# A working binary stays installed. Failed replacement stays unusable.
calls=""; install_tool worktrunk; [ -z "$calls" ]
WT_STATUS=139
gh_release_install() { calls+="release "; return 1; }
install_tool worktrunk
[ ${#MISSING[@]} -eq 1 ]
if have_tool worktrunk; then exit 1; fi
'''
        result = subprocess.run(["bash", "-eu", "-c", script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_zsh_startup_failures(self):
        source = (ROOT / "check.sh").read_text()
        probe = re.search(r"^if command -v zsh.*?^fi$", source, re.M | re.S)[0]
        script = r'''
TIMEOUT_BIN=""; QUICK=1
zsh() { :; }
in_pty() { printf '%s' "$PROBE_OUTPUT"; return "$PROBE_STATUS"; }
ok() { echo "OK:$*"; }; fail() { echo "FAIL:$*"; }
warn() { echo "WARN:$*"; }; skip() { :; }
''' + probe
        for output, status, expected in (
            ("", 0, "OK:zsh -i starts clean"),
            ("startup notice", 0, "WARN:zsh interactive startup was not silent"),
            ("parse error", 0, "FAIL:zsh interactive startup reported errors"),
            ("qemu: uncaught target signal 11 (Segmentation fault) - core dumped", 0,
             "FAIL:zsh interactive startup reported errors"),
            ("Bus error", 0, "FAIL:zsh interactive startup reported errors"),
            ("Illegal instruction", 0, "FAIL:zsh interactive startup reported errors"),
            ("Aborted (core dumped)", 0, "FAIL:zsh interactive startup reported errors"),
            ("", 139, "FAIL:zsh -i exited 139"),
        ):
            with self.subTest(output=output, status=status):
                env = dict(os.environ, PROBE_OUTPUT=output, PROBE_STATUS=str(status))
                result = subprocess.run(["bash", "-c", script], env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(expected, result.stdout)

    @unittest.skipUnless(shutil.which("tmux"), "tmux is not installed yet")
    def test_tmux_config_check(self):
        source = (ROOT / "check.sh").read_text()
        probe = re.search(r"^tmux_config_check\(\) \(.*?^\)$", source, re.M | re.S)[0]
        script = probe + '\ntmux_config_check "$1"\n'
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "tmux.conf"
            marker = Path(directory) / "ran"
            for text, expected in (
                ("set -g status-position top\n", ""),
                ("not-a-tmux-command\n", "unknown command"),
                ('''run-shell 'touch "$RUN_MARKER"'\n''', ""),
            ):
                with self.subTest(text=text):
                    config.write_text(text)
                    result = subprocess.run(["bash", "-c", script, "test", str(config)],
                                            env=dict(os.environ, RUN_MARKER=str(marker)),
                                            capture_output=True, text=True, timeout=10)
                    output = result.stdout + result.stderr
                    if expected:
                        self.assertNotEqual(result.returncode, 0, output)
                        self.assertIn(expected, output)
                    else:
                        self.assertEqual(result.returncode, 0, output)
                        self.assertEqual(output, "")
                    self.assertFalse(marker.exists(), "The syntax check ran a tmux command")

    def test_neovim_pack_ready(self):
        source = (ROOT / "check.sh").read_text()
        ready = re.search(r"^nvim_pack_ready\(\) \(.*?^\)$", source, re.M | re.S)[0]
        script = r'''
nvim_config="$1/config"; pack_dir="$1/pack"
nvim_pack_specs() { echo 'fixture https://example.invalid/fixture.git'; }
nvim_lock_entries() { echo 'fixture https://example.invalid/fixture.git abc'; }
''' + ready + "\nnvim_pack_ready\n"
        for layout in ("checkout", "worktree", "symlink"):
            with self.subTest(layout=layout), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                config = root / "config/lua/config"
                config.mkdir(parents=True)
                (config / "pack.lua").touch()
                pack = root / "pack"
                pack.mkdir()
                checkout = pack / "fixture"
                checkout_dir = root / "fixture" if layout == "symlink" else checkout
                checkout_dir.mkdir()
                if layout == "worktree":
                    (checkout_dir / ".git").write_text("gitdir: ../../repo/.git/worktrees/fixture\n")
                else:
                    (checkout_dir / ".git").mkdir()
                if layout == "symlink":
                    checkout.symlink_to(checkout_dir)
                result = subprocess.run(["bash", "-uo", "pipefail", "-c", script, "test", directory],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, int(layout == "symlink"), result.stderr)

    def test_neovim_plugin_load_probe(self):
        source = (ROOT / "check.sh").read_text()
        probe = re.search(r'^  if \[ "\$QUICK" -eq 1 \]; then\n    skip "nvim plugin-load probe".*?^  fi$',
                          source, re.M | re.S)[0]
        script = r'''
QUICK=0; TIMEOUT_BIN=fixture
in_pty() { printf '%s\n' "$PROBE_OUTPUT" >"$NVIM_PROBE_OUT"; return "$PROBE_STATUS"; }
ok() { echo "OK:$*"; }; fail() { echo "FAIL:$*"; }
detail() { :; }; pkill() { :; }
''' + probe
        for status, output, expected in (
            (0, "PROBE-COMPLETED", "OK:nvim loads without errors (pty, plugins loaded)"),
            (0, "PROBE-COMPLETED\nE1568: Terminal did not respond to DSR request for 'background' color.",
             "OK:nvim loads without errors (pty, plugins loaded)"),
            (0, "PROBE-COMPLETED\nE5113: Plugin failed while handling E1568",
             "FAIL:nvim reported errors on load"),
            (1, "PROBE-COMPLETED", "FAIL:nvim plugin-load probe exited 1"),
            (124, "PROBE-COMPLETED", "FAIL:nvim did not exit within 60s (config may be prompting or hung)"),
            (0, "", "FAIL:nvim probe never completed (exit 0) — it did not reach its own exit path"),
        ):
            with self.subTest(status=status, output=output):
                env = dict(os.environ, PROBE_OUTPUT=output, PROBE_STATUS=str(status))
                result = subprocess.run(["bash", "-uo", "pipefail", "-c", script], env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.splitlines()[0], expected, result.stdout)

    @unittest.skipUnless(shutil.which("starship"), "Starship is not installed yet")
    def test_starship_config_check(self):
        source = (ROOT / "check.sh").read_text()
        probe = re.search(r'^    s_conf=.*?^    fi$', source, re.M | re.S)[0]
        script = r'''
fresh="$1"
ok() { echo "OK:$*"; }; fail() { echo "FAIL:$*"; }
if [ "$2" = "silent failure" ]; then starship() { return 1; }; fi
''' + probe
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for case, config, expected in (
                ("valid", "add_newline = true\n", "OK:starship accepts its config"),
                ("unknown key", "made_up_option = true\n", "FAIL:starship config validation failed"),
                ("silent failure", "add_newline = true\n", "FAIL:starship config validation failed"),
                ("missing", None, "FAIL:fresh install is missing starship.toml"),
            ):
                with self.subTest(case=case):
                    fresh = root / case
                    target = fresh / "home/.config/starship.toml"
                    target.parent.mkdir(parents=True)
                    if config is not None:
                        target.write_text(config)
                    env = dict(os.environ, STARSHIP_CACHE=str(root / "terminal-cache"), STARSHIP_LOG="error")
                    if case == "unknown key":
                        # The probe must still see the warning after the terminal logs it once.
                        logged = subprocess.run(["starship", "print-config"], stdout=subprocess.DEVNULL,
                                                stderr=subprocess.PIPE, text=True, check=True, timeout=10,
                                                env=dict(env, STARSHIP_CONFIG=str(target), STARSHIP_LOG="warn"))
                        self.assertIn("Unknown key", logged.stderr)
                    result = subprocess.run(["bash", "-c", script, "test", str(fresh), case],
                                            env=env, capture_output=True, text=True, timeout=10)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn(expected, result.stdout)
                    if case == "unknown key":
                        self.assertIn("Unknown key", result.stdout)

    def test_shellcheck_exit_status(self):
        source = (ROOT / "check.sh").read_text()
        probe = re.search(r'^if command -v shellcheck .*?^fi$', source, re.M | re.S)[0]
        script = r'''
sc_files=("rendered path/script.sh")
shellcheck() {
  [ "$#" -eq 4 ] && [ "$4" = "rendered path/script.sh" ] || return 2
  return "$SHELLCHECK_STATUS"
}
ok() { echo "OK:$*"; }; fail() { echo "FAIL:$*"; }
''' + probe
        for status, expected in (
            (0, "OK:shellcheck clean at severity ≥ warning (1 files)"),
            (1, "FAIL:shellcheck failed (exit 1)"),
        ):
            with self.subTest(status=status):
                result = subprocess.run(["bash", "-c", script], capture_output=True, text=True,
                                        env=dict(os.environ, SHELLCHECK_STATUS=str(status)), timeout=10)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), expected)

    def test_native_batch(self):
        source = (ROOT / "install.linux.sh").read_text()
        functions = "\n".join(
            re.search(rf"^{name}\(\).*?^}}$", source, re.M | re.S)[0]
            for name in ("pkg_name", "install_native_batch")
        )
        for manager, expected in (
            ("apt", "xz-utils ncurses-bin ncurses-term"),
            ("dnf", "xz ncurses"),
            ("pacman", "xz ncurses"),
        ):
            for batch_fails in (False, True):
                with self.subTest(manager=manager, batch_fails=batch_fails):
                    script = functions + r'''
PM="$1"; BATCH_FAIL="$2"; LOG=/dev/null
exec 3>&1
available() { printf '%s\n' xz-utils xz ncurses-bin ncurses-term ncurses; }
apt-cache() { available; }; pacman() { available; }
dnf() { [ "$4" = '%{name}\n' ] || return 1; available; }
have_tool() { [ "$1" = neovim ]; }
pm_install() { printf 'PACKAGES:%s\n' "$*" >&3; return "$BATCH_FAIL"; }
install_native_batch neovim xz ncurses unavailable
'''
                    result = subprocess.run(
                        ["bash", "-eu", "-c", script, "test", manager, str(int(batch_fails))],
                        capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.count("PACKAGES:"), 1)
                    self.assertIn("PACKAGES:" + expected + "\n", result.stdout)
                    self.assertEqual("retrying missing tools" in result.stderr, batch_fails)

    def test_individual_fallbacks(self):
        source = (ROOT / "install.linux.sh").read_text()
        function = re.search(r"^install_tool\(\).*?^}$", source, re.M | re.S)[0]
        script = function + r'''
LOG=/dev/null; PM=apt; FAILED_PKGS=""; MISSING=(); ready=""; calls=""
pkg_name() { echo "$1"; }
bin_name() { echo bash; }
min_version() { :; }
tool_ok() { [ "$ready" = "$1" ]; }
pm_install() { calls+="native "; return 1; }
aur_name() { echo "$1"; }
aur_install() { calls+="aur "; return 1; }
gh_release_repo() { echo example/repo; }
gh_release_install() { calls+="release "; ready="$1"; }
install_tool unavailable
[ "$calls" = "native aur release " ]
[ ${#MISSING[@]} = 0 ]
[ -z "$FAILED_PKGS" ]
'''
        result = subprocess.run(["bash", "-eu", "-c", script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_neovim_version_fallback(self):
        shared = (ROOT / "install.common.sh").read_text()
        linux = (ROOT / "install.linux.sh").read_text()
        functions = "\n".join(
            re.search(rf"^{name}\(\).*?^}}$", source, re.M | re.S)[0]
            for source, names in (
                (shared, ("tool_bins", "bin_name", "have_tool")),
                (linux, ("pkg_name", "aur_name", "gh_release_repo", "min_version",
                         "tool_version", "version_ge", "tool_ok", "install_tool")),
            )
            for name in names
        )
        script = functions + r'''
LOG=/dev/null; PM=apt; FAILED_PKGS=""; MISSING=(); calls=()
version="$1"; replacement="$2"
nvim() { [ "$1" = --version ] && printf 'NVIM v%s\nBuild type: Release\n' "$version"; }
pm_install() { calls+=(native); return 1; }
aur_install() { calls+=(aur); return 1; }
gh_release_install() { [ "$1" = neovim ] || return 1; calls+=(release); version="$replacement"; }
install_tool neovim
printf 'calls:%s\nmissing:%s\nfailed:%s\n' "${calls[*]-}" "${MISSING[*]-}" "${FAILED_PKGS# }"
'''
        for installed, replacement, calls, failure in (
            ("0.12.3", "0.13.0", "release", ""),
            ("0.13.0", "0.13.1", "", ""),
            ("0.13.1", "0.13.0", "", ""),
            ("0.12.3", "0.12.4", "release", "neovim"),
        ):
            with self.subTest(installed=installed, replacement=replacement):
                result = subprocess.run(["bash", "-eu", "-c", script, "test", installed, replacement],
                                        capture_output=True, text=True)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output)
                self.assertEqual(result.stdout.splitlines()[-3:],
                                 [f"calls:{calls}", f"missing:{failure}", f"failed:{failure}"], output)

    def test_plugin_retries(self):
        for succeed_on, expected_attempts, expected_status in ((3, 3, 0), (4, 3, 1), (1, 1, 0)):
            with self.subTest(succeed_on=succeed_on), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "tests").mkdir()
                (root / "bin").mkdir()
                config = root / ".config/nvim"
                config.mkdir(parents=True)
                lock = root / "home/private_dot_config/nvim/nvim-pack-lock.json"
                lock.parent.mkdir(parents=True)
                lock.write_text('{"plugins":{}}\n')
                (config / lock.name).write_text(lock.read_text())
                runner = root / "tests/install-neovim-plugins.sh"
                runner.write_text((ROOT / "tests/install-neovim-plugins.sh").read_text())
                nvim = root / "bin/nvim"
                nvim.write_text('''#!/usr/bin/env bash
cat >/dev/null
count=0
[ ! -f "$HOME/attempts" ] || count=$(cat "$HOME/attempts")
count=$((count + 1)); echo "$count" >"$HOME/attempts"
if [ "$count" -lt "$SUCCEED_ON" ]; then
  echo 'changed by partial download' >"$XDG_CONFIG_HOME/nvim/nvim-pack-lock.json"
  exit 1
fi
[ "$(<"$HOME/home/private_dot_config/nvim/nvim-pack-lock.json")" = "$(<"$XDG_CONFIG_HOME/nvim/nvim-pack-lock.json")" ]
''')
                nvim.chmod(0o755)
                env = dict(os.environ, HOME=directory, XDG_CONFIG_HOME=str(root / ".config"),
                           PATH=str(root / "bin") + ":" + os.environ["PATH"], SUCCEED_ON=str(succeed_on))
                env.pop("NVIM_APPNAME", None)
                result = subprocess.run(["bash", str(runner)], env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, expected_status, result.stderr)
                self.assertEqual(int((root / "attempts").read_text()), expected_attempts)
                self.assertEqual((config / lock.name).read_text(), lock.read_text())
                (config / lock.name).write_text("existing drift")
                result = subprocess.run(["bash", str(runner)], env=env, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(int((root / "attempts").read_text()), expected_attempts)
                self.assertEqual((config / lock.name).read_text(), "existing drift")


if __name__ == "__main__":
    unittest.main()
