#!/bin/sh
# Make a standalone local abuild input tree without modifying the checkout.
set -eu
case ${1:-} in /*) ;; *) echo 'usage: sh tools/build.sh /absolute/package-root' >&2; exit 2;; esac
out=$1
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
port=$work/local/rockpi4-tools
mkdir -p "$port"
cp LICENSE stage-kernel.sh init-media.sh clock.sh select-media.sh \
    mkimg.rockpi4bplus.sh audio-dtb.sh tools/APKBUILD tools/rockpi-info \
    tools/rockpi-update-kernel "$port/"
abuild -C "$port" checksum
# Shell-only package: do not install target dependencies on the build host.
abuild -C "$port" -P "$out" -d
