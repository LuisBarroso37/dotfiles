#!/usr/bin/env bash
set -euo pipefail

# Linux bootstrap for these dotfiles. Companion to install.sh (macOS/Homebrew).
#
# SUPPORTED — three package managers, and therefore these distro families:
#
#   pacman   Arch, Manjaro, EndeavourOS, CachyOS      archlinux:latest + real hardware
#   apt      Debian, Ubuntu, Mint, Pop!_OS            debian:trixie
#   dnf      Fedora, RHEL, Rocky, AlmaLinux           fedora:latest
#
# Only x86_64 and aarch64 are supported. Use the 64-bit Raspberry Pi OS with apt.
#
# Each was run end-to-end as a non-root sudo user in a clean container of the
# image named above, finishing with every verification check passing — not merely
# eyeballed against a package index. Arch additionally runs on real hardware.
#
# Only the named images were tested. CI opts into Ghostty and Nerd Font installation.
#
# zypper, xbps and apk are unsupported. Alpine also needs musl-specific release selection.
#
# Try native packages, then AUR on Arch, then GitHub releases into ~/.local/bin.
# Release downloads use upstream checksums when available and replace unusably old packages.
# Report missing tools with manual recipes.
# Shared setup and verification live in install.common.sh.
#
# Re-running this script is safe: every step is idempotent.

# Resolve the repo from this script, regardless of the clone location.
DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Mirror of install.sh's guard, pointing the other way.
if [ "$(uname -s)" = "Darwin" ]; then
  echo "install.linux.sh is for Linux. On macOS, run ./install.sh instead." >&2
  exit 1
fi

# Source shared steps before touching $HOME so the root guard runs first.
# shellcheck source=install.common.sh
source "$DOTFILES/install.common.sh"

# Keep package output in a log for troubleshooting. Authenticate sudo before redirecting output.
# mktemp prevents predictable paths from following an attacker's symlink.
LOG="$(mktemp)"

MISSING=()     # tools no repo could provide → reported at the end with a recipe
UNVERIFIED=()  # GitHub-release downloads no upstream checksum covered → also reported

# Use a token when available to raise GitHub's unauthenticated API limit.
GH_API_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
if [ -z "$GH_API_TOKEN" ] && command -v gh >/dev/null 2>&1; then
  GH_API_TOKEN="$(gh auth token --hostname github.com 2>/dev/null || true)"
fi
# Allow GitHub's JWT token format, but reject unsafe curl header characters.
case "$GH_API_TOKEN" in
  "") ;;
  *[!A-Za-z0-9_.-]*)
    echo "!! ignoring a GitHub token containing unexpected characters" >&2
    GH_API_TOKEN="" ;;
esac
GH_RATE_LIMITED=0   # set when the API refuses us, so the report can say so

# Return the response body followed by the HTTP status on its own line.
# Pass the token through stdin, not process arguments that other users can read.
# Quote the header value, since curl silently ignores an unquoted value with spaces.
gh_api_get() {
  if [ -n "$GH_API_TOKEN" ]; then
    printf 'header = "Authorization: Bearer %s"\n' "$GH_API_TOKEN" \
      | curl -sSL -w '\n%{http_code}' --config - "$1" 2>/dev/null
  else
    curl -sSL -w '\n%{http_code}' "$1" 2>/dev/null
  fi
}

# Put release downloads on PATH for this run, not only future zsh sessions.
mkdir -p "$HOME/.local/bin"
case "$PATH" in "$HOME/.local/bin"|"$HOME/.local/bin:"*) : ;; *) PATH="$HOME/.local/bin${PATH:+:$PATH}" ;; esac
export PATH

SUDO=""
if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then SUDO="sudo"; fi

# ---------------------------------------------------------------------------
# 0. Prime sudo up front
# ---------------------------------------------------------------------------
# Authenticate while the prompt is visible, then keep sudo authorization active.
if [ -n "$SUDO" ]; then
  echo "==> Requesting sudo (needed to install packages)"
  sudo -v || { echo "!! sudo authentication failed" >&2; exit 1; }
  ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &
  SUDO_KEEPALIVE=$!
  trap 'kill "$SUDO_KEEPALIVE" 2>/dev/null || true' EXIT
fi

# ---------------------------------------------------------------------------
# 1. Detect the package manager
# ---------------------------------------------------------------------------
echo "==> Detecting package manager"
if   command -v apt-get >/dev/null 2>&1; then PM=apt
elif command -v dnf     >/dev/null 2>&1; then PM=dnf
elif command -v pacman  >/dev/null 2>&1; then PM=pacman
else
  echo "!! Unsupported package manager." >&2
  echo "   This script supports apt, dnf and pacman only — see the header." >&2
  echo "" >&2
  echo "   To use these dotfiles anyway, install the tools your distro provides" >&2
  echo "   by hand — at minimum git, curl, zsh, tmux and chezmoi — then re-run." >&2
  echo "   The GitHub-releases fallback covers most of the rest." >&2
  exit 1
fi
echo "   Using: $PM"

