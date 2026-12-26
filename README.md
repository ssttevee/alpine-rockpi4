# Diskless Alpine for Radxa ROCK Pi 4B+

[**Download 0.1.0-rc.2 (.img.gz)**](https://github.com/ssttevee/alpine-rockpi4/releases/download/0.1.0-rc.2/alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img7-tools.img.gz) · [Checksums and all assets](https://github.com/ssttevee/alpine-rockpi4/releases/tag/0.1.0-rc.2) · [Quick start](QUICKSTART.md)

An unofficial **prerelease** for the ROCK Pi 4B+ (RK3399/OP1): Alpine 3.25.1 aarch64, Linux 7.3.9 and U-Boot 2026.07. One image boots from microSD or onboard eMMC. Alpine runs from RAM; changes disappear at reboot unless you [configure persistence](PROVISIONING.md). The optional configuration tools are available offline, not preinstalled.

RC2 passed installation from microSD, standalone eMMC boot and offline persistence checks. On configured eMMC, all 20 warm restarts and 20 cold boots passed. **Six-core endurance is incomplete:** with only a thermal pad, the test stopped at 80 °C. Bluetooth can time out after idle; avoid unattended deep sleep. The pinned kernel misses later stable-branch fixes until updated. Review [release notes](RELEASE-NOTES.md) and [hardware results](HARDWARE.md#rc2-revision-7) before deployment.

[Release builds](RELEASE.md) · [Device tree overlays](OVERLAYS.md) · [Updates and recovery](UPGRADING.md)

## First boot

1. [Verify the download and raw image](QUICKSTART.md#1-download-and-verify), then write the `.img` to a **whole spare microSD card**, not a partition. This destroys its previous contents. For eMMC installation, keep the card pristine: do not resize it or save changes to it.
2. With power disconnected, insert the card and connect HDMI and a keyboard, or a suitable debug UART. Use normal USB-C power. No USB-A-to-A cable or Rockchip loader is needed for the SD procedure.
3. Remove untrusted cards before power-on. The supplied eMMC bootloader prefers the SD script without authenticating it. If an older eMMC installation takes precedence, hold **Maskrom** while applying power and release at the first TPL banner.
4. Log in locally as `root` with no password on a fresh image. Set a password before enabling remote access. Check `cat /etc/apk/repositories` and `cat /sys/block/loop*/loop/backing_file` before provisioning: both should point into `/media/mmcblk1p1` for SD. On eMMC alone expect `/media/mmcblk0p1`.

## Build

Building is optional. Use x86-64 Linux with Git, Bash, Python 3.9+, GNU tar and Docker. No ARM emulation or personal signing key is required. The wrapper fetches the [pinned board package sources](https://github.com/ssttevee/alpine-linux-packages/tree/42bc7e35fb5c4880318d7ed3994d3f2bd23bf83d/rockpi4) or accepts a [clean local checkout](RELEASE.md) via `BOARD_REPO`. Both kernel tracks use board configuration and packaging without board-specific Linux source changes.

```bash
./build-release.sh --check                 # verify the default release and kernel locks
./build-release.sh --with-tools --revision 7 3.25.1  # RC2 options, not guaranteed identical bytes
./build-release.sh                         # Alpine v3.25.1 tag: linux-lts 7.3.9
./build-release.sh 3.24.4                  # Alpine v3.24.4 tag: linux-lts 6.18.60
./build-release.sh --kernel current 3.24.4 # optional 7.3.10 with RK3399 HEVC decoding
```

Choose one build. Each stable release follows its own `linux-lts` version and package revision by default. Only 3.24.4 offers the experimental `current` override. The wrapper builds from **committed HEAD**, not local edits. The first run compiles Linux, so allow substantial time and disk space. Results go in separate revisioned directories under `output/releases/`. See [release options](RELEASE.md) for trusted APK reuse, remote Docker paths and review-only version proposals. The optional `rockpi-config` menu is built separately from `rockpi4/rockpi4-tools` in the companion package checkout. It is neither installed nor required by the image.

### Optional offline tools

`./build-release.sh --with-tools` adds `rockpi4-tools`, `rockpi4b-plus-ucm`, `alsa-utils` and their dependencies to the signed boot repository. It does not install them on first boot. With that medium selected, run `apk --no-network add rockpi4-tools` then `rockpi-config`. For audio, use `apk --no-network add rockpi4b-plus-ucm alsa-utils`. Save the desired world with LBU for diskless persistence. The standard image keeps the original three inputs.

### Separate package and image builds

For development with two local sibling checkouts, start in the image repository:

```bash
git -C ../alpine-linux-packages rev-parse HEAD # expected 42bc7e35fb5c4880318d7ed3994d3f2bd23bf83d
bash ../alpine-linux-packages/rockpi4/build.sh "$PWD/board-input"
./run-in-container.sh
```

For subsequent image-only builds, reuse `board-input/` (ignored by Git). Use an empty `output/` directory to avoid overwriting an earlier build. The image step accepts `ENGINE=podman` as an alternative to Docker. Supply exactly one version of each board package:

```text
board-input/
  keys/                        # trusted APK signer public keys only, original names
  aarch64/
    linux-rockpi4-7.3.9-r0.apk
    rockpi4b-plus-firmware-1.0.0-r2.apk
    u-boot-rockpi4-2026.07-r2.apk
```

```sh
./run-in-container.sh
# With separately prepared 3.24.4 board packages:
ALPINE_VERSION=3.24.4 ./run-in-container.sh
```

The default kernel recipe and image scripts come from the same reviewed Alpine point-release tag. Later branch kernel updates do not change that selection. **This can omit newer security fixes.** Check Alpine advisories and the [release policy](RELEASE.md) before deployment. The container and signed userspace repositories still roll forward; a different `alpine-release` version is rejected rather than mislabeling the media. This is not a historical package snapshot. `BOARD_INPUT` and `HOST_PROJECT` override absolute paths **on the Docker daemon host**. The project path must contain the same checkout and an existing `output/` directory on that host.

### Build outputs

- `.img.gz` and `.img.gz.sha256`: bootable disk image and its compressed download checksum.
- `.img.sha256`: checksum of the uncompressed 1 GiB image. Use this digest for the installer, not the download checksum.
- `.THIRD-PARTY-NOTICES.txt`: board Bluetooth firmware attribution and terms. Keep this file with the image.
- `.manifest.json`: image sizes and SHA-256 values, Alpine version, aports revision, kernel release, board package and boot file hashes. `image_source` identifies the mounted Git checkout (`-dirty` for local edits, `unknown` when unavailable). These records are not signatures. Keep them together: rebuilding the same version can produce different bytes.

Only use `build.sh` inside the disposable builder: it installs tools and modifies the container's build configuration. No host signing key or block device is needed. `mkimage` signs the diskless APK index and modloop with a fresh disposable key. This is not secure boot or a durable release signature. Keep the input public keys from a trusted source and verify the output checksum separately.

## System time and the optional RTC battery

Fresh installs use `swclock`. Without a battery, the RTC can reset to 2013 after power loss. The initramfs advances stale system time to at least the image build time without requiring a network connection. **This is not time synchronization.** Configure NTP or set UTC before relying on TLS.

A saved `apkovl` controls the boot services. If an older archive enables both `hwclock` and `swclock`, the [tested clock fix](HARDWARE.md#clock-recovery-on-739) keeps only `swclock` in RAM. Run `lbu commit` to save the correction.

With a [backup battery](https://docs.radxa.com/en/rock4/rock4ab-se/getting-started/interface-usage/rtc) fitted and **after verifying the system time**, opt into `hwclock` on an LBU-configured system:

```sh
hwclock -w -u
hwclock -r -u
rc-update del swclock boot
rc-update add hwclock boot
lbu commit
```

To revert, remove `hwclock` from `boot`, add `swclock` to `boot`, then run `lbu commit` and reboot.

## Supervised SD → eMMC provisioning

Use a pristine card written from the **1 GiB** tools image. Follow the [eMMC installation instructions](QUICKSTART.md#3-optional-install-to-onboard-emmc), including the separate factory GPT procedure if applicable. Do not add files to the FAT volume. Use the trusted raw `.img.sha256` value, not the compressed image hash.

On the ROCK Pi, boot from SD, confirm the eMMC is expendable and idle, retain recovery media, and use stable power. As root, install the utility in RAM and perform a read-only preflight:

```sh
apk --no-network add rockpi4-tools
printf 'Raw image SHA-256: '; read -r raw_sha
rockpi-config storage install check "$raw_sha"
```

The write replaces the partition table, bootloader and first 1 GiB of the eMMC user area. Existing data can become inaccessible. **This is not a secure erase.** GPT replacement requires separate approval for the final 33 sectors. Only paired, validated GPTs with 512-byte sectors and 128 entries of 128 bytes are supported. Stop on unsupported or ambiguous layouts. The underlying `install-emmc.sh` does not enforce the wrapper's multi-partition policy; do not call it directly to bypass a refusal. See [physical installation evidence](HARDWARE.md#factory-gpt-replacement-and-standalone-emmc-boot).

This is a supervised tool for the stock, single-user diskless environment: never hot-swap media or start other storage tasks. Wait for `READBACK VERIFIED` before shutdown. On errors keep the SD inserted, inspect the failure, and do not automatically retry. After power-off remove SD to test eMMC by itself.

Offline tests use ordinary files and simulated sysfs in a disposable container, not actual block devices:

```sh
tar cf - install-emmc.sh test-install.py | docker run --rm -i --network none --cap-drop ALL python:3.12-alpine sh -ec 'cd /tmp; tar xf -; python test-install.py -v'
```

## Architecture and tests

`mkimg.rockpi4bplus.sh` selects `linux-rockpi4`, firmware and early PL330 DMA. It renders `boot.cmd` as `/boot/rockpi4.scr` and `/boot.scr`. U-Boot calls `bootefi` with the EFI kernel and external 4B+ device tree, without GRUB or extlinux. With an older eMMC bootloader, stop autoboot and run `bootmeth order script` then `bootflow scan -lb mmc1` to select SD explicitly. Do not save these settings. See [boot selection and diagnostics](HARDWARE.md#how-boot-media-are-selected).

**Rebuild with this project, not a bare `update-kernel`.** `init-media.sh` adds `select-media.sh` and `clock.sh` to Alpine's initramfs. They keep the APK repository, saved configuration and modloop on the selected medium and apply the clock policy above. This assumes the stock MMC aliases, first FAT partition and standard mount paths.

Alpine's unmodified `mkimage.sh` and `update-kernel` run as an unprivileged builder with a disposable signing home. Container root handles setup and final packing. Run `sh test-profile.sh /path/to/aports/scripts` to check configuration generation and both simulated MMC layouts.

`pack.sh` checks the configuration, module and firmware inventory, modloop signature, release and boot paths. It writes the combined loader at sector 64, FAT32 at sector 32768 and compares critical files read back from the finished media. Output: `output/*.img.gz` and sidecar SHA-256. No installer overlay or automatic eMMC writes.

**Serial console:** Set UART2 to **1500000 baud, 8N1, no flow control** before applying power. Keep that setting through U-Boot, Linux and the Alpine login prompt. HDMI remains enabled. Use an adapter that supports 1.5 Mbaud and the board's logic levels.

Test on removable media first. Existing eMMC U-Boot can load an SD operating system without testing the new SD bootloader. Confirm the early banner, selected DT, kernel, APK repository, loop backing file and audio devices independently. `flash-emmc.sh` is destructive recovery tooling only; use an explicit image and verified loader. It overwrites the image-sized region, not the entire chip. See [HISTORY.md](HISTORY.md) for earlier hardware investigation.

## Licensing

The original build tools and documentation are [MIT licensed](LICENSE). Third-party components retain their own terms. The firmware package fetches the unmodified AP6212A1 Bluetooth patch from [Radxa](https://github.com/radxa/rkwifibt/tree/b61a1e8499a4f1956ef417cbcfaa6c2cf805ce08/firmware/broadcom/AP6212A1/bt). See the [release checklist](RELEASE.md#distribution) for licensing evidence, notices and source requirements. A successful build is not distribution clearance.
