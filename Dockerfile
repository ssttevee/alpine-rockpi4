FROM debian:trixie-slim

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    bc bison build-essential ca-certificates cpio device-tree-compiler dosfstools fdisk flex \
    dwarves gcc-aarch64-linux-gnu gcc-arm-none-eabi git gzip kmod libelf-dev libgnutls28-dev libssl-dev mtools perl python3-dev python3-pyelftools python3-setuptools \
    rsync squashfs-tools swig wget xz-utils zstd \
    && rm -rf /var/lib/apt/lists/*

COPY scripts/build-image.sh /usr/local/bin/build-image
ENTRYPOINT ["/usr/local/bin/build-image"]