# </dev/null throughout: output is redirected to the log, so anything that stops
# to ask a question would hang with no visible prompt. Fail fast on EOF instead.
pm_install() { # install one or more packages; returns non-zero if the PM fails
  case "$PM" in
    apt)    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" </dev/null ;;
    dnf)    $SUDO dnf install -y "$@" </dev/null ;;
    pacman) $SUDO pacman -S --needed --noconfirm "$@" </dev/null ;;
  esac
}

pkg_name() { # map a tool to this PM's package name (differences are the exception)
  # May return MORE than one package (see ncurses) — install_tool word-splits it
  # on purpose, so nothing here may contain a space inside a single package name.
  case "$1" in
    fd)          case "$PM" in apt|dnf) echo "fd-find" ;; *) echo "fd" ;; esac ;;
    xz)          case "$PM" in apt) echo "xz-utils" ;; *) echo "xz" ;; esac ;;
    # Arch ships GitHub's CLI as github-cli, not gh.
    gh)          case "$PM" in pacman) echo "github-cli" ;; *) echo "gh" ;; esac ;;
    shellcheck)  case "$PM" in dnf) echo "ShellCheck" ;; *) echo "shellcheck" ;; esac ;;
    # ncurses-bin provides tic. ncurses-term covers older apt releases that need
    # it for tmux-256color.
    ncurses)     case "$PM" in apt) echo "ncurses-bin ncurses-term" ;; *) echo "ncurses" ;; esac ;;
    *)           echo "$1" ;;
  esac
}

aur_name() { # AUR package for the tools no distro repo carries
  # Always the -bin variants. The from-source herdr pulls cargo + zig just to
  # rebuild a binary upstream already ships, which turns a ~5s install into a
  # multi-minute compile that reads as a hang behind the log redirect.
  case "$1" in
    carapace) echo "carapace-bin" ;;
    sesh)     echo "sesh-bin" ;;
    herdr)    echo "herdr-bin" ;;
    *)        echo "$1" ;;
  esac
}

# Refresh package indexes once up front where the PM needs it.
echo "==> Refreshing package index"
case "$PM" in
  apt)    $SUDO apt-get update >>"$LOG" 2>&1 || true ;;
  dnf)
    # RHEL derivatives need EPEL for some tools. Fedora does not need it.
    # Match ID, not ID_LIKE, so derivatives still warn if EPEL installation fails.
    $SUDO dnf install -y epel-release >>"$LOG" 2>&1 </dev/null \
      || { grep -Eq '^ID="?fedora"?$' /etc/os-release 2>/dev/null \
           || echo "!! EPEL setup failed — EPEL packages may not install (see $LOG)" >&2; } ;;
  *)      : ;;  # pacman: no refresh, since -Sy without -u is a partial upgrade
esac

# Install available native packages together; install_tool retains every fallback.
TOOLS=(
  curl unzip xz bzip2 zsh tmux chezmoi neovim ripgrep fzf zoxide bat fd
  gh lazygit git-delta starship atuin yazi carapace sesh herdr worktrunk
  mise shellcheck ncurses fontconfig wl-clipboard xclip
)
install_native_batch() {
  local available tool pkg
  local packages=()
  case "$PM" in
    apt) available="$(apt-cache pkgnames 2>>"$LOG")" ;;
    dnf) available="$(dnf repoquery --available --queryformat '%{name}\n' 2>>"$LOG")" ;;
    pacman) available="$(pacman -Slq 2>>"$LOG")" ;;
  esac || {
    echo "!! Could not list native packages; using individual installs (see $LOG)." >&2
    return 0
  }
  for tool in "$@"; do
    have_tool "$tool" && continue
    for pkg in $(pkg_name "$tool"); do
      if grep -Fxq "$pkg" <<<"$available"; then packages+=("$pkg"); fi
    done
  done
  [ ${#packages[@]} -gt 0 ] || return 0
  echo "==> Installing native packages in one batch"
  if ! pm_install "${packages[@]}" >>"$LOG" 2>&1; then
    echo "!! Native batch did not complete; retrying missing tools individually (see $LOG)." >&2
  fi
}
install_native_batch git jq "${TOOLS[@]}"

# Git 2.36 introduced the remote URL rules used by the work identity. It also
# supports the shared zdiff3 merge setting. Check before release downloads and deployment.
if ! command -v git >/dev/null 2>&1; then
  pm_install git >>"$LOG" 2>&1 || true
fi
git_version="$(git --version 2>/dev/null)" || git_version=""
if ! [[ $git_version =~ ^git\ version\ ([0-9]+)\.([0-9]+) ]] \
   || ! (( BASH_REMATCH[1] > 2 || (BASH_REMATCH[1] == 2 && BASH_REMATCH[2] >= 36) )); then
  echo "!! Git 2.36 or later is required; found ${git_version:-no working Git}." >&2
  echo "   Install a newer Git for your distribution and re-run. Package log: $LOG" >&2
  exit 1
fi

# jq reads the release API's asset URLs and digests. check.sh also uses it.
if ! have_tool jq; then
  pm_install jq >>"$LOG" 2>&1 || true
fi
if ! have_tool jq; then
  echo "!! Could not install jq. Install it and re-run. Package log: $LOG" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. AUR helper (Arch only)
# ---------------------------------------------------------------------------
# sesh, carapace and herdr are in no distro's official repos. On Arch they're all
# one `yay -S` away, so bootstrap a helper rather than dumping three manual
# recipes on the user. yay-bin is the prebuilt package — no Go toolchain needed.
AUR=""
if [ "$PM" = pacman ]; then
  if   command -v yay  >/dev/null 2>&1; then AUR=yay
  elif command -v paru >/dev/null 2>&1; then AUR=paru
  elif [ "$(id -u)" -ne 0 ]; then
    echo "==> Bootstrapping yay (AUR helper — for sesh, carapace, herdr)"
    _aurtmp="$(mktemp -d)"
    if { pm_install git base-devel \
         && git clone --depth=1 https://aur.archlinux.org/yay-bin.git "$_aurtmp/yay-bin" \
         && ( cd "$_aurtmp/yay-bin" && makepkg -si --noconfirm ); } >>"$LOG" 2>&1
    then
      AUR=yay
      echo "   ✓ yay"
    else
      echo "   ✗ yay — could not bootstrap (see $LOG)"
    fi
    rm -rf "$_aurtmp"
  fi
  [ -n "$AUR" ] && echo "   AUR helper: $AUR"
fi

# AUR builds run without sudo. Helpers escalate for the package installation step.
# Pre-answer yay's menus, since --noconfirm alone still prompts after interrupted runs.
# stdin from /dev/null turns unexpected prompts into failures instead of hidden hangs.
aur_install() {
  [ -n "$AUR" ] || return 1
  case "$AUR" in
    yay)  yay  -S --needed --noconfirm --removemake \
              --answerclean=None --answerdiff=None \
              --answeredit=None  --answerupgrade=None "$@" </dev/null ;;
    paru) paru -S --needed --noconfirm --removemake --skipreview "$@" </dev/null ;;
  esac
}

