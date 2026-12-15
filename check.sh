#!/usr/bin/env bash
# check.sh — the pass/fail gate for this repo's health criteria.
#
# Why this exists: "review the dotfiles for anything that could be better" has no
# passing state, so every review of that shape returns a non-empty list whether
# or not anything is actually wrong. This script is the half of that question
# that CAN pass. Everything here is binary and mechanical: it either exits 0 or
# it names a specific broken thing. Judgement calls — dead config, deprecated
# keys, whether a design could be simpler — these are not scriptable and belong
# in a review session, not in an automated gate.
#
# Deliberately NOT duplicated here:
#   * binary + config-reachability checks → install.common.sh's verify_install
#     already does them; this script sources and calls it rather than restating
#     it, so the two can never drift apart.
#
# Every list is DERIVED from the repo at run time. A list hardcoded here goes
# stale silently and then reports healthy things as broken, which is worse than
# not checking at all.
#
# Usage:
#   ./check.sh              all checks
#   ./check.sh --offline    skip the checks that need the network
#   ./check.sh --quick      skip network + the slow editor/startup probes
#   ./check.sh -v           show output from probes that passed
#
# Exit status: 0 = every check passed (warnings allowed), 1 = at least one FAIL.

set -uo pipefail

# Normally the repo is this script's own directory, so the gate works from a
# clone anywhere. Overridable so it can be run against a repo it does not sit in.
: "${DOTFILES:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
export DOTFILES

OFFLINE=0
QUICK=0
VERBOSE=0
for arg in "$@"; do
  case "$arg" in
    --offline) OFFLINE=1 ;;
    --quick)   QUICK=1; OFFLINE=1 ;;
    -v|--verbose) VERBOSE=1 ;;
    -h|--help) sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "check.sh: unknown option '$arg' (try --help)" >&2; exit 2 ;;
  esac
done

# ---------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------

