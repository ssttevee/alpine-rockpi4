#!/bin/sh
set -eu
cd "$(dirname "$0")"
: "${ALPINE_VERSION:=3.25.1}"
printf '%s\n' "$ALPINE_VERSION" | grep -Eq '^3\.[0-9]+\.[0-9]+$' || exit 2
engine=${ENGINE:-docker}
# For remote Docker, supply the equivalent absolute path on the daemon host.
root=${HOST_PROJECT:-$PWD}
inputs=${BOARD_INPUT:-$root/board-input}
mkdir -p output
exec "$engine" run --rm --cpus=8 --memory=8g \
    -v "$root:/project:ro" -v "$root/output:/output" -v "$inputs:/input:ro" \
    -e ALPINE_VERSION="$ALPINE_VERSION" -e OUTPUT_OWNER="$(id -u):$(id -g)" \
    -e ROCKPI_FIRMWARE_PROFILE="${ROCKPI_FIRMWARE_PROFILE:-distribution}" \
    -w /project "alpine:${ALPINE_VERSION%.*}" sh /project/build.sh