# ---------------------------------------------------------------------------
# 2b. GitHub-releases fallback (any distro)
# ---------------------------------------------------------------------------
# Use upstream releases for unpackaged tools and packages below min_version.
gh_release_repo() {
  case "$1" in
    sesh)      echo "joshmedeski/sesh" ;;
    carapace)  echo "carapace-sh/carapace-bin" ;;
    herdr)     echo "herdrdev/herdr" ;;
    yazi)      echo "sxyazi/yazi" ;;
    lazygit)   echo "jesseduffield/lazygit" ;;
    starship)  echo "starship/starship" ;;
    zoxide)    echo "ajeetdsouza/zoxide" ;;
    git-delta) echo "dandavison/delta" ;;
    ripgrep)   echo "BurntSushi/ripgrep" ;;
    bat)       echo "sharkdp/bat" ;;
    fd)        echo "sharkdp/fd" ;;
    mise)      echo "jdx/mise" ;;
    gh)        echo "cli/cli" ;;
    worktrunk) echo "max-sixty/worktrunk" ;;
    shellcheck) echo "koalaman/shellcheck" ;;
    neovim)    echo "neovim/neovim" ;;
    fzf)       echo "junegunn/fzf" ;;
    atuin)     echo "atuinsh/atuin" ;;
    chezmoi)   echo "twpayne/chezmoi" ;;
    *)         return 1 ;;
  esac
}

# Binaries to lift out of the archive. Only tools shipping more than one (or
# under a name that isn't bin_name) need an entry.
gh_release_bins() {
  case "$1" in
    yazi) echo "yazi ya" ;;   # ya is the plugin/package manager half
    *)    bin_name "$1" ;;
  esac
}