if [ -t 1 ]; then
  C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_FAIL=$'\033[31m'
  C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'; C_OFF=$'\033[0m'
else
  C_OK=''; C_WARN=''; C_FAIL=''; C_DIM=''; C_BOLD=''; C_OFF=''
fi

FAILS=0
WARNS=0
SKIPS=0
# Failure messages are also collected, so the closing summary can restate them.
# The output of this script is routinely read through `| tail`, and a run whose
# ✗ line scrolled out of view is a failure you cannot act on — that happened,
# and cost the diagnosis of a one-in-ten flake that has not recurred since.
FAILED_CHECKS=()

criterion() { printf '\n%s%s%s\n' "$C_BOLD" "$1" "$C_OFF"; }
ok()   { printf '  %s✓%s %s\n' "$C_OK" "$C_OFF" "$1"; }
warn() { printf '  %s!%s %s\n' "$C_WARN" "$C_OFF" "$1"; WARNS=$((WARNS + 1)); }
fail() { printf '  %s✗%s %s\n' "$C_FAIL" "$C_OFF" "$1"; FAILS=$((FAILS + 1)); FAILED_CHECKS+=("$1"); }
# `${2:-}` is deliberate, not defensive noise. Under `set -u` an unbound $2 is
# FATAL in a non-interactive shell: the whole script dies at the call site with
# `$2: unbound variable`, no verdict printed. That is exactly what a one-argument
# `skip "…"` did on every non-Darwin machine — C5 through C9 never ran and the
# gate exited nonzero for a reason unrelated to the repo's health. A reporting
# helper must never be able to kill the run it is reporting on.
skip() { printf '  %s- %s (skipped: %s)%s\n' "$C_DIM" "$1" "${2:-no reason given}" "$C_OFF"; SKIPS=$((SKIPS + 1)); }
detail() { [ "$VERBOSE" -eq 1 ] && printf '    %s%s%s\n' "$C_DIM" "$1" "$C_OFF"; return 0; }

# Run a command in a pseudo-terminal. TUI apps gate real work on UIEnter, so a
# headless run reports plugins as unloaded on a perfectly healthy config — the
# probe has to look like a terminal or it answers a different question than the
# one asked. The two `script` invocations are not compatible between platforms.
# stdin is redirected from /dev/null, and that is the whole ballgame on macOS:
# script(1) calls tcgetattr on its OWN stdin before it runs anything, so when it
# inherits something that isn't a terminal-like fd — a socket, as happens under an
# agent harness, cron, or some CI runners — it dies with
#   script: tcgetattr/ioctl: Operation not supported on socket
# and exits 1 having never started the command. The probe then looked like the
# thing it was probing had failed: C2 reported "zsh -i exited 1" on a healthy
# shell, and the nvim probe silently produced no output. Both presented as
# intermittent, because whether stdin happened to be a socket varied per
# invocation — /dev/null and pipes both work fine, which is why most runs passed.
# Pinning stdin makes the probes independent of however they were invoked.
in_pty() {
  if [ "$(uname -s)" = "Darwin" ]; then
    # -e: propagate the child's exit status (supported on macOS script since
    # Monterey; without it $? is always 0 — hung-process checks never fire).
    script -qe /dev/null "$@" </dev/null 2>&1
  else
    script -qec "$*" /dev/null </dev/null 2>&1
  fi
}

# A gate that can hang is a gate nobody runs, but bounding a pty probe took two
# tries to get right and both failures are worth keeping written down.
#
# First: do NOT background `script` and poll it. Backgrounding puts it in a
# background process group, where touching the tty raises SIGTTIN and STOPS the
# process — it never exits, so a poll-and-kill watchdog reports a hang on a config
# that is perfectly healthy. (Observed: nvim "did not exit within 60s"
# backgrounded, exit 0 in the foreground.) The pty command always runs in the
# FOREGROUND.
#
# Second: the timeout goes INSIDE the pty, not around it. A `guarded()` wrapper
# that ran `timeout <secs> in_pty …` could never work — timeout(1) is an external
# binary and execve's its argument, so a shell function is unresolvable and it
# died with 127. That is not 124, so callers checking only for the timeout status
# fell through to their success branch and passed a probe that never started. Each
# probe therefore builds its own argv with the timeout as the innermost command;
# `script` runs it through sh, which resolves a real binary fine.
#
# macOS ships no timeout; coreutils provides gtimeout. Without either, the probes
# still self-terminate — the nvim probe quits itself, `zsh -i -c exit` exits on its
# own — so the only thing lost is protection against a config that blocks on input.
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"

# ---------------------------------------------------------------------------
# Derived inventories — computed, never written down
# ---------------------------------------------------------------------------

cd "$DOTFILES" || { echo "check.sh: cannot cd to $DOTFILES" >&2; exit 2; }

# The formulae install.sh installs, read out of its `_formulae=( … )` array.
# sed per line, NOT `tr -d '[:space:]'` — tr has no concept of lines and eats the
# newlines too, collapsing 24 formulae into one 200-character token that then
# "resolves to no binary". One word-list, one line each.
BREW_PKGS="$(awk '/^_formulae=\(/{f=1;next} f&&/^\)/{exit} f{print}' install.sh \
  | sed -e 's/#.*//' -e 's/[[:space:]\\]//g' | grep -v '^$' || true)"

# A derivation that silently returns nothing is worse than no check: it reports
# a clean pass over an empty set. The derived lists are computed from files this
# repo edits, so they can break exactly that way — and one did, when install.sh's
# `brew install \` block became an array and the old awk pattern matched nothing,
# yielding a cheerful "all 0 derived formulae resolve". Assert non-empty.
derived_or_fail() {
  local name="$1" value="$2"
  if [ -z "$value" ]; then
    fail "derivation for $name returned nothing — check.sh is out of date with the repo"
    return 1
  fi
  return 0
}

# Things this repo has deliberately removed. Any reappearance is a regression,
# not a new opinion — every entry here was deleted on purpose and the commit
# message says why. Keep the list short and only add things whose removal was
# intentional and final.
# Note: `diffview` was removed (c582fa7) and added to this list, but
# `diffview-plus.nvim` (dlyongemallo/diffview-plus.nvim) was subsequently
# added intentionally (f0d5ab5) as a maintained fork. The token `diffview`
# matched both and caused a false positive on the cheatsheet and plugin lockfile.
# Removed from REMOVED_TOKENS — a diffview variant is back by design.
REMOVED_TOKENS="pyenv wtclean migrate.sh"

# Files that must never be tracked: machine-local, secret, or runtime state.
# The repo promises these are gitignored; this asserts the promise.
# Every entry must be a path INSIDE the repo, or the check is theatre:
# `git ls-files --error-unmatch` is repo-relative, so a name that only ever
# exists elsewhere can never match. `sesh.local.toml` was listed here and lives
# at ~/.config/sesh.local.toml — outside the repo — so that entry was incapable
# of firing and has been removed.
MUST_NOT_TRACK="install.local.sh .DS_Store"

printf '%s%s%s\n' "$C_BOLD" "check.sh — $DOTFILES @ $(git rev-parse --short HEAD 2>/dev/null || echo '?')" "$C_OFF"
[ "$OFFLINE" -eq 1 ] && printf '%s(offline mode)%s\n' "$C_DIM" "$C_OFF"

# ---------------------------------------------------------------------------
# C2 — Startup health is silent
# ---------------------------------------------------------------------------
# Start the shell and editor, and make sure tmux can parse its configuration.

criterion "C2 — startup health"

if command -v zsh >/dev/null 2>&1; then
  # Under a pty, and this is not optional. `zsh -i -c exit` with no tty emits
  # `(eval):1: can't change option: zle` from fzf's shell integration — an
  # artefact of the probe, not a fault in the config, and a gate that fails on
  # it would be trained-to-ignore within a week. `script` merges stderr into the
  # pty stream, so this matches error patterns rather than asserting stderr is
  # empty; anything else unexpected is surfaced as a warning, not a failure.
  # The timeout goes INSIDE the pty, not around it. `guarded 30 in_pty …` could
  # never work: guarded execs timeout(1), an external binary, and in_pty is a
  # shell function it cannot resolve — so timeout died with "failed to run
  # command 'in_pty'" and C2 reported "zsh -i exited 127" no matter what .zshrc
  # did, masking the real startup status. script(1) runs its command through sh,
  # which resolves timeout fine.
  #
  # SHELL_SESSIONS_DISABLE=1 is pinned for the same reason as `</dev/null`: it
  # takes something the probe INHERITED out of the answer. TERM_PROGRAM is
  # inherited into the pty, and when it says Apple_Terminal, /etc/zshrc_Apple_Terminal
  # switches on per-session save/restore and writes its bookkeeping into the
  # stream — every run, on a perfectly healthy config, with nothing in this repo
  # able to silence it. That is a permanent unfixable warning, i.e. exactly the
  # trained-to-ignore failure the comment above argues against. Set here rather
  # than relying on home/dot_zshenv exporting it: the probe's job is to test the
  # shell, so it must not depend on the shell it is testing to sanitise itself.
  export SHELL_SESSIONS_DISABLE=1
  pty_cmd=(zsh -i -c exit)
  [ -n "$TIMEOUT_BIN" ] && pty_cmd=("$TIMEOUT_BIN" --foreground -k 5 30 "${pty_cmd[@]}")
  zsh_out="$(in_pty "${pty_cmd[@]}")"
  zsh_rc=$?
  # Strip CRs, ANSI escapes, and the `^D` that script(1) echoes when the shell
  # reads EOF — all three are the harness talking, not the config.
  zsh_clean="$(printf '%s' "$zsh_out" | tr -d '\r\004' \
    | sed $'s/\033\[[0-9;?]*[a-zA-Z]//g' | sed 's/\^D//g' \
    | grep -v '^[[:space:]]*$' || true)"
  zsh_errs="$(printf '%s\n' "$zsh_clean" \
    | grep -iE 'not found|no such file|parse error|bad pattern|permission denied|insecure director|error:|failed|cannot|segmentation fault|bus error|illegal instruction|core dumped' || true)"
  if [ "$zsh_rc" -eq 124 ]; then
    fail "zsh -i hung (killed after 30s)"
  elif [ "$zsh_rc" -ne 0 ]; then
    fail "zsh -i exited $zsh_rc"
    printf '%s\n' "$zsh_clean" | head -10 | sed 's/^/      /'
  elif [ -n "$zsh_errs" ]; then
    fail "zsh interactive startup reported errors"
    printf '%s\n' "$zsh_errs" | head -10 | sed 's/^/      /'
  elif [ -n "$(printf '%s' "$zsh_clean" | tr -d '[:cntrl:][:space:]')" ]; then
    # Decide on printable content only. A pty session leaves stray control bytes
    # that survive the escape-stripping above, and warning about those is
    # warning about the harness.
    warn "zsh interactive startup was not silent (no error pattern matched)"
    printf '%s\n' "$zsh_clean" | head -10 | sed 's/^/      /'
  else
    ok "zsh -i starts clean and silent (under a pty)"
  fi

  # Startup cost is a warning, never a failure — it is a preference with a number
  # attached, not a defect. Measured without the pty wrapper, since `script`'s own
  # overhead would be counted as the shell's. `date +%s` is whole seconds
  # everywhere (macOS date has no %N), so this averages 10 runs: resolution is
  # ~100ms, which is enough to catch a 3x regression and not enough to police 40ms.
  if [ "$QUICK" -eq 0 ]; then
    t_start=$(date +%s)
    for _ in 1 2 3 4 5 6 7 8 9 10; do zsh -i -c exit >/dev/null 2>&1; done
    t_end=$(date +%s)
    ms=$(( (t_end - t_start) * 100 ))
    if [ "$ms" -gt 800 ]; then
      warn "zsh startup ~${ms}ms averaged over 10 runs (over the 800ms threshold)"
    else
      ok "zsh startup ~${ms}ms averaged over 10 runs"
    fi
  else
    skip "zsh startup timing" "--quick"
  fi
else
  fail "zsh not installed"
fi

nvim_pack_specs() {
  nvim --clean --headless -i NONE -l /dev/stdin "$1" <<'LUA'
vim.pack.add = function(specs)
  for _, spec in ipairs(specs) do
    if type(spec) == 'string' then spec = { src = spec } end
    local name = spec.name or vim.fs.basename(spec.src):gsub('%.git$', '')
    io.write(name, ' ', spec.src, '\n')
  end
end
dofile(arg[1])
LUA
}

nvim_config="${XDG_CONFIG_HOME:-$HOME/.config}/${NVIM_APPNAME:-nvim}"
pack_dir="${XDG_DATA_HOME:-$HOME/.local/share}/${NVIM_APPNAME:-nvim}/site/pack/core/opt"
lock=home/private_dot_config/nvim/nvim-pack-lock.json
nvim_lock_entries() {
  jq -er '
    .plugins | if type == "object" and length > 0 then to_entries[] else error("expected a nonempty plugins object") end
    | if (.key | test("^[^/[:space:]]+$") and . != "." and . != "..")
         and (.value.rev | test("^[0-9a-f]{40}$"))
         and (.value.src | test("^https://[^[:space:]]+$")) then "\(.key) \(.value.src) \(.value.rev)"
      else error("invalid plugin name, source, or revision") end
  ' "$1"
}

nvim_pack_ready() (
  local specs entries name src installed
  [ -f "$nvim_config/lua/config/pack.lua" ] || return 1
  specs="$(nvim_pack_specs "$nvim_config/lua/config/pack.lua")" || return 1
  entries="$(nvim_lock_entries "$nvim_config/nvim-pack-lock.json" 2>/dev/null)" || return 1
  [ "$(LC_ALL=C sort <<<"$specs")" = "$(cut -d ' ' -f 1,2 <<<"$entries" | LC_ALL=C sort)" ] || return 1
  while read -r name src; do
    # vim.pack treats symlinked checkouts as corrupt, even if they contain .git.
    [ -n "$src" ] && [ ! -L "$pack_dir/$name" ] && [ -e "$pack_dir/$name/.git" ] || return 1
  done <<<"$specs"
  # vim.pack repairs the lockfile if it sees extra or incomplete checkouts.
  cd "$pack_dir" || return 1
  shopt -s dotglob nullglob
  installed=(*)
  [ "$(printf '%s\n' "${installed[@]}" | LC_ALL=C sort)" = "$(cut -d ' ' -f 1 <<<"$specs" | LC_ALL=C sort)" ]
)

if ! command -v nvim >/dev/null 2>&1; then
  fail "nvim not installed"
elif ! nvim_pack_ready; then
  skip "nvim startup probes" "open Neovim first and sync its plugins with the lockfile"
else
  if [ "$OFFLINE" -eq 1 ]; then export NVIM_OFFLINE_CHECK=1; fi
  # Headless first, always. It cannot see plugin errors gated on UIEnter, but it
  # exits reliably and catches the common regression: a Lua error or a bad plugin
  # spec on the eager path.
  nv_out="$(nvim --headless -i NONE "+qa" 2>&1)"
  nv_hrc=$?
  if [ "$nv_hrc" -ne 0 ]; then
    fail "nvim --headless +qa exited $nv_hrc"
    printf '%s\n' "$nv_out" | head -20 | sed 's/^/      /'
  elif [ -n "$nv_out" ]; then
    fail "nvim --headless +qa wrote output"
    printf '%s\n' "$nv_out" | head -20 | sed 's/^/      /'
  else
    ok "nvim --headless +qa is silent (eager path clean)"
  fi

  # The pty probe is the only way to see UIEnter/VeryLazy-gated plugin errors.
  # It needs a timeout binary: with its output redirected it can block
  # indefinitely (nvim waiting on a modal prompt the deferred timer never gets
  # to service), and killing the `script` parent orphans the nvim child. So it
  # runs only when it can be bounded, and says so when skipped rather than
  # letting the silence read as coverage.
  if [ "$QUICK" -eq 1 ]; then
    skip "nvim plugin-load probe" "--quick"
  elif [ -z "$TIMEOUT_BIN" ]; then
    skip "nvim plugin-load probe" "needs timeout(1) or gtimeout — brew install coreutils"
  else
    # Under a pty so UIEnter/VeryLazy fire and lazy-loaded plugins actually
    # load. Errors are collected from :messages rather than stdout, because a
    # real terminal fills stdout with escape sequences.
    # The sentinel first line is load-bearing: `:messages` is legitimately EMPTY on
    # a healthy config, so an empty file cannot distinguish "nothing to report" from
    # "the probe never ran". With the marker, presence proves the probe completed
    # and its absence is a real failure.
    probe_dir="$(mktemp -d)"
    probe="$probe_dir/probe.lua"; out="$(mktemp)"
    cat >"$probe" <<'LUA'
vim.defer_fn(function()
  local msgs = vim.api.nvim_exec2("messages", { output = true }).output or ""
  local f = io.open(vim.env.NVIM_PROBE_OUT, "w")
  f:write("PROBE-COMPLETED\n" .. msgs)
  f:close()
  vim.cmd("qa!")
end, 3000)
LUA
    # Plain `nvim`, deliberately: not --clean, not -u. The question is whether
    # the config the user actually gets loads cleanly, so the probe has to load
    # it the same way they do.
    export NVIM_PROBE_OUT="$out"
    # Timeout INSIDE the pty, for the same reason as C2's zsh probe: timeout(1) is
    # an external binary and cannot execve a shell function, so wrapping `in_pty`
    # in it died with 127 rather than running anything. This path was opt-in, so it
    # outlived the C2 fix — and 127 is not 124, so it fell through to the success
    # branch below and grepped an empty file: a clean "nvim loads without errors"
    # for a probe that never started. An unexpected status is now a failure, not a
    # pass.
    # --foreground lets Neovim read the terminal without being stopped by SIGTTIN.
    nv_cmd=(nvim -S "$probe" -i NONE)
    [ -n "$TIMEOUT_BIN" ] && nv_cmd=("$TIMEOUT_BIN" --foreground -k 5 60 "${nv_cmd[@]}")
    in_pty "${nv_cmd[@]}" >/dev/null 2>&1
    nv_rc=$?
    unset NVIM_PROBE_OUT
    if [ "$nv_rc" -eq 124 ]; then
      fail "nvim did not exit within 60s (config may be prompting or hung)"
    elif [ "$nv_rc" -ne 0 ]; then
      fail "nvim plugin-load probe exited $nv_rc"
    elif ! grep -q '^PROBE-COMPLETED$' "$out" 2>/dev/null; then
      fail "nvim probe never completed (exit $nv_rc) — it did not reach its own exit path"
    else
      # E1568 is the pty answering no DSR query for the background colour — an
      # artefact of script(1), raised on a healthy config, so it is exempt. Any
      # other E-code is real.
      msgs="$(grep -iE '^(E[0-9]+:|.*\berror\b|.*stack traceback)' "$out" 2>/dev/null \
        | grep -v '^E1568: Terminal did not respond to DSR request for ' || true)"
      if [ -n "$msgs" ]; then
        fail "nvim reported errors on load"
        printf '%s\n' "$msgs" | head -20 | sed 's/^/      /'
      else
        ok "nvim loads without errors (pty, plugins loaded)"
        detail "$(wc -l <"$out" | tr -d ' ') lines of :messages, none matching an error pattern"
      fi
    fi
    rm -f "$probe" "$out"
    # Belt and braces: if the timeout killed `script`, the nvim child can survive
    # it. Reap anything still holding this run's probe file.
    pkill -9 -f "nvim -S $probe" 2>/dev/null || true
    rmdir "$probe_dir"
  fi
  if [ "$OFFLINE" -eq 1 ]; then unset NVIM_OFFLINE_CHECK; fi
fi

tmux_config_check() (
  # Keep the socket path short for the Unix socket limit on macOS.
  dir="$(mktemp -d /tmp/dotfiles-tmux.XXXXXX)" || return 1
  export TMUX=
  trap 'tmux -S "$dir/s" kill-server >/dev/null 2>&1; rm -f "$dir/s" "$dir/s.lock"; rmdir "$dir"' EXIT
  # Explicitly source the file so parse errors reach the CLI. Do not run TPM.
  tmux -S "$dir/s" -f /dev/null start-server \; set -g exit-empty off \; source-file -n "$1"
)

if command -v tmux >/dev/null 2>&1; then
  tmux_out="$(tmux_config_check "$DOTFILES/home/private_dot_config/tmux/tmux.conf" 2>&1)"
  tmux_rc=$?
  if [ "$tmux_rc" -ne 0 ] || [ -n "$tmux_out" ]; then
    fail "tmux.conf syntax check failed (exit $tmux_rc)"
    printf '%s\n' "$tmux_out" | head -20 | sed 's/^/      /'
  else
    ok "tmux.conf parses clean ($(tmux -V))"
  fi
else
  fail "tmux not installed"
fi

# ---------------------------------------------------------------------------
# C3 — chezmoi closure
# ---------------------------------------------------------------------------
# `chezmoi status` lists every managed file whose deployed copy differs from
# the repo. Anything listed means the running machine and a fresh install
# disagree.

criterion "C3 — chezmoi closure"

if ! command -v chezmoi >/dev/null 2>&1; then
  fail "chezmoi not installed"
elif ! managed="$(chezmoi --source "$DOTFILES" managed --include files 2>&1)"; then
  fail "chezmoi managed failed"
  printf '%s\n' "$managed" | head -10 | sed 's/^/      /'
elif derived_or_fail "chezmoi managed file list" "$managed"; then
  if ! drift="$(chezmoi --source "$DOTFILES" status 2>&1)"; then
    fail "chezmoi status failed"
    printf '%s\n' "$drift" | head -10 | sed 's/^/      /'
  elif [ -n "$drift" ]; then
    fail "deployed files differ from the repo (see: chezmoi diff, then chezmoi apply or chezmoi re-add)"
    printf '%s\n' "$drift" | head -20 | sed 's/^/      /'
  else
    ok "all $(printf '%s\n' "$managed" | grep -c .) managed files match the repo"
  fi

  # The reverse direction: a file added next to tracked config (a new Neovim
  # plugin spec, say) works here and is missing on every fresh install. Only the
  # ~/.config folders chezmoi manages are scanned, since the home folder itself
  # is full of unrelated files. Runtime files belong in home/.chezmoiignore.
  cfg_dirs=()
  while IFS= read -r d; do cfg_dirs+=("$d"); done < <(chezmoi --source "$DOTFILES" managed \
    --include dirs --path-style absolute | grep -E "^$HOME/\.config/[^/]+$")
  if [ "${#cfg_dirs[@]}" -eq 0 ]; then
    fail "no managed ~/.config folders found to scan for unmanaged files"
  elif ! stray="$(chezmoi --source "$DOTFILES" unmanaged --path-style absolute "${cfg_dirs[@]}" 2>&1)"; then
    fail "chezmoi unmanaged failed"
    printf '%s\n' "$stray" | head -10 | sed 's/^/      /'
  elif [ -n "$stray" ]; then
    fail "untracked files in managed config folders (chezmoi add them, or list them in home/.chezmoiignore)"
    printf '%s\n' "$stray" | head -20 | sed 's/^/      /'
  else
    ok "no untracked files in the ${#cfg_dirs[@]} managed ~/.config folders"
  fi
fi

# A change that only exists in this clone is lost with the machine, and a fresh
# install never gets it. Warnings: mid-edit runs are normal.
dirty="$(git status --porcelain 2>/dev/null)"
if [ -n "$dirty" ]; then
  warn "repo has uncommitted changes in $(printf '%s\n' "$dirty" | grep -c .) path(s)"
else
  ok "repo working tree is clean"
fi
if ahead="$(git rev-list --count '@{u}..HEAD' 2>/dev/null)"; then
  if [ "$ahead" -gt 0 ]; then warn "$ahead commit(s) not pushed"; else ok "every commit is pushed"; fi
else
  skip "unpushed commits" "branch has no upstream"
fi

# ---------------------------------------------------------------------------
# C10 — Fresh-install rehearsal
# ---------------------------------------------------------------------------
# C3 renders the templates with THIS machine's data. A new machine bootstraps
# without a terminal, so .chezmoi.toml.tmpl leaves the work data empty, and no
# other check runs that path. This does a real install into a throwaway folder,
# with its own config, state and cache so the live chezmoi state is untouched,
# then makes every config file it wrote go through a parser or the tool's own
# validator. Scripts are excluded: they change the machine, not files.

criterion "C10 — fresh-install rehearsal"

# 0 = parses, 125 = no parser on this machine, anything else = broken.
parse_ok() {
  case "$1" in
    *.json)  command -v jq >/dev/null || return 125; jq empty "$1" ;;
    *.toml)  python3 -c 'import tomllib' 2>/dev/null || return 125
             python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$1" ;;
    *.yml|*.yaml) command -v ruby >/dev/null || return 125; ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$1" ;;
  esac
}

