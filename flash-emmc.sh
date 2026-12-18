#!/bin/sh
set -eu

die() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        "usage: $0 [--yes] image.img.gz [rk3399_loader.bin]" \
        "" \
        "Writes a complete compressed disk image to the eMMC of the single" \
        "RK3399 device in Maskrom mode. Overwrites the image-sized region from sector zero."
}

assume_yes=0
if [ "${1:-}" = "--yes" ]; then
    assume_yes=1
    shift
fi
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { usage >&2; exit 2; }

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=$1
loader=${2:-$root/rk3399_loader_v1.27.126.bin}

command -v rkdeveloptool >/dev/null 2>&1 || die "rkdeveloptool is not on PATH"
[ -f "$image" ] || die "image not found: $image"
[ -f "$loader" ] || die "loader not found: $loader"
umask 077
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/rockpi-flash.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT
trap 'exit 1' HUP INT TERM
staged=$tmpdir/image.gz
raw=$tmpdir/image
cat < "$image" > "$staged"
gzip -t < "$staged" || die "image gzip integrity check failed"

checksum=$image.sha256
if [ -f "$checksum" ]; then
    # Read one digest, never follow filenames supplied by a sidecar.
    expected=$(awk 'NR != 1 || length($1) != 64 || $1 ~ /[^[:xdigit:]]/ {exit 1}
                    {print tolower($1)} END {if (NR != 1) exit 1}' < "$checksum") || die 'invalid checksum file'
    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum < "$staged") || die 'sha256sum failed'
    else
        actual=$(shasum -a 256 < "$staged") || die 'shasum failed'
    fi
    [ "${actual%% *}" = "$expected" ] || die "checksum mismatch: $image"
else
    die "checksum file not found: $checksum"
fi

devices=$(rkdeveloptool ld) || die "could not list Rockchip devices (try sudo)"
printf '%s\n' "$devices"
printf '%s\n' "$devices" | awk 'NF {n++; if (/Maskrom/ && !/Loader/) ready++} END {exit !(n==1 && ready==1)}' ||
    die "expected exactly one device in Maskrom mode"

if [ "$assume_yes" -ne 1 ]; then
    printf '%s' "Type FLASH to overwrite the image-sized region of eMMC from sector zero: "
    read -r answer
    [ "$answer" = FLASH ] || die "cancelled"
fi

printf '%s\n' "Decompressing $image..."
gzip -dc < "$staged" > "$raw"

printf '%s\n' "Loading temporary RK3399 USB helper..."
rkdeveloptool db "$loader"

printf '%s\n' "Writing the complete image from sector zero..."
rkdeveloptool wl 0 "$raw"

printf '%s\n' "Resetting the board..."
rkdeveloptool rd
printf '%s\n' "Flash completed successfully."
