#!/bin/sh
set -eu

die() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        "usage: $0 [--yes] [image.img.gz] [rk3399_loader.bin]" \
        "" \
        "Writes a complete compressed disk image to the eMMC of the single" \
        "RK3399 device connected in Maskrom mode. All eMMC data is erased."
}

assume_yes=0
if [ "${1:-}" = "--yes" ]; then
    assume_yes=1
    shift
fi
[ "$#" -le 2 ] || { usage >&2; exit 2; }

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=${1:-$root/output/alpine-rock-pi-4b-plus-3.24.1-aarch64-debug.img.gz}
loader=${2:-$root/rk3399_loader_v1.27.126.bin}

command -v rkdeveloptool >/dev/null 2>&1 || die "rkdeveloptool is not on PATH"
[ -f "$image" ] || die "image not found: $image"
[ -f "$loader" ] || die "loader not found: $loader"
gzip -t "$image" || die "image gzip integrity check failed"

checksum=$image.sha256
if [ -f "$checksum" ]; then
    image_dir=$(CDPATH= cd -- "$(dirname -- "$image")" && pwd)
    checksum_name=$(basename -- "$checksum")
    if command -v sha256sum >/dev/null 2>&1; then
        (cd "$image_dir" && sha256sum -c "$checksum_name")
    else
        (cd "$image_dir" && shasum -a 256 -c "$checksum_name")
    fi
else
    die "checksum file not found: $checksum"
fi

devices=$(rkdeveloptool ld) || die "could not list Rockchip devices (try sudo)"
printf '%s\n' "$devices"
maskrom_count=$(printf '%s\n' "$devices" | grep -c 'Maskrom' || true)
[ "$maskrom_count" -eq 1 ] || die "expected exactly one device in Maskrom mode"

if [ "$assume_yes" -ne 1 ]; then
    printf '%s' "Type FLASH to erase that device's eMMC and continue: "
    read -r answer
    [ "$answer" = FLASH ] || die "cancelled"
fi

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/rockpi-flash.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT INT TERM
raw=$tmpdir/$(basename -- "${image%.gz}")

printf '%s\n' "Decompressing $image..."
gzip -dc "$image" > "$raw"

printf '%s\n' "Loading temporary RK3399 USB helper..."
rkdeveloptool db "$loader"

printf '%s\n' "Writing the complete image from sector zero..."
rkdeveloptool wl 0 "$raw"

printf '%s\n' "Resetting the board..."
rkdeveloptool rd
printf '%s\n' "Flash completed successfully."