# Asset names across these projects are wildly inconsistent — sesh_Linux_x86_64,
# carapace-bin_1.7.3_linux_amd64, yazi-x86_64-unknown-linux-gnu.zip, a bare
# herdr-linux-x86_64 — so match the release list rather than hardcoding URLs
# that would rot at the next upstream rename.
gh_release_install() {
  local tool="$1" repo urls url arch_pat tmp f b c rc=1
  local asset digest sums_url want root stage dest unverified=""
  local -a files=()
  repo="$(gh_release_repo "$tool")" || return 1
  command -v curl >/dev/null 2>&1 || return 1

  case "$(uname -m)" in
    x86_64|amd64)  arch_pat='x86[_-]?64|amd64|x64' ;;
    aarch64|arm64) arch_pat='aarch64|arm64' ;;
    *)             return 1 ;;   # no prebuilt binaries for anything else
  esac

  # Track 403/429 responses separately so the final report explains API limits.
  local resp code body
  resp="$(gh_api_get "https://api.github.com/repos/$repo/releases/latest")" || return 1
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"
  case "$code" in
    200)     : ;;
    403|429) GH_RATE_LIMITED=1; return 1 ;;
    *)       return 1 ;;
  esac

  urls="$(jq -er '.assets[].browser_download_url' <<< "$body")" || return 1

  # Select portable clients, excluding installers, metadata, Android, AppImages and server/updater helpers.
  _pick() {
    printf '%s\n' "$urls" \
      | grep -Ei 'linux' \
      | grep -Eiv '\.(deb|rpm|apk|msi|exe|pkg|pkg\.tar\.zst|sig|asc|pem|sha[0-9]*|sha[0-9]*sum|sbom|json|txt|appimage|zsync)$' \
      | grep -Eiv -- '-(server|update|updater)[-_.]' \
      | grep -Eiv 'android' \
      | grep -Ei "$arch_pat" \
      | grep -Ei "$1" \
      | sed -n '1p'
  }
  # Prefer glibc, then static musl, then assets without a libc label.
  # Explicit target triples cover ARM assets. Treat the first missing match as empty.
  url="$(_pick 'unknown-linux-gnu')" || url=""
  [ -n "$url" ] || url="$(_pick 'gnu')"
  [ -n "$url" ] || url="$(_pick 'unknown-linux-musl')"
  [ -n "$url" ] || url="$(_pick '.')"
  [ -n "$url" ] || return 1
  asset="${url##*/}"

  digest="$(jq -r --arg url "$url" \
    '.assets[] | select(.browser_download_url == $url) | .digest // empty' <<< "$body")" || return 1
  want=""
  sums_url=""
  case "$digest" in
    sha256:*)
      want="${digest#sha256:}"
      if ! [[ $want =~ ^[[:xdigit:]]{64}$ ]]; then
        echo "!! $tool: invalid SHA-256 digest for $asset" >&2
        return 1
      fi ;;
    *)
      # Older assets may only have a per-file checksum or a release manifest.
      for c in "$url.sha256" "$url.sha256sum" "$url.sha256.txt"; do
        if grep -Fxq -- "$c" <<< "$urls"; then sums_url="$c"; break; fi
      done
      if [ -z "$sums_url" ]; then
        sums_url="$(printf '%s\n' "$urls" \
          | grep -Ei '(checksums?|sha256sums?|sha256\.sum)[^/]*$' \
          | grep -Eiv '\.(sig|asc|pem|json)$' \
          | sed -n '1p')" || sums_url=""
      fi ;;
  esac

  tmp="$(mktemp -d "$HOME/.local/bin/.dotfiles-release.XXXXXX")" || return 1
  if ! curl -fsSL -o "$tmp/asset" "$url"; then
    rm -rf "$tmp"
    return 1
  fi

  # Reject checksum mismatches. If verification is unavailable, install and report UNVERIFIED.
  if [ -z "$want" ] && [ -n "$sums_url" ]; then
    # Two shapes in the wild: a bare hash on its own (per-asset .sha256 files) or
    # "<hash>  <filename>" lines covering the whole release.
    if ! curl -fsSL -o "$tmp/sums" "$sums_url"; then
      unverified="could not download ${sums_url##*/} for $asset"
    elif [ "$(wc -w < "$tmp/sums")" -le 1 ]; then
      want="$(tr -d '[:space:]' < "$tmp/sums")"
    else
      # Match the exact filename field, stripping binary-mode markers and directory prefixes.
      want="$(awk -v a="$asset" \
        '{ n = $NF; sub(/^\*/, "", n); sub(/.*\//, "", n); if (n == a) { print $1; exit } }' \
        "$tmp/sums")"
    fi
  fi

  if [ -z "$want" ]; then
    unverified="${unverified:-no checksum found for $asset}"
  elif ! command -v sha256sum >/dev/null 2>&1; then
    unverified="sha256sum is not installed, could not check $asset"
  elif ! ( cd "$tmp" && printf '%s  asset\n' "$want" | sha256sum -c --status ); then
    echo "!! $tool: sha256 MISMATCH on $asset — refusing to install" >&2
    rm -rf "$tmp"
    return 1
  fi

  if ! (
    case "$url" in
      *.tar.gz|*.tgz) tar -xzf "$tmp/asset" -C "$tmp" ;;
      *.tar.xz)       tar -xJf "$tmp/asset" -C "$tmp" ;;
      *.tar.bz2)      tar -xjf "$tmp/asset" -C "$tmp" ;;
      *.zip)          unzip -oq "$tmp/asset" -d "$tmp" ;;
      *)              mv "$tmp/asset" "$tmp/$(bin_name "$tool")" ;;  # bare binary
    esac
  ); then
    echo "!! $tool: could not extract $asset" >&2
    rm -rf "$tmp"
    return 1
  fi

  if [ "$tool" = neovim ]; then
    # Keep Neovim's whole tree, since bin/nvim locates its runtime relative to itself.
    f="$(find "$tmp" -type f -path '*/bin/nvim' -print -quit 2>/dev/null)" || f=""
    if [ -n "$f" ] && mkdir -p "$HOME/.local/opt" \
       && stage="$(mktemp -d "$HOME/.local/opt/.nvim.XXXXXX")"; then
      root="$(dirname "$(dirname "$f")")"
      dest="$HOME/.local/opt/nvim"
      # Keep the old tree until both the replacement and its link are in place.
      if cp -R "$root" "$stage/tree" && ln -s "$dest/bin/nvim" "$tmp/nvim-link" \
         && { { [ ! -e "$dest" ] && [ ! -L "$dest" ]; } || mv -T -- "$dest" "$stage/previous"; }; then
        if mv -T -- "$stage/tree" "$dest"; then
          if mv -fT -- "$tmp/nvim-link" "$HOME/.local/bin/nvim"; then
            rc=0
          else
            mv -T -- "$dest" "$stage/tree" || true
          fi
        fi
      fi
      if [ "$rc" -ne 0 ] && { [ -e "$stage/previous" ] || [ -L "$stage/previous" ]; } \
         && ! mv -T -- "$stage/previous" "$dest"; then
        echo "!! neovim: previous installation saved in $stage/previous" >&2
      else
        rm -rf "$stage"
      fi
    fi
    if [ "$rc" -ne 0 ]; then
      echo "!! neovim: could not install $asset into $HOME/.local/opt" >&2
    fi
  else
    # Locate every binary before replacing any of them (Yazi also ships ya).
    for b in $(gh_release_bins "$tool"); do
      if ! f="$(find "$tmp" -type f -name "$b" -print -quit 2>/dev/null)" \
         || [ -z "$f" ] || [ -d "$HOME/.local/bin/$b" ]; then
        echo "!! $tool: cannot install $b from $asset" >&2
        rm -rf "$tmp"
        return 1
      fi
      files+=("$f")
    done
    # Stage the binaries on the destination filesystem before renaming them.
    if stage="$(mktemp -d "$tmp/install.XXXXXX")" && install -m 0755 -- "${files[@]}" "$stage"; then
      rc=0
      for f in "${files[@]}"; do
        mv -fT -- "$stage/${f##*/}" "$HOME/.local/bin/${f##*/}" || { rc=1; break; }
      done
    fi
  fi
  rm -rf "$tmp"
  if [ "$rc" -eq 0 ] && [ -n "$unverified" ]; then
    UNVERIFIED+=("$tool — $unverified")
  fi
  return "$rc"
}

