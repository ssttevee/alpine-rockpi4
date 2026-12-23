# ROCK Pi 4B+ quick start: diskless Alpine with optional tools

Start with microSD. **If you want to install to eMMC, do that before saving anything to the card.** Even changing the partition table or adding a file to the boot volume invalidates the installer checksum. For a permanent SD system, skip the eMMC section.

## 1. Build and verify on the host

Use x86-64 Linux with Git, Bash, Python 3.9+, GNU tar, Docker, network access and room to compile Linux. Follow [Release builds](RELEASE.md) to set `BOARD_REPO` to a clean local checkout at the required package commit. The assembler uses this image repository's committed HEAD. From its root:

```sh
./build-release.sh --with-tools --revision 6 3.25.1
```

The proposed revision 6 image uses Alpine 3.25.1 with the 7.3.10 board kernel. The [distribution profile](RELEASE.md#distribution) omits some legacy firmware and Wi-Fi configuration files for other hardware. The wrapper prints a new directory under `output/releases/`. Enter that directory and run:

```sh
stem=alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.10-r0-img6-tools
sha256sum -c "$stem.img.gz.sha256" &&
  gzip -dk "$stem.img.gz" &&
  sha256sum -c "$stem.img.sha256"
```

Require **both** checks to say `OK`. Keep the manifest and sidecars from this trusted build. They detect changes, not who made the image. If the files crossed a trust boundary, compare against hashes retained independently. For eMMC, record the first field of **`.img.sha256`** (raw 1 GiB image), not `.img.gz.sha256` or a hash taken from the card.

## 2. Boot from microSD

1. Back up the card. Use an image writer to write the verified `.img` to the **whole microSD device**, not a partition. This destroys the old layout. Eject it without editing or resizing it.
2. With power off, insert the card. Connect HDMI and a keyboard or a compatible UART2 adapter (1500000 baud, 8N1, no flow control). Apply USB-C power. If an existing eMMC loader ignores SD, see recovery below.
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

`--with-tools` adds packages to the offline repository, **not** to the initial installation. On the board:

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
