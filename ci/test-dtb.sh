#!/bin/sh
# Check the stock distribution tree, not the custom board APK or hardware.
set -eu
series=${1:?Alpine branch required}
image=${2:?CI image required}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
docker run --rm -i --user nobody --cap-drop ALL --security-opt no-new-privileges \
    --read-only --tmpfs /tmp:size=384m -w /tmp "alpine:$series" sh -s \
    < ci/fetch-dtb.sh > "$work/board.dtb"
test -s "$work/board.dtb"
tar cf - audio-dtb.sh test-audio-dtb.sh test-overlay-dtb.sh overlays -C "$work" board.dtb |
    docker run --rm -i --pull=never --user nobody --network none --cap-drop ALL \
        --security-opt no-new-privileges --read-only --tmpfs /tmp "$image" sh -ec '
            tar xf -
            sha256sum board.dtb
            sh test-audio-dtb.sh board.dtb
            sh test-overlay-dtb.sh board.dtb
        '