if ! command -v chezmoi >/dev/null 2>&1; then
  skip "fresh-install rehearsal" "chezmoi not installed"
else
  fresh="$(mktemp -d)"
  mkdir "$fresh/home"
  cz=(chezmoi --source "$DOTFILES" --destination "$fresh/home" --config "$fresh/chezmoi.toml"
      --persistent-state "$fresh/state.boltdb" --cache "$fresh/cache" --no-tty)
  if ! fresh_out="$("${cz[@]}" init </dev/null 2>&1 && "${cz[@]}" apply --exclude scripts </dev/null 2>&1)"; then
    fail "fresh install with empty work data failed"
    printf '%s\n' "$fresh_out" | head -10 | sed 's/^/      /'
  else
    ok "fresh install with empty work data wrote $(find "$fresh/home" -type f | grep -c .) files"

    rex_conf="$fresh/home/.config/rex/init.lua"
    if rex_out="$(nvim --clean --headless -i NONE -l tests/rex-regressions.lua "$rex_conf" 2>&1)"; then
      ok "fresh install preserves Rex keybindings"
    else
      fail "Rex keybinding tests failed"
      printf '%s\n' "$rex_out" | head -10 | sed 's/^/      /'
    fi
    if command -v rex >/dev/null 2>&1; then
      if rex_report="$(rex --autostart=false config check --json "$rex_conf")" \
          && jq -e '.exists == true and .diagnostics == []' <<<"$rex_report" >/dev/null; then
        ok "Rex accepts its config without diagnostics"
      else
        fail "Rex config check failed or reported diagnostics"
        printf '%s\n' "$rex_report" | jq -c '.diagnostics[]?' | sed 's/^/      /'
      fi
    else
      skip "native Rex config validation" "rex not on PATH"
    fi

    if jq -e '.mcp.servers | has("kong-konnect") and all(.[]; .disabled == true)' \
        "$fresh/home/.config/opencode/opencode.json" >/dev/null; then
      ok "fresh install includes Kong Konnect and disables all OpenCode MCP servers"
    else
      fail "OpenCode config is missing, lacks Kong Konnect, or does not disable every MCP server"
    fi

    unparsed=""; unchecked=""; n_parsed=0
    while IFS= read -r f; do
      parse_ok "$f" >/dev/null 2>&1
      case $? in
        0) n_parsed=$((n_parsed + 1)) ;;
        125) unchecked="$unchecked ${f#"$fresh/home/"}" ;;
        *) unparsed="$unparsed ${f#"$fresh/home/"}" ;;
      esac
    done < <(find "$fresh/home" -type f \( -name '*.json' -o -name '*.toml' -o -name '*.yml' -o -name '*.yaml' \))
    if [ -n "$unparsed" ]; then
      fail "config files that do not parse:$unparsed"
    else
      ok "all $n_parsed JSON/TOML/YAML config files parse"
    fi
    [ -n "$unchecked" ] && skip "parse$unchecked" "no parser (jq, python3 ≥ 3.11, ruby)"

    # Parsing proves the syntax. Only the tool itself knows its keys, and a
    # misspelled key is silently ignored at runtime, so ask the tools that can say.
    g_conf="$fresh/home/.config/ghostty/config"
    if command -v ghostty >/dev/null 2>&1 && [ -f "$g_conf" ]; then
      if g_out="$(ghostty +validate-config --config-file="$g_conf" 2>&1)"; then
        ok "ghostty accepts its config"
      else
        fail "ghostty rejects its config"
        printf '%s\n' "${g_out//$fresh\/home\//}" | head -10 | sed 's/^/      /'
      fi
    else
      skip "ghostty config validation" "ghostty not on PATH"
    fi
    s_conf="$fresh/home/.config/starship.toml"
    if [ ! -f "$s_conf" ]; then
      fail "fresh install is missing starship.toml"
    elif command -v starship >/dev/null 2>&1; then
      # Starship exits 0 on unknown keys and suppresses warnings already in its cache.
      if s_out="$(STARSHIP_CONFIG="$s_conf" STARSHIP_CACHE="$fresh/starship-cache" STARSHIP_LOG=warn \
          starship print-config 2>&1 >/dev/null)" && [ -z "$s_out" ]; then
        ok "starship accepts its config"
      else
        fail "starship config validation failed"
        if [ -n "$s_out" ]; then printf '%s\n' "$s_out" | head -10 | sed 's/^/      /'; fi
      fi
    else
      skip "starship config validation" "starship not on PATH"
    fi
    if command -v herdr >/dev/null 2>&1 && [ -f "$fresh/home/.config/herdr/config.toml" ]; then
      if h_out="$(XDG_CONFIG_HOME="$fresh/home/.config" herdr config check 2>&1)"; then
        ok "herdr accepts its config"
      else
        fail "herdr rejects its config"
        printf '%s\n' "$h_out" | head -10 | sed 's/^/      /'
      fi
    else
      skip "herdr config validation" "herdr not on PATH"
    fi
  fi
  # Exercise work rules without reading the live Git identity or contacting a remote.
  cat > "$fresh/chezmoi.toml" <<EOF
