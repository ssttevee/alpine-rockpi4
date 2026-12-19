#!/bin/sh
# Run in the same shell environment as stock mkimage, before the large download.
set -eu
[ "$(id -u)" != 0 ] || { echo 'mkimage must not run as root' >&2; exit 1; }
[ -r "$HOME/.mkimage/mkimg.rockpi4bplus.sh" ]
[ -r "${PACKAGER_PRIVKEY:?}" ] && [ -r "$PACKAGER_PRIVKEY.pub" ] || exit 1
[ -r "$work/rockpi-init" ]
[ -r "$work/repo/aarch64/APKINDEX.tar.gz" ]
# Exercise apk-tools' user-mode database and the fakeroot path used by update-kernel.
probe=$(mktemp -d "$work/mkwork/test.XXXXXX")
trap 'rm -rf "$probe"' EXIT
apk --no-network --arch aarch64 --root "$probe/user" add --initdb --no-chown
fakeroot apk --no-network --arch aarch64 --root "$probe/root" add --initdb
