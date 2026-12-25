# ROCK Pi 4B+ quick start: diskless Alpine with optional tools

[Download 0.1.0-rc.2](https://github.com/ssttevee/alpine-rockpi4/releases/tag/0.1.0-rc.2) for Alpine 3.25.1 aarch64 with Linux 7.3.9. This is a prerelease. No local build is needed.

Start with a spare microSD. **Install to eMMC before saving anything to the card.** Resizing a partition or adding a file to the boot volume invalidates the installer checksum. To keep running from SD, skip section 3.

## 1. Download and verify

On a Linux host, save these three release assets in one empty directory. Keep their original filenames. GitHub's automatic source archives are not bootable.

- [Compressed disk image (.img.gz)](https://github.com/ssttevee/alpine-rockpi4/releases/download/0.1.0-rc.2/alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img7-tools.img.gz)
- [Download checksum (.img.gz.sha256)](https://github.com/ssttevee/alpine-rockpi4/releases/download/0.1.0-rc.2/alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img7-tools.img.gz.sha256)
- [Raw image checksum (.img.sha256)](https://github.com/ssttevee/alpine-rockpi4/releases/download/0.1.0-rc.2/alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img7-tools.img.sha256)

In that directory, verify the compressed file, decompress it and verify the result:

```sh
stem=alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img7-tools
sha256sum -c "$stem.img.gz.sha256" &&
  gzip -dk "$stem.img.gz" &&
  sha256sum -c "$stem.img.sha256"
```

**Stop unless both checks say `OK`.** Compare the first field in each checksum file with the published RC2 values:

| File | SHA-256 |
| --- | --- |
| Compressed `.img.gz` | `1f4d2090cb2c21d82f6079d1876a9357d3acab6b7d39b5b24b1b810eaea8ba30` |
| Raw `.img` (1 GiB) | `e07f96bfe6008c85e6bbb25225ef0d3090b824e6f51b1533211af00f8055d41b` |

Record the **raw** digest for the eMMC installer. Never substitute the compressed digest or one calculated from the card. Checksums detect changes, not who made the image. For a [local build](RELEASE.md), use its own trusted checksums, not the RC2 values.

## 2. Boot from microSD

1. Back up the card. Use an image writer to write the verified `.img` to the **whole microSD device**, not a partition. This destroys the old layout. Eject it without editing or resizing it.
2. With power off, insert only a trusted card: the supplied loader prefers SD scripts without authenticating them. Connect HDMI and a keyboard or a compatible UART2 adapter (1500000 baud, 8N1, no flow control). Apply USB-C power. If an existing eMMC loader ignores SD, see [recovery](#recovery-and-limits).
3. Log in locally as `root` with no password. Run `passwd` before enabling remote access. This change is in RAM until saved and does not transfer to eMMC. Check the running system:

```sh
cat /etc/apk/repositories
cat /sys/block/loop*/loop/backing_file
```

On fresh SD expect `/media/mmcblk1p1/apks` and `/media/mmcblk1p1/boot/modloop-rockpi4`. Stop if they disagree. An eMMC loader can start an SD system; a login prompt alone does not identify the medium.

## 3. Optional: install to onboard eMMC

**Back up eMMC first.** The write replaces the partition table, bootloader and first 1 GiB of the user area. It can make all previous data inaccessible and is not a secure erase. Keep stable power and the pristine recovery card. If the card was customized, write it afresh from the trusted image.

Boot the pristine card read-only as above. Leave eMMC unmounted and idle, with no swap or other storage tasks. On the **ROCK Pi**, install the tools from the SD repository into RAM. No separate script download is needed. Use `rockpi-config` → Storage → Install to eMMC for interactive guidance, or use the CLI below. Choose one path, not both.

```sh
apk --no-network add rockpi4-tools
apk info -v | grep -Fx rockpi4-tools-0.5.0-r2
printf 'Raw image SHA-256: '; read -r raw_sha
rockpi-config storage install check "$raw_sha"
```

The default check refuses multi-partition layouts. **Only** if the reason is existing partitions and you intend to discard all of them, request a read-only review of the paired factory GPT:

```sh
rockpi-config storage install check "$raw_sha" --erase-existing
```

Require `CHECK ONLY: no write requested` from the applicable check. Verify `/dev/mmcblk0`, capacity and the target eMMC CID against the intended board, not the source SD (`/dev/mmcblk1`). Check all partition rows. Stop on any discrepancy. Do not automatically pipe check output into a write. Never delete partitions to get past a refusal.

**Destructive: run only one matching command after verifying your backup.** For a non-GPT target accepted by the default check:

```sh
printf 'Confirmed eMMC CID: '; read -r emmc_cid
rockpi-config storage install write "$raw_sha" "$emmc_cid" --backup-confirmed
```

For a reviewed multi-partition GPT only, independently approve clearing the final 33 sectors after image readback. Enter the layout digest from the reviewed `LAYOUT_SHA256=` line. This does not preserve a data partition.

```sh
printf 'Confirmed eMMC CID: '; read -r emmc_cid
printf 'Reviewed layout SHA-256: '; read -r layout
rockpi-config storage install write "$raw_sha" "$emmc_cid" --backup-confirmed \
  --erase-existing "$layout" --clear-backup-gpt
```

For a single-partition GPT accepted by the default check, use the interactive installer instead. For any GPT require `Backup GPT cleared and verified: yes` as well as the exact raw image digest on readback.

Do not interrupt. On failure or lost output, keep SD inserted and power on; establish the write state before any retry or reboot. After `READBACK VERIFIED`, run `poweroff`, wait for shutdown, disconnect power and remove SD. Cold-boot eMMC alone. Repeat the login, password and media checks; both paths should now start with `/media/mmcblk0p1/`.

## 4. Configure the medium you intend to keep

RC2 includes the tools in the offline repository, **not** in the initial installation. On the board:

```sh
apk --no-network add rockpi4-tools
rockpi-info
rockpi-config
```

For optional audio support, run `apk --no-network add rockpi4b-plus-ucm alsa-utils`. Installing packages does not partition storage or save your session.

- **Settings:** In Alpine setup, set the overlay location on the boot medium (`setup-lbu`). Alpine local backup (LBU) saves configuration, including the requested package list, not the entire RAM filesystem.
- **Packages:** Set the package cache on the same boot partition (`setup-apkcache`). Keep the local repository and save any matching stable mirror URLs used for extra packages. A data mount activated later in boot is too late for package restoration.
- **Live data (optional):** Storage can format unused space as ext4 `ROCKDATA`. This writes immediately. Selecting persistent directories is a separate step. Back up existing files and review the proposed mounts before confirming. Neither action is needed just to save settings.

Exit the menu, populate the cache and review changes before saving:

```sh
apk cache download
lbu status
```

Resolve errors first. Run `lbu commit` to save the overlay. Cold-boot offline and verify your settings and `apk info -e rockpi4-tools`. If you configured persistent directories, run `rockpi-config --check` **before starting applications**. A writable directory may still be in RAM. The check also returns nonzero when no managed mounts are configured.

## Recovery and limits

- Keep a separate trusted, unmodified SD card. The supplied loader prefers SD scripts without authenticating them. Never boot with an untrusted card. To bypass an older eMMC loader, insert the recovery card while off, hold **Maskrom** while applying power and release at the first UART **TPL** banner. Recheck both media paths before inspecting eMMC.
- If mounts fail, stop writers and inspect `mount` and `df` before changing anything. Do not reformat existing data. For boot failures, restore a known-good matching boot set offline; never disable modloop verification. See [Updates and recovery](UPGRADING.md).
- The build-time clock floor is not UTC synchronization. Set time or use NTP before HTTPS. Bluetooth resets can time out and deep-sleep wake has failed. A detected controller does not prove header wiring works. See [Hardware results](HARDWARE.md) and [Overlay precautions](OVERLAYS.md).