sourceDir = "$DOTFILES"
[data]
workGitHost = "git.example.com"
workGitGroup = "company/projects"
workEmail = "work@example.com"
EOF
  test_git=(env HOME="$fresh/home" GIT_CONFIG_GLOBAL="$fresh/home/.gitconfig"
      GIT_CONFIG_NOSYSTEM=1 git -C "$fresh/repo")
  if ! git init -q "$fresh/repo" || ! "${cz[@]}" init </dev/null || ! "${cz[@]}" apply --exclude scripts \
      "$fresh/home/.gitconfig" "$fresh/home/.gitconfig-work" </dev/null; then
    fail "Git identity fixture setup failed"
  else
    identity_failed=0
    for prefix in 'git@git.example.com:' 'https://git.example.com/' 'ssh://git@git.example.com/'; do
      "${test_git[@]}" config remote.origin.url "${prefix}company/projects/subgroup/repo.git" || identity_failed=1
      [ "$("${test_git[@]}" config user.email)" = "work@example.com" ] || identity_failed=1
      "${test_git[@]}" config remote.origin.url "${prefix}company/projects-other/repo.git" || identity_failed=1
      "${test_git[@]}" config remote.origin.pushurl "${prefix}company/projects/subgroup/repo.git" || identity_failed=1
      [ "$("${test_git[@]}" config user.email)" = "58770446+LuisBarroso37@users.noreply.github.com" ] || identity_failed=1
    done
    if [ "$identity_failed" -eq 0 ]; then
      ok "Git identity matches nested work fetch URLs, not similar groups or push URLs"
    else
      fail "Git identity selected the wrong email for a work or personal fetch URL"
    fi
  fi
  rm -rf "$fresh"
