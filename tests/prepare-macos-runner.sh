#!/usr/bin/env bash
set -euo pipefail

prepare_macos_runner() {
  [ "${RUNNER_OS:-}" = macOS ] && [ -n "${RUNNER_TEMP:-}" ] && [ "$(uname -s)" = Darwin ] || return 1
  # These preinstalled vendor tools are unrelated to the dotfiles.
  local tap formula prefix backup formulae taps
  taps="$(brew tap)"
  for tap in aws/tap azure/bicep hashicorp/tap; do
    if grep -Fxq "$tap" <<<"$taps"; then brew untap --force "$tap"; fi
  done
  prefix="$(brew --prefix)"
  formulae="$(brew list --formula)"
  # Remove managed command links, not libraries that installed tools still need.
  while IFS= read -r formula; do
    case "$formula" in openssl|openssl@*) brew unlink "$formula" ;; esac
  done <<<"$formulae"
  if [ -e "$prefix/bin/openssl" ] || [ -L "$prefix/bin/openssl" ]; then
    [ ! -d "$prefix/bin/openssl" ] || return 1
    backup="$(mktemp -d "$RUNNER_TEMP/dotfiles-openssl.XXXXXX")"
    mv "$prefix/bin/openssl" "$backup/openssl"
    echo "Saved the runner's unmanaged OpenSSL command in $backup/openssl"
  fi
}

prepare_macos_runner
