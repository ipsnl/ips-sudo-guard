#!/bin/sh
# Installs the latest sudoguard release as /usr/local/bin/sudog.
set -eu

# Everything is in a function, so a half-downloaded script does nothing.
main() {
  os=$(uname -s) arch=$(uname -m)
  case "$os/$arch" in
    Linux/x86_64) target=linux-amd64 ;;
    Linux/aarch64) target=linux-arm64 ;;
    Darwin/arm64) target=darwin-arm64 ;;
    Darwin/x86_64) target=darwin-amd64 ;;
    *) echo "sudog: no build for $os/$arch" >&2; exit 1 ;;
  esac

  sudo=
  if [ "$(id -u)" != 0 ]; then
    command -v sudo >/dev/null || { echo "sudog: sudo is not installed; run this installer as root" >&2; exit 1; }
    sudo=sudo
  fi

  tmp=$(mktemp)
  trap 'rm -f "$tmp"' EXIT
  curl -fsSL "https://github.com/ipsnl/ips-sudo-guard/releases/latest/download/sudoguard-$target" -o "$tmp"
  $sudo mkdir -p /usr/local/bin
  $sudo install -m 755 "$tmp" /usr/local/bin/sudog
  echo "Installed /usr/local/bin/sudog. Try: sudog status $(id -un)"
}

main