# ---------------------------------------------------------------------------
# 2c. Minimum versions
# ---------------------------------------------------------------------------
# Minimum versions required to load these configurations: multicursors need Neovim 0.13,
# and .zshrc's fzf --zsh integration needs fzf 0.48. atuin/config.toml's daemon-fuzzy
# with autostart needs 18.24.6 (older builds reject the key or hang on shell exit).
min_version() {
  case "$1" in
    neovim) echo "0.13.0" ;;
    fzf)    echo "0.48.0" ;;
    atuin)  echo "18.24.6" ;;
    *)      : ;;
  esac
}

# First dotted number out of `<tool> --version`. Only ever called for tools that
# have a floor, so no assumption is made about tools that don't take --version.
tool_version() {
  local bin out
  bin="$(bin_name "$1")"
  command -v "$bin" >/dev/null 2>&1 || return 1
  out="$("$bin" --version 2>/dev/null | head -1)" || return 1
  # Treat an unparseable version as empty instead of triggering errexit.
  out="$(printf '%s\n' "$out" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1)" || out=""
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

# True when $1 >= $2, comparing dotted fields numerically. Not `sort -V`: that is
# a GNU extension whose collation of prerelease suffixes differs between busybox
# and coreutils, and the inputs here are plain x.y.z triples.
version_ge() {
  local i ai bi
  local -a a b
  IFS=. read -r -a a <<< "$1"
  IFS=. read -r -a b <<< "$2"
  for i in 0 1 2 3; do
    ai="${a[i]:-0}"; bi="${b[i]:-0}"
    ai="${ai%%[^0-9]*}"; bi="${bi%%[^0-9]*}"   # drop -rc1, +dfsg, etc.
    [ -n "$ai" ] || ai=0
    [ -n "$bi" ] || bi=0
    [ "$ai" -gt "$bi" ] && return 0
    [ "$ai" -lt "$bi" ] && return 1
  done
  return 0
}

# The question install_tool actually needs answered: is this tool present under a
# name we accept, AND new enough to be worth reporting as installed?
tool_ok() {
  local tool="$1" floor ver
  # Clear cached paths so newly installed releases take precedence over distro binaries.
  hash -r 2>/dev/null || true
  have_tool "$tool" || return 1
  floor="$(min_version "$tool")"
  [ -n "$floor" ] || return 0
  # An unparseable --version is not evidence of an old tool, so don't block on it.
  ver="$(tool_version "$tool")" || return 0
  version_ge "$ver" "$floor"
}

# ---------------------------------------------------------------------------
# 3. Best-effort install (repo → AUR → GitHub releases → reported as missing)
# ---------------------------------------------------------------------------
install_tool() {
  local tool="$1" pkg bin floor
  pkg="$(pkg_name "$tool")"
  bin="$(bin_name "$tool")"
  floor="$(min_version "$tool")"
  printf '   %-13s ' "$tool"

  if tool_ok "$tool"; then
    echo "✓ already installed"
    return 0
  fi

  # Skip package-manager retries for installed versions below the required minimum.
  if [ -n "$floor" ] && command -v "$bin" >/dev/null 2>&1; then
    if { echo "### GitHub releases: $tool ($(tool_version "$tool" || echo '?') < $floor)"
         gh_release_install "$tool"; } >>"$LOG" 2>&1 && tool_ok "$tool"; then
      echo "✓ $(gh_release_repo "$tool") $(tool_version "$tool") (GitHub release → ~/.local/bin; packaged build too old)"
    else
      echo "✗ $(tool_version "$tool" || echo 'installed version') is older than the required $floor"
      MISSING+=("$tool")
      # Record unusable versions as fatal, since verify_install only detects binary presence.
      FAILED_PKGS+=" $tool"
    fi
    return 0
  fi

  # Require a usable binary after each install. Split pkg_name's multi-package results deliberately.
  # shellcheck disable=SC2086  # deliberate word splitting of the package list
  if { echo "### $PM: $tool ($pkg)"; pm_install $pkg; } >>"$LOG" 2>&1 && tool_ok "$tool"; then
    echo "✓ $pkg"
  elif { echo "### AUR: $tool ($(aur_name "$tool"))"; aur_install "$(aur_name "$tool")"; } >>"$LOG" 2>&1 && tool_ok "$tool"; then
    echo "✓ $(aur_name "$tool") (AUR)"
  elif { echo "### GitHub releases: $tool"; gh_release_install "$tool"; } >>"$LOG" 2>&1 && tool_ok "$tool"; then
    echo "✓ $(gh_release_repo "$tool") (GitHub release → ~/.local/bin)"
  else
    if [ -n "$floor" ] && have_tool "$tool" && ! tool_ok "$tool"; then
      echo "✗ $(tool_version "$tool" || echo 'installed version') is older than the required $floor"
      FAILED_PKGS+=" $tool"
    else
      echo "✗ not available"
    fi
    # Let verify_install assign severity when the binary is absent.
    MISSING+=("$tool")
  fi
}

# Git and jq are already installed. Install curl and archive tools before downloads.
# zsh is required. Install both clipboard providers to cover Wayland and X11.
echo "==> Installing tools (best-effort; details in $LOG)"
for tool in "${TOOLS[@]}"; do
  install_tool "$tool"
done

# ---------------------------------------------------------------------------
# 4. Debian/Ubuntu binary-name fixups (fd→fdfind, bat→batcat)
# ---------------------------------------------------------------------------
# ~/.local/bin is already first on PATH. Alias the renamed
# binaries back to the names the configs expect.
if [ "$PM" = apt ]; then
  mkdir -p "$HOME/.local/bin"
  if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
    ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
    echo "   ↳ symlinked fdfind → ~/.local/bin/fd"
  fi
  if command -v batcat >/dev/null 2>&1 && ! command -v bat >/dev/null 2>&1; then
    ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
    echo "   ↳ symlinked batcat → ~/.local/bin/bat"
  fi
fi

# ---------------------------------------------------------------------------
# 5. ghostty — official on some PMs, community/snap on others
# ---------------------------------------------------------------------------
# (https://ghostty.org/docs/install/binary#linux)
# Ordinary containers use the host terminal; CI opts in to test desktop packages.
IN_CONTAINER=""
if { [ -f /.dockerenv ] || [ -f /run/.containerenv ]; } && [ "${DOTFILES_INSTALL_DESKTOP:-0}" != 1 ]; then IN_CONTAINER=1; fi

# Desktop assets must have a checksum, unlike the optional CLI release fallback.
download_desktop_asset() {
  local repo="$1" tag="$2" asset="$3" dest="$4" response body code url digest
  response="$(gh_api_get "https://api.github.com/repos/$repo/releases/tags/$tag")" || return 1
  code="${response##*$'\n'}"; body="${response%$'\n'*}"
  [ "$code" = 200 ] || { echo "!! $repo: release request failed (HTTP $code)" >&2; return 1; }
  url="$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | .browser_download_url' <<<"$body")" || return 1
  digest="$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | .digest // empty' <<<"$body")" || return 1
  [[ "$digest" =~ ^sha256:[[:xdigit:]]{64}$ ]] || { echo "!! $asset: missing or invalid checksum" >&2; return 1; }
  [[ "$url" = https://github.com/"$repo"/releases/download/* ]] || return 1
  curl -fsSL -o "$dest" "$url" || return 1
  printf '%s  %s\n' "${digest#sha256:}" "$dest" | sha256sum -c --status \
    || { echo "!! $asset: checksum mismatch, refusing to install" >&2; return 1; }
}

install_ghostty_deb() {
  local arch release asset tmp rc=1
  arch="$(dpkg --print-architecture)" || return 1
  # Match the package's actual distro release, never a different libc/GTK version.
  release="$(. /etc/os-release; if [ "$ID" = debian ]; then echo "$VERSION_CODENAME"; else echo "$VERSION_ID"; fi)"
  asset="ghostty_1.4.0-0.ppa2_${arch}_${release}.deb"
  tmp="$(mktemp -d)" || return 1
  chmod 0755 "$tmp"
  if download_desktop_asset mkasberg/ghostty-ubuntu 1.4.0-0-ppa2 "$asset" "$tmp/ghostty.deb" \
     && pm_install "$tmp/ghostty.deb"; then rc=0; fi
  rm -rf "$tmp"
  return "$rc"
}
echo "==> Installing ghostty"
if [ -z "$IN_CONTAINER" ] && ! command -v ghostty >/dev/null 2>&1; then
  case "$PM" in
    apt)
      # Prefer native packages, then the community build listed by Ghostty.
      { pm_install ghostty || install_ghostty_deb; } >>"$LOG" 2>&1 || true ;;
    pacman)
      pm_install ghostty >>"$LOG" 2>&1 || true ;;
    dnf)
      # not in Fedora's official repos → community COPR
      { $SUDO dnf copr enable -y scottames/ghostty && pm_install ghostty; } >>"$LOG" 2>&1 || true ;;
  esac
  # cross-distro fallback: the semi-official snap (classic confinement)
  if ! command -v ghostty >/dev/null 2>&1 && command -v snap >/dev/null 2>&1; then
    $SUDO snap install ghostty --classic >>"$LOG" 2>&1 || true
  fi
