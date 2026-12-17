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
    u-boot-rockpi4-2026.07-r0.apk
```

```sh
./run-in-container.sh
# To override the release:
ALPINE_VERSION=3.24.4 ./run-in-container.sh
```

The release selects the Alpine container branch, aports tag, main/community branch and image name. The mirrors roll forward; the build rejects a different `alpine-release` version rather than mislabeling the media. This is not a historical package snapshot. New branches need compatible board APKs; the kernel is independently versioned. `BOARD_INPUT` and `HOST_PROJECT` override absolute paths **on the Docker daemon host**. For CharlesNAS:

```sh
HOST_PROJECT=/mnt/user/appdata/hermes-agent/projects/rockpi4-image \
BOARD_INPUT=/mnt/user/appdata/hermes-agent/projects/rocklab/release-input \
./run-in-container.sh
```

Only use `build.sh` inside the disposable builder: it installs tools and modifies the container's build configuration. No host signing key or block device is needed. `mkimage` signs the diskless APK index and modloop with a fresh disposable key. This is not secure boot or a durable release signature. Keep the input public keys from a trusted source and verify the output checksum separately.

## Architecture and tests

`mkimg.rockpi4bplus.sh` is an Alpine mkimage plugin. It selects `linux-rockpi4`, adds firmware and early PL330 DMA, stages only the matching bootloader, and gives GRUB the 4B+ Linux DT rather than the 4A control DT. The only upstream patch removes `--no-chown` for apk-tools 3 as root. Run `sh test-profile.sh /path/to/aports/scripts` to check configuration generation.

`pack.sh` checks the configuration, module and firmware inventory, modloop signature, release and boot paths. It writes the combined loader at sector 64, FAT32 at sector 32768 and compares critical files read back from the finished media. Output: `output/*.img.gz` and sidecar SHA-256. No installer overlay or automatic eMMC writes. U-Boot console: 1500000 8N1; Linux: 115200 8N1.

Test on removable media first. Existing eMMC U-Boot can load an SD operating system without testing the new SD bootloader. Confirm the early banner, selected DT, kernel, APK repository, loop backing file and audio devices independently. `flash-emmc.sh` is destructive recovery tooling only; use an explicit image and verified loader. It overwrites the image-sized region, not the entire chip. See [HISTORY.md](HISTORY.md) for earlier hardware investigation.
