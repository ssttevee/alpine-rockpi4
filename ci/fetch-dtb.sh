#!/bin/sh
# Run in a disposable Alpine container. Only the verified DTB goes to stdout.
set -eu
keys=/usr/share/apk/keys/aarch64
apk --no-cache --arch aarch64 --keys-dir "$keys" fetch linux-lts >&2
apk --no-network --keys-dir "$keys" verify linux-lts-*.apk >&2
tar -xOzf linux-lts-*.apk boot/dtbs-lts/rockchip/rk3399-rock-pi-4b-plus.dtb