fi

# ---------------------------------------------------------------------------
# C4 — Reference closure
# ---------------------------------------------------------------------------
# verify_install owns the "is every tool here, is every config deployed" half.
# Sourcing it means this gate cannot drift from the installer's own definition
# of a good machine. Only verify_install is called — run_shared_tail mutates.

criterion "C4 — reference closure"

if [ -f "$DOTFILES/install.common.sh" ]; then
  # shellcheck source=install.common.sh
  if source "$DOTFILES/install.common.sh" 2>/dev/null; then
    if verify_out="$(verify_install 2>&1)"; then
      ok "install.common.sh verify_install passes"
      detail "$(printf '%s' "$verify_out" | grep -c '✓' || true) affirmative lines"
    else
      fail "install.common.sh verify_install reports problems"
      printf '%s\n' "$verify_out" | grep -E '✗|!' | sed 's/^/      /'
    fi

    # INSIDE the source block, deliberately. verify_install checks a hardcoded
    # subset of the formulae install.sh installs; deriving the full list catches
    # the drift case — a formula added to install.sh but never added to the
    # verify list, so a machine missing it still reports a clean install.
    #
    # This loop needs have_tool, which install.common.sh defines: it knows about
    # tools that ship under either of two binary names (fd → fd or fdfind).
    # It used to sit outside this block and guard itself with
    # `command -v have_tool || type have_tool`, which was two mistakes in one
    # line. `command -v` already resolves shell functions, so the `type` half
    # could never change the answer; and the else-branch it guarded called
    # bin_name — from the same sourced file — so in the only situation the guard
    # existed for, the fallback was itself `command not found`. Running here
    # means both functions are defined by construction and no guard is needed.
    if [ "$(uname -s)" != "Darwin" ]; then
      skip "BREW_PKGS check" "install.sh is macOS-only — formula names differ on Linux"
    elif derived_or_fail "install.sh formula list" "$BREW_PKGS"; then
      missing=""
      for pkg in $BREW_PKGS; do
        have_tool "$pkg" >/dev/null 2>&1 || missing="$missing $pkg"
      done
      if [ -n "$missing" ]; then
        warn "installed by install.sh but not on PATH:$missing"
      else
        ok "all $(printf '%s\n' "$BREW_PKGS" | grep -c . ) derived formulae resolve to a binary"
      fi
    fi
  else
    fail "could not source install.common.sh"
  fi
