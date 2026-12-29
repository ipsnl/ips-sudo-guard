#!/bin/sh
# Installs the latest sudoguard release to /usr/local/bin.
set -eu

# Everything is in a function, so a half-downloaded script does nothing.
main() {
  os=$(uname -s) arch=$(uname -m)
  case "$os/$arch" in
    Linux/x86_64) target=linux-amd64 ;;
    Linux/aarch64) target=linux-arm64 ;;
    Darwin/arm64) target=darwin-arm64 ;;
    *) echo "sudoguard: no build for $os/$arch" >&2; exit 1 ;;
  esac

  sudo=
  if [ "$(id -u)" != 0 ]; then
    command -v sudo >/dev/null || { echo "sudoguard: sudo is not installed; run this installer as root" >&2; exit 1; }
    sudo=sudo
  fi

  tmp=$(mktemp)
  trap 'rm -f "$tmp"' EXIT
  curl -fsSL "https://github.com/ipsnl/ips-sudo-guard/releases/latest/download/sudoguard-$target" -o "$tmp"
  $sudo mkdir -p /usr/local/bin
  $sudo install -m 755 "$tmp" /usr/local/bin/sudoguard
  echo "Installed /usr/local/bin/sudoguard. Try: sudoguard status $(id -un)"
}

main