fi
if [ -n "$IN_CONTAINER" ]; then
  echo "   - skipped in a container"
elif command -v ghostty >/dev/null 2>&1; then
  echo "   ✓ ghostty"
else
  # Record the failure because verify_install does not test Ghostty's binary.
  FAILED_PKGS+=" ghostty"
  echo "   ✗ ghostty — no direct package for $PM. Options:"
  case "$PM" in
    apt)    echo "       • community .deb: https://github.com/mkasberg/ghostty-ubuntu" ;;
    dnf)    echo "       • COPR: sudo dnf copr enable scottames/ghostty && sudo dnf install ghostty" ;;
  esac
  echo "       • snap:     sudo snap install ghostty --classic"
  echo "       • AppImage: https://ghostty.org/docs/install/binary (any distro)"
fi

# ---------------------------------------------------------------------------
# 6. Nerd Font
# ---------------------------------------------------------------------------
# Use Arch's package or download the release zip into ~/.local/share/fonts for theme glyphs.
echo "==> Installing JetBrainsMono Nerd Font"
if [ -n "$IN_CONTAINER" ]; then
  echo "   - skipped in a container"
elif fc-list 2>/dev/null | grep -i "JetBrainsMono Nerd Font" >/dev/null; then
  echo "   ✓ already installed"
