# Diskless Alpine for Radxa ROCK Pi 4B+

This image uses Alpine's release scripts and stock userland. It consumes three separately built, trusted APKs instead of compiling Linux, U-Boot or TF-A during assembly. The source recipes are in `alpine-linux-packages/rockpi4/`. This is a development build: do not distribute the Ampak firmware without verifying its license.

## Build

Use Docker or set `ENGINE=podman`. Run from a trusted checkout with a fresh `output/` directory. Stage exactly one version of each package under `board-input/` (ignored by Git):

```text
board-input/
  keys/                        # trusted APK signer public keys only, original names
  aarch64/
    linux-rockpi4-6.18.44-r0.apk
    rockpi4b-plus-firmware-1.0.0-r1.apk
    u-boot-rockpi4-2026.07-r1.apk
```

```sh
./run-in-container.sh
# To override the release:
ALPINE_VERSION=3.24.4 ./run-in-container.sh
```

The release selects the Alpine container branch, aports tag, main/community branch and image name. The mirrors roll forward; the build rejects a different `alpine-release` version rather than mislabeling the media. This is not a historical package snapshot. New branches need compatible board APKs; the kernel is independently versioned. `BOARD_INPUT` and `HOST_PROJECT` override absolute paths **on the Docker daemon host**. For CharlesNAS:

```sh
HOST_PROJECT=/mnt/user/appdata/hermes-agent/projects/rockpi4-image \
BOARD_INPUT=/mnt/user/appdata/hermes-agent/projects/rocklab/sd-input \
./run-in-container.sh
```

Only use `build.sh` inside the disposable builder: it installs tools and modifies the container's build configuration. No host signing key or block device is needed. `mkimage` signs the diskless APK index and modloop with a fresh disposable key. This is not secure boot or a durable release signature. Keep the input public keys from a trusted source and verify the output checksum separately.

## Supervised SD → eMMC provisioning

Use a pristine card written from this builder's **1 GiB** image. Do not add the installer to the FAT volume: that changes the digest. Compute `raw_sha` on the build host from the exact trusted artifact (`set -o pipefail; gzip -dc "$image" | sha256sum` in Bash). This is not the compressed `.sha256` sidecar. Transfer `install-emmc.sh` separately to RAM, e.g. `/tmp` via the bench console. It is not shipped on the image or invoked at boot.

On the ROCK Pi, boot from SD, confirm the eMMC is expendable and idle, retain recovery media, and use stable power. Run as root on Alpine, not on the management Pi. Enter the trusted digest, then compare the displayed target CID with the intended physical board. Only after explicit approval:

```sh
sh /tmp/install-emmc.sh "$raw_sha"                       # check only
sh /tmp/install-emmc.sh "$raw_sha" --write "$emmc_cid"  # destructive
```

The write replaces the partition table, bootloader and first 1 GiB of the eMMC user area, not the entire chip. Existing data can become inaccessible. This is a supervised tool for the stock, single-user diskless environment: never hot-swap media or start other storage tasks. Wait for `READBACK VERIFIED` before shutdown. On errors keep the SD inserted, inspect the failure, and do not automatically retry. After power-off remove SD to test eMMC by itself.

Offline tests use ordinary files and simulated sysfs in a disposable container, not actual block devices:

```sh
tar cf - install-emmc.sh test-install.py | docker run --rm -i --network none --cap-drop ALL python:3.12-alpine sh -ec 'cd /tmp; tar xf -; python test-install.py -v'
```

## Architecture and tests

`mkimg.rockpi4bplus.sh` selects `linux-rockpi4`, firmware and early PL330 DMA. U-Boot r1 prefers `/boot/rockpi4.scr` on SD, then eMMC. This is a trusted removable-media boot policy; remove untrusted cards. The script boots the unmodified EFI kernel with the external 4B+ DT via `bootefi`, without GRUB or extlinux. A root `boot.scr` copy supports standard script discovery. With an older eMMC bootloader, stop autoboot and run `bootmeth order script` then `bootflow scan -lb mmc1` to select SD explicitly. Do not save these settings. The BootROM still prefers a valid eMMC loader, so use the Maskrom button to test the SD loader itself.

The DT aliases fix mmc0=eMMC and mmc1=SD. `boot.cmd` passes the selected partition's `alpine_repo=`. Alpine normally locates overlays and modloops independently of that argument. `init-media.sh` inserts `select-media.sh` after diskless discovery in the builder's initramfs, removing competing media mounts and overlay candidates before package installation. Other devices remain accessible as block devices. This assumes the stock board DT, first FAT partition and stock mount paths; alternate media layouts or overlays changing those paths require separate testing. Regenerate with this builder, not a bare `update-kernel`, to retain the initramfs customization. The aports patch removes `--no-chown` for apk-tools 3 as root. Run `sh test-profile.sh /path/to/aports/scripts` to check configuration generation and both simulated MMC layouts.

`pack.sh` checks the configuration, module and firmware inventory, modloop signature, release and boot paths. It writes the combined loader at sector 64, FAT32 at sector 32768 and compares critical files read back from the finished media. Output: `output/*.img.gz` and sidecar SHA-256. No installer overlay or automatic eMMC writes. U-Boot console: 1500000 8N1; Linux: 115200 8N1.

Test on removable media first. Existing eMMC U-Boot can load an SD operating system without testing the new SD bootloader. Confirm the early banner, selected DT, kernel, APK repository, loop backing file and audio devices independently. `flash-emmc.sh` is destructive recovery tooling only; use an explicit image and verified loader. It overwrites the image-sized region, not the entire chip. See [HISTORY.md](HISTORY.md) for earlier hardware investigation.
