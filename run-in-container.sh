#!/bin/sh
set -eu
: "${ALPINE_VERSION=3.25.1}"
[ "${ROCKPI_FIRMWARE_PROFILE:-full}" = full ] || {
    echo 'Only full firmware is supported; the filtered profile was retired' >&2; exit 2
}
# Peeled commits of reviewed Alpine release tags. A workflow pin
# is an assertion, never permission to replace the reviewed commit.
case $ALPINE_VERSION in
    3.25.1) pin=23591324c1a3658d08c79dbf8ddda4dec89627a4 ;;
    3.24.4) pin=105b835acd9971b9770fb61f5a1ddcc133c180dc ;;
    *) echo "Unreviewed Alpine release: $ALPINE_VERSION" >&2; exit 2 ;;
esac
[ "${ROCKPI_APORTS_COMMIT-$pin}" = "$pin" ] || {
    echo "Wrong aports commit for v$ALPINE_VERSION" >&2; exit 2
}
if [ "${1-}" = --check-aports ]; then
    : "${ROCKPI_APORTS_COMMIT:?missing aports commit}"
    tag=$(git -C aports rev-parse --verify "refs/tags/v$ALPINE_VERSION^{commit}")
    head=$(git -C aports rev-parse --verify 'HEAD^{commit}')
    [ "$tag" = "$pin" ] && [ "$head" = "$pin" ] || {
        echo "Unexpected aports revision for v$ALPINE_VERSION: tag=$tag HEAD=$head expected=$pin" >&2
        exit 1
    }
    exit 0
fi
cd "$(dirname "$0")"
engine=${ENGINE:-docker}
# For remote Docker, supply the equivalent absolute path on the daemon host.
root=${HOST_PROJECT:-$PWD}
inputs=${BOARD_INPUT:-$root/board-input}
mkdir -p output
exec "$engine" run --rm --cpus=8 --memory=8g \
    -v "$root:/project:ro" -v "$root/output:/output" -v "$inputs:/input:ro" \
    -e ALPINE_VERSION="$ALPINE_VERSION" -e OUTPUT_OWNER="$(id -u):$(id -g)" \
    -e ROCKPI_APORTS_COMMIT="$pin" \
    -e ROCKPI_FIRMWARE_PROFILE=full \
    -w /project "alpine:${ALPINE_VERSION%.*}" sh /project/build.sh