else
  fail "install.common.sh missing"
fi

# ---------------------------------------------------------------------------
# C5 — Doc closure
# ---------------------------------------------------------------------------
# Mechanical half only: the documented worktree CLI must be installed and its
# shell integration must be declared. The full docs audit is judgement work.

criterion "C5 — doc closure (mechanical subset)"

if grep -q 'wt switch' cheatsheet.md \
   && grep -q 'wt config shell init zsh' home/dot_zshrc \
   && [ -f home/private_dot_config/worktrunk/config.toml ]; then
  ok "Worktrunk commands, config and zsh integration are documented"
else
  fail "Worktrunk docs, config or zsh integration missing"
fi

# Prefix attribution only applies when tmux and herdr use different prefixes.
# tmux keeps stock C-b. With different prefixes, every
# "<prefix> <key>" string in a doc or comment a factual claim about which of the
# two multiplexers handles it, and those claims drift silently: a key bound in
# tmux.conf but written with herdr's prefix sends the user to the wrong program
# with no error. Two independent audits found exactly this, in two different
# files, so it is a recurrence worth gating rather than a one-off typo.
herdr_prefix="$(sed -n 's/^[[:space:]]*prefix[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' \
  home/private_dot_config/herdr/config.toml 2>/dev/null | head -1)"
# herdr's documented default prefix is ctrl+b, so a config without one uses it.
[ -f home/private_dot_config/herdr/config.toml ] && herdr_prefix="${herdr_prefix:-ctrl+b}"
if [ "$herdr_prefix" = "ctrl+b" ]; then
  skip "prefix attribution" "tmux and herdr share Ctrl+b"
elif [ -n "$herdr_prefix" ] && [ -f home/private_dot_config/tmux/tmux.conf ]; then
  # Convert the prefix to the human spellings a doc or comment would use.
  hp_short="C-${herdr_prefix#ctrl+}"
  hp_long="Ctrl+${herdr_prefix#ctrl+}"

  # Keys herdr itself binds, normalised to the way a doc would write them
  # (`prefix+shift+j` → `J`). Both multiplexers bind j/k/J/K for pane and
  # workspace movement, so those keys carry no information about which program
  # handles them and must be excluded or the check fires on correct docs.
  herdr_keys=""
  while IFS= read -r v; do
    v="${v#prefix+}"
    case "$v" in
      shift+?) herdr_keys="$herdr_keys $(printf '%s' "${v#shift+}" | tr '[:lower:]' '[:upper:]')" ;;
      ?)       herdr_keys="$herdr_keys $v" ;;
    esac
  done <<<"$(grep -oE '"[^"]*"' home/private_dot_config/herdr/config.toml 2>/dev/null | tr -d '"')"

  misattributed=""
  for key in $(grep -oE '^[[:space:]]*bind(-key)?[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*"?([A-Za-z|_-])"?' \
      home/private_dot_config/tmux/tmux.conf 2>/dev/null | awk '{print $NF}' | tr -d '"' | sort -u); do
    case " $herdr_keys " in *" $key "*) continue ;; esac
    hits="$(git grep -n -F -- "$hp_long $key" -- ':!check.sh' 2>/dev/null || true)"
    hits="$hits$(git grep -n -F -- "$hp_short $key" -- ':!check.sh' 2>/dev/null || true)"
    [ -n "$hits" ] && misattributed="$misattributed