elif [ "$PM" = pacman ] && pm_install ttf-jetbrains-mono-nerd >>"$LOG" 2>&1; then
  echo "   ✓ ttf-jetbrains-mono-nerd"
elif command -v curl >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1; then
  _fontdir="$HOME/.local/share/fonts"
  mkdir -p "$_fontdir"
  _fonttmp="$(mktemp -d)"
  if download_desktop_asset ryanoasis/nerd-fonts v3.5.1 JetBrainsMono.zip "$_fonttmp/font.zip" >>"$LOG" 2>&1 \
     && unzip -oq "$_fonttmp/font.zip" -d "$_fontdir" >>"$LOG" 2>&1
  then
    rm -rf "$_fonttmp"
    fc-cache -f >>"$LOG" 2>&1 || true
    echo "   ✓ installed to $_fontdir"
  else
    rm -rf "$_fonttmp"
    # Record the failure because fonts have no binary for verify_install to detect.
    FAILED_PKGS+=" font-jetbrains-mono-nerd-font"
    echo "   ✗ download failed — see $LOG"
  fi
else
  FAILED_PKGS+=" font-jetbrains-mono-nerd-font"
  echo "   ✗ need curl + unzip to fetch the font"
fi

# ---------------------------------------------------------------------------
# 7. Report what no repo could provide, with fallback recipes
# ---------------------------------------------------------------------------
hint() {
  case "$1" in
    starship)  echo "curl -sS https://starship.rs/install.sh | sh" ;;
    atuin)     echo "curl --proto '=https' --tlsv1.2 -LsSf https://setup.atuin.sh | sh" ;;
    zoxide)    echo "curl -sSfL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh" ;;
    # yazi-build replaces the retired split crates. --force overwrites their installed binaries.
    yazi)      echo "cargo install --force yazi-build   (or GitHub releases)" ;;
    sesh)      echo "mise use -g go@latest && go install github.com/joshmedeski/sesh/v2@latest" ;;
    carapace)  echo "GitHub releases: https://github.com/carapace-sh/carapace-bin/releases" ;;
    herdr)     echo "Herdr agent workspaces — https://github.com/herdrdev/herdr/releases" ;;
    jq)        echo "JSON processor — GitHub releases: jqlang/jq" ;;
    worktrunk) echo "Git worktrees — https://worktrunk.dev/" ;;
    lazygit)   echo "go install github.com/jesseduffield/lazygit@latest   (or GitHub releases)" ;;
    git-delta) echo "cargo install git-delta   (or GitHub releases: dandavison/delta)" ;;
    gh)        echo "GitHub's repo: https://github.com/cli/cli/blob/trunk/docs/install_linux.md" ;;
    neovim)    echo "REQUIRED >= 0.13.0 for multicursors — GitHub releases (neovim/neovim)" ;;
    # Same story: .zshrc sources `fzf --zsh` (0.48+) and sets --color=selected-bg
    # (0.42+); Ubuntu 22.04's 0.29 makes every fzf call in the shell fail.
    fzf)       echo "REQUIRED >= 0.48 by .zshrc's 'fzf --zsh' — GitHub releases: junegunn/fzf" ;;
    zsh)       echo "REQUIRED — none of these dotfiles load without it" ;;
    chezmoi)   echo "REQUIRED — no config is deployed without it. GitHub releases: twpayne/chezmoi" ;;
    mise)      echo "GitHub releases: https://github.com/jdx/mise/releases" ;;
    # check.sh uses shellcheck to lint the install scripts.
    shellcheck) echo "used to lint these install scripts (and by check.sh) — not needed at runtime" ;;
    # Wayland and X11 halves of the same job. One of the two is enough; which one
    # depends on the session, so neither is individually required.
    wl-clipboard) echo "clipboard for tmux-yank + nvim's \"+ yanks (Wayland; xclip covers X11)" ;;
    xclip)     echo "clipboard for tmux-yank + nvim's \"+ yanks (X11; wl-clipboard covers Wayland)" ;;
    *)         echo "install manually" ;;
  esac
}

