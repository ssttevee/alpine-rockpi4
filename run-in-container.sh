#!/bin/sh
#
# Convenience wrapper: run ./build.sh inside a throwaway Alpine container.
# Requires docker or podman on the host. The workspace is bind-mounted at
# /workspace; no dedicated image is built or maintained. A 64-bit ARM host
# (e.g. Apple Silicon) yields native aarch64 builds; elsewhere the kernel
# would need cross-compiling, which build.sh does not attempt.
set -eu

top=$(cd "$(dirname "$0")" && pwd)

engine=
for e in docker podman; do
    command -v "$e" >/dev/null 2>&1 && engine=$e && break
done
[ -n "$engine" ] || { echo "error: docker or podman required" >&2; exit 1; }

image=${CONTAINER_IMAGE:-alpine:3.24}

if [ -n "${ABUILD_USERDIR:-}" ]; then
    abuild_userdir=$(cd "$ABUILD_USERDIR" && pwd) \
        || { echo "error: ABUILD_USERDIR not found: $ABUILD_USERDIR" >&2; exit 1; }
    exec "$engine" run --rm -t \
        -v "$top":/workspace \
        -v "$top/.cache/apkhost":/var/cache/apk \
        -v "$abuild_userdir":"$abuild_userdir":ro \
        -e ABUILD_USERDIR="$abuild_userdir" \
        -w /workspace \
        "$image" sh -c '
            set -e
            apk add --no-cache \
                ca-certificates sudo fakeroot git curl wget \
                build-base abuild openssl alpine-conf squashfs-tools mtools \
                gcc-aarch64-none-elf gcc-arm-none-eabi \
                sfdisk util-linux-misc xz zstd cpio pigz bison flex \
                python3 py3-setuptools python3-dev swig bash openssl-dev gnutls-dev \
                py3-elftools \
                grub grub-efi
            apk update
            exec ./build.sh
        '
fi

exec "$engine" run --rm -t \
    -v "$top":/workspace \
    -v "$top/.cache/apkhost":/var/cache/apk \
    -w /workspace \
    "$image" sh -c '
        set -e
        apk add --no-cache \
            ca-certificates sudo fakeroot git curl wget \
            build-base abuild openssl alpine-conf squashfs-tools mtools \
            gcc-aarch64-none-elf gcc-arm-none-eabi \
            sfdisk util-linux-misc xz zstd cpio pigz bison flex \
            python3 py3-setuptools python3-dev swig bash openssl-dev gnutls-dev \
            py3-elftools \
            grub grub-efi
        apk update
        exec ./build.sh
    '