$key: $hits"
  done
  if [ -n "$misattributed" ]; then
    fail "tmux-bound keys described with herdr's prefix ($hp_long):"
    printf '%s\n' "$misattributed" | grep -v '^$' | head -10 | sed 's/^/      /'
  else
    ok "no tmux-bound key is described with herdr's prefix ($hp_long)"
  fi
else
  skip "prefix attribution" "could not derive herdr's prefix"
fi

# ---------------------------------------------------------------------------
# C6 — No resurrected config
# ---------------------------------------------------------------------------
# The cheap, scriptable slice of "no dead config": things removed on purpose
# must not come back. check.sh itself is excluded from the search — it has to
# name the tokens to look for them, so without ':!check.sh' the check reports
# itself as the regression, every time.

criterion "C6 — no resurrected config"

for token in $REMOVED_TOKENS; do
  # Comment lines are exempt. A comment naming the removed thing is usually the
  # record of WHY it went ("native diff — the diffview replacement"), which is
  # worth keeping; the regression this catches is the token reappearing in live
  # config. Filtering on the comment marker keeps the check from arguing with
  # the repo's own history.
  # -F, matching C5's prefix-attribution grep. These are literal tokens, not
  # patterns: without it the `.` in `migrate.sh` is a wildcard and `migrateXsh`
  # trips the check.
  hits="$(git grep -n -i -F -- "$token" -- \
    ':!check.sh' 2>/dev/null \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(--|#|//)' || true)"
  if [ -n "$hits" ]; then
    fail "'$token' was removed deliberately but still appears:"
    printf '%s\n' "$hits" | head -5 | sed 's/^/      /'
  else
    ok "no references to '$token'"
  fi
done

# ---------------------------------------------------------------------------
# C8 — Script syntax and lint
# ---------------------------------------------------------------------------

criterion "C8 — script syntax and lint"

