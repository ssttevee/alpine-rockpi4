#!/bin/sh
# No host mounts, devices, keys or generated files in the checkout.
set -eu
cd "$(dirname "$0")/.."
tar cf - tools/APKBUILD tools/build.sh tools/rockpi-info tools/rockpi-update-kernel \
    tools/test-installed.sh LICENSE stage-kernel.sh init-media.sh clock.sh select-media.sh \
    mkimg.rockpi4bplus.sh audio-dtb.sh | docker run --rm -i alpine:3.25 sh -ec '
    mkdir /project && cd /project && tar xf -
    apk add -q --no-cache abuild
    adduser -D -G abuild builder
    su builder -c "abuild-keygen -anq"
    cp /home/builder/.config/abuild/*.rsa.pub /etc/apk/keys/
    su builder -c "sh tools/build.sh /home/builder/packages"
    set -- /home/builder/packages/*/*/rockpi4-tools-*.apk
    test "$#" = 1
    apk verify "$1"
    apk verify "${1%/*}/APKINDEX.tar.gz"
    tar tzf "$1" > /tmp/archive
    if grep -E "^\\.(pre-|post-|trigger)" /tmp/archive; then exit 1; fi
    apk add -q --no-cache "$1"
    sh tools/test-installed.sh --disposable-container
'
