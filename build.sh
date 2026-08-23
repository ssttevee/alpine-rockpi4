#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=rock-pi-4b-plus-image-builder

mkdir -p "$root/output" "$root/.cache"
docker build -t "$image" "$root"
docker run --rm \
  -e ALPINE_ARCHIVE="${ALPINE_ARCHIVE:-}" \
  -e UBOOT_VERSION="${UBOOT_VERSION:-v2026.07}" \
  -e TFA_VERSION="${TFA_VERSION:-v2.13.0}" \
  -v "$root:/workspace:ro" \
  -v "$root/output:/output" \
  -v "$root/.cache:/cache" \
  "$image"
