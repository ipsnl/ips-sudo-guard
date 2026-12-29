#!/bin/sh
set -e
cd "$(dirname "$0")"
for t in linux/amd64 linux/arm64 darwin/arm64 darwin/amd64; do
  CGO_ENABLED=0 GOOS=${t%/*} GOARCH=${t#*/} go build -trimpath -ldflags="-s -w" -o "dist/sudoguard-${t%/*}-${t#*/}" .
done