# check.sh is excluded from the bash -n loop: a running script can't usefully
# check its own syntax — if we got here, bash already parsed it successfully.
for f in install.sh install.common.sh install.linux.sh tests/*.sh; do
  [ -f "$f" ] || continue
  if bash -n "$f" 2>/dev/null; then
    ok "bash -n $f"
  else
    fail "bash -n $f"
    bash -n "$f" 2>&1 | sed 's/^/      /'
  fi
done
if command -v zsh >/dev/null 2>&1; then
  for f in home/dot_zshenv home/dot_zprofile home/dot_zshrc; do
    [ -f "$f" ] || continue
    if zsh -n "$f" 2>/dev/null; then ok "zsh -n $f"; else fail "zsh -n $f"; zsh -n "$f" 2>&1 | sed 's/^/      /'; fi
  done
fi

# Only files that exist — naming a missing file makes shellcheck emit an error
# about the file itself, which then reads as "the repo has lint findings".
sc_files=()
for f in install.sh install.common.sh install.linux.sh check.sh tests/*.sh; do
  [ -f "$f" ] && sc_files+=("$f")
done

# chezmoi scripts are templates, so they can only be checked once rendered.
# Rendered with this machine's data, the same text `chezmoi apply` runs. A
# script that renders empty is skipped by chezmoi on this OS, so it is here too.
rendered_dir="$(mktemp -d)"
if command -v chezmoi >/dev/null 2>&1; then
  for t in home/.chezmoiscripts/*.tmpl; do
    [ -f "$t" ] || continue
    r="$rendered_dir/$(basename "${t%.tmpl}")"
    if ! chezmoi --source "$DOTFILES" execute-template <"$t" >"$r" 2>&1; then
      fail "cannot render $t"
      sed 's/^/      /' "$r" | head -5
      continue
    fi
    if ! grep -q '[^[:space:]]' "$r"; then
      skip "sh -n $t" "renders empty on this OS"
    elif sh -n "$r" 2>/dev/null; then
      ok "sh -n $t (rendered)"
      sc_files+=("$r")
    else
      fail "sh -n $t (rendered)"
      sh -n "$r" 2>&1 | sed 's/^/      /'
    fi
  done
fi

if command -v shellcheck >/dev/null 2>&1; then
  if sc_out="$(shellcheck -x -S warning "${sc_files[@]}" 2>&1)"; then
    ok "shellcheck clean at severity ≥ warning (${#sc_files[@]} files)"
  else
    fail "shellcheck failed (exit $?)"
    if [ -n "$sc_out" ]; then printf '%s\n' "$sc_out" | head -40 | sed 's/^/      /'; fi
  fi
else
  skip "shellcheck" "not installed"
fi
rm -rf "$rendered_dir"

# ---------------------------------------------------------------------------
# C9 — No secrets, no tracked machine state
# ---------------------------------------------------------------------------

criterion "C9 — secrets and machine-local state"

tracked_bad=""
for p in $MUST_NOT_TRACK; do
  git ls-files --error-unmatch "$p" >/dev/null 2>&1 && tracked_bad="$tracked_bad $p"
done
if [ -n "$tracked_bad" ]; then
  fail "machine-local/runtime paths are tracked:$tracked_bad"
else
  ok "no machine-local or runtime paths tracked"
fi

# Content scan across tracked files only — anything untracked is not a repo
# problem. Patterns kept narrow: broad ones fire on the word "token" in a
# comment and train you to ignore the check.
secret_hits="$(git grep -nIE \
  '(gh[pousr]_[A-Za-z0-9]{16,}|glpat-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|xox[baprs]-[A-Za-z0-9-]{10,})' \
  -- ':!check.sh' 2>/dev/null || true)"
if [ -n "$secret_hits" ]; then
  fail "credential-shaped strings in tracked files:"
  printf '%s\n' "$secret_hits" | head -5 | sed 's/^/      /'
else
  ok "no credential-shaped strings in tracked files"
fi

# The repo is public, so the work email and the work folder (named after the
# client) live only in chezmoi's local data, filled in by .chezmoi.toml.tmpl.
# Assert that none of them, nor the employer name from the email's domain
# (which also covers its other TLDs), leaked into a tracked file.
if ! command -v chezmoi >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
  skip "work data leak" "needs chezmoi and jq"
else
  leak_tokens="$(chezmoi --source "$DOTFILES" data --format json 2>/dev/null | jq -r '
    (.workGitGroup // ""),
    (.workEmail // ""), ((.workEmail // "") | split("@")[1] // "" | split(".")[0] // ""),
    ((.workDir // "") | rtrimstr("/") | split("/")[-1] // "")' | grep -v '^$' || true)"
  if [ -z "$leak_tokens" ]; then
    skip "work data leak" "no work data in this machine's chezmoi config"
  else
    leaks=""
    while IFS= read -r tok; do
      leaks="$leaks$(git grep -n -i -F -- "$tok" -- ':!check.sh' 2>/dev/null || true)
"
    done <<<"$leak_tokens"
    leaks="$(printf '%s' "$leaks" | grep -v '^$' || true)"
    if [ -n "$leaks" ]; then
      fail "work data from the local chezmoi config appears in tracked files:"
      printf '%s\n' "$leaks" | head -5 | sed 's/^/      /'
    else
      ok "no work email, employer name or work folder name in tracked files"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# C7 — Pin integrity (not pin recency)
# ---------------------------------------------------------------------------
# Being pinned behind upstream is the point of pinning and is not a defect. A
# pin that no longer RESOLVES is, because it breaks a fresh install silently.

criterion "C7 — pin integrity"

sub_out="$(git submodule status 2>/dev/null || true)"
if [ -z "$sub_out" ]; then
  ok "no submodules"
else
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      -*) fail "submodule not initialised: ${line#-}" ;;
      +*) warn "submodule not at the recorded commit: ${line#+}" ;;
      *)  ok "submodule at recorded commit: $(printf '%s' "$line" | awk '{print $2}')" ;;
    esac
  done <<<"$sub_out"
fi

# Applying the lockfile does not move already installed plugins to its revisions.
if [ ! -f "$lock" ]; then
  fail "missing Neovim lockfile: $lock"
elif ! command -v jq >/dev/null 2>&1; then
  skip "Neovim lockfile integrity" "needs jq"
elif ! lock_entries="$(nvim_lock_entries "$lock" 2>&1)"; then
  fail "invalid Neovim lockfile: $lock"
  detail "$lock_entries"
elif ! declared="$(nvim_pack_specs home/private_dot_config/nvim/lua/config/pack.lua)"; then
  fail "could not read the declared Neovim plugins"
elif [ "$(LC_ALL=C sort <<<"$declared")" != "$(cut -d ' ' -f 1,2 <<<"$lock_entries" | LC_ALL=C sort)" ]; then
  fail "Neovim plugin names or sources differ between pack.lua and nvim-pack-lock.json"
elif [ ! -d "$pack_dir" ]; then
  skip "Neovim plugins match nvim-pack-lock.json" "needs installed plugins"
else
  lock_drift=""; missing_plugins=""; n_lock=0
  while read -r name _ commit; do
    if [ ! -e "$pack_dir/$name/.git" ]; then
      missing_plugins="$missing_plugins $name"
      continue
    fi
    n_lock=$((n_lock + 1))
    [ "$(git -C "$pack_dir/$name" rev-parse HEAD 2>/dev/null)" = "$commit" ] || lock_drift="$lock_drift $name"
  done <<<"$lock_entries"
  if [ -n "$missing_plugins" ]; then
    warn "Neovim plugins are missing:$missing_plugins"
    detail "open Neovim to install them"
  fi
  if [ -n "$lock_drift" ]; then
    warn "installed Neovim plugins differ from nvim-pack-lock.json:$lock_drift"
    detail "apply the lockfile, restart Neovim, then run :lua vim.pack.update(nil, { target = 'lockfile' }) and :write"
  elif [ -z "$missing_plugins" ]; then
    ok "all $n_lock installed Neovim plugins match nvim-pack-lock.json"
  fi
fi

if [ "$OFFLINE" -eq 1 ]; then
  skip "remote URL reachability" "offline"
else
  # Every https URL the install scripts and .gitmodules fetch from. A release
  # asset whose name changed upstream is the highest-value catch here: the
  # script still looks correct and a fresh install fails at that line.
  # The character class must include $ { } or a templated URL gets TRUNCATED at
  # the sigil into something that looks concrete — `.../repos/$repo/releases`
  # became `.../repos/` and then failed as a 403, a pure artefact of the regex.
  # Capturing the sigils is what lets the templated-URL skip below actually fire.
  urls="$(grep -ohE 'https://[A-Za-z0-9./_~:?=&%+${}-]+' \
    install.sh install.common.sh install.linux.sh .gitmodules 2>/dev/null \
    | sed 's/[.,)"'"'"']*$//' | sort -u)"
  bad=0
  checked=0
  for u in $urls; do
    case "$u" in *'$'*|*'{'*) detail "skipped templated URL: $u"; continue ;; esac
    checked=$((checked + 1))
    case "$u" in
      *.git)
        # A git smart-HTTP endpoint 404s on a plain GET — AUR is the common case.
        # Ask git, not curl, or every .git URL reads as broken.
        if git ls-remote "$u" >/dev/null 2>&1; then
          detail "git ok $u"
        else
          fail "git ls-remote failed: $u"; bad=1
        fi
        ;;
      *)
        code="$(curl -fsSL -o /dev/null -w '%{http_code}' --max-time 20 --retry 1 "$u" 2>/dev/null || echo 000)"
        case "$code" in
          2*|3*) detail "$code $u" ;;
          *) fail "unreachable ($code): $u"; bad=1 ;;
        esac
        ;;
    esac
  done
  [ "$bad" -eq 0 ] && ok "all $checked concrete URLs resolve ($(printf '%s\n' "$urls" | grep -c .) found, templated ones skipped)"
fi

# ---------------------------------------------------------------------------
# Verdict
# ---------------------------------------------------------------------------

printf '\n%s──────%s\n' "$C_DIM" "$C_OFF"
if [ "$FAILS" -eq 0 ]; then
  printf '%sPASS%s — %d warning(s), %d skipped\n' "$C_OK" "$C_OFF" "$WARNS" "$SKIPS"
  printf '%sJudgement-based criteria (dead config, deprecated keys, simplification)\nare not scriptable — run a manual review session for those.%s\n' \
    "$C_DIM" "$C_OFF"
  exit 0
else
  printf '%sFAIL%s — %d failure(s), %d warning(s), %d skipped\n' "$C_FAIL" "$C_OFF" "$FAILS" "$WARNS" "$SKIPS"
  # Restated here so a run read through `| tail` still says what broke.
  for _f in "${FAILED_CHECKS[@]}"; do
    printf '  %s✗%s %s\n' "$C_FAIL" "$C_OFF" "$_f"
  done
  exit 1
fi