# Printed before the manual list, because it changes how to read it: these tools
# may be perfectly installable, just not in this hour.
if [ "$GH_RATE_LIMITED" -eq 1 ]; then
  echo ""
  echo "!! GitHub's API rate-limited us, so the release fallback could not run for"
  echo "   some tools — anything below may well be installable, just not right now."
  echo "   Either wait an hour and re-run, or raise the limit from 60/hour to 5000:"
  echo "     gh auth login --hostname github.com"
  echo "     GITHUB_TOKEN=… ./install.linux.sh"
fi

if [ ${#MISSING[@]} -gt 0 ]; then
  echo ""
  echo "==> Install these manually (no repo provided them):"
  printf '%s\n' "${MISSING[@]}" | awk 'NF && !seen[$0]++' | while read -r t; do
    printf '   - %-12s %s\n' "$t" "$(hint "$t")"
  done
fi

# Show unverified downloads on the terminal. Mismatches are rejected and reported as failures instead.
if [ ${#UNVERIFIED[@]} -gt 0 ]; then
  echo ""
  echo "!! Installed WITHOUT checksum verification:"
  printf '   - %s\n' "${UNVERIFIED[@]}"
fi

# ---------------------------------------------------------------------------
# 8. Optional per-machine install steps
# ---------------------------------------------------------------------------
# Optional machine-specific steps live in the ignored install.local.sh.
if [ -f "$DOTFILES/install.local.sh" ]; then
  echo ""
  echo "==> Running install.local.sh (machine-specific)"
  # shellcheck source=/dev/null
  # Continue to shared steps and verification even if local installation fails.
  source "$DOTFILES/install.local.sh" || true
fi

# ---------------------------------------------------------------------------
# 9. Shared tail + verification — install.common.sh (also used by install.sh)
# ---------------------------------------------------------------------------
INSTALL_RC=0
finish_install || INSTALL_RC=1

# ---------------------------------------------------------------------------
# 10. Make zsh the login shell — deliberately the LAST thing this script does
# ---------------------------------------------------------------------------
# Switch only after successful verification and an interactive confirmation.
if [ "$INSTALL_RC" -eq 0 ] && ZSH_PATH="$(command -v zsh)"; then
  CURRENT_SHELL="$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7)" || CURRENT_SHELL=""
  echo ""
  if [ "$CURRENT_SHELL" = "$ZSH_PATH" ]; then
    echo "==> Login shell already zsh"
  elif [ -t 0 ]; then
    printf '==> Change login shell from %s to %s? [Y/n] ' "${CURRENT_SHELL:-unknown}" "$ZSH_PATH"
    # Treat EOF as declining the shell change, not an installation failure.
    read -r _reply || _reply=n
    case "${_reply:-y}" in
      [Nn]*) echo "   skipped — run 'chsh -s $ZSH_PATH' when ready" ;;
      *)
        # chsh only accepts shells listed in /etc/shells.
        if ! grep -qxF "$ZSH_PATH" /etc/shells 2>/dev/null; then
          echo "$ZSH_PATH" | $SUDO tee -a /etc/shells >/dev/null 2>&1 || true
        fi
        chsh -s "$ZSH_PATH" && echo "   ✓ Login shell set. Log out and back in to use zsh." \
          || echo "   ✗ chsh failed — run 'chsh -s $ZSH_PATH' manually" ;;
    esac
  else
    echo "==> Non-interactive: login shell left as ${CURRENT_SHELL:-unknown}"
    echo "   run: chsh -s $ZSH_PATH"
  fi
fi

exit "$INSTALL_RC"
