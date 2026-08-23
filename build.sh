#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
image=rock-pi-4b-plus-image-builder

mkdir -p "$root/output" "$root/.cache"
docker build -t "$image" "$root"
docker run --rm \
  -e ALPINE_ARCHIVE="${ALPINE_ARCHIVE:-}" \
  -e CUSTOM_KERNEL="${CUSTOM_KERNEL:-0}" \
  -e DISABLE_DRM="${DISABLE_DRM:-0}" \
  -e DISABLE_SIMPLEDRM="${DISABLE_SIMPLEDRM:-0}" \
  -e IMAGE_SIZE_MB="${IMAGE_SIZE_MB:-1024}" \
  -e KERNEL_DEBUG="${KERNEL_DEBUG:-0}" \
  -e VERBOSE_LOGLEVEL="${VERBOSE_LOGLEVEL:-1}" \
  -e INITCALL_DEBUG="${INITCALL_DEBUG:-1}" \
  -e DRM_DEBUG_MASK="${DRM_DEBUG_MASK:-0x1ff}" \
  -e WIFI_FIRMWARE="${WIFI_FIRMWARE:-1}" \
  -e SERIAL_BAUD="${SERIAL_BAUD:-1500000}" \
  -e UBOOT_VERSION="${UBOOT_VERSION:-v2026.07}" \
  -e TFA_VERSION="${TFA_VERSION:-v2.13.0}" \
  -v "$root:/workspace:ro" \
  -v "$root/output:/output" \
  -v "$root/.cache:/cache" \
  "$image"
