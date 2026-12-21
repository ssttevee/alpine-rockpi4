# Updating diskless ROCK Pi 4B+ media

## Choose the operation

- **Applications and configuration:** use Alpine's [diskless procedure](https://wiki.alpinelinux.org/wiki/Diskless_Mode). `apk upgrade` updates the running RAM system. It does not replace the kernel on FAT.
- **Kernel or board image:** build a matching [release](RELEASE.md) and export its [boot files](release/UPDATE-FORMAT.md). Do not point `setup-bootable` at a compressed raw image. The exporter makes no changes to a card.
- **Bootloader:** a separate installation decision. A file update does not replace the raw loader or change which loader the ROM runs.

The same-version helper below was tested on Alpine 3.24.4 image files. It intentionally rejects cross-release updates. The separate physical microSD test used `setup-bootable -u` for a 6.18.68 → 7.3.9 kernel-track change.

### Branch migration test: 3.24.4 → 3.25.1

A separate, supervised offline migration on one board retained the existing 7.3.9 board kernel (matching 3.25's signed `linux-lts` version and revision), loader and partition layout. The test replaced the release files, migrated the saved v3.24 mirror to v3.25, replaced the disposable image signing keys, and rebuilt the cache against the target branch. The saved world was `alpine-base`, `openssl`, and `tree`. All 29 packages resolved offline before the card was written.

Two offline cold boots, one after `lbu commit`, verified Alpine 3.25.1 userspace, `tree`, the saved configuration marker, SD-only repository and modloop selection, the modloop signature, all eight manifest file hashes and `swclock` alone. An intervening online `apk update` and upgrade simulation succeeded. This was not a live `apk upgrade` across branches. Do not bypass the same-version check or assume arbitrary overlays, pinned packages, third-party repositories or live eMMC upgrades are covered.

Rollback was tested by restoring the original 3.24.4 FAT partition from a verified full-card backup while powered off. The next offline cold boot restored the original LBU archive hash, v3.24 repository, `tree` package and saved setting. The signed modloop verified. Both releases ran `7.3.9-0-rockpi4`, so `uname -r` alone could not establish rollback. This tests backup restoration, not a package downgrade.

Restoring the saved 3.25.1 partition completed the round trip. The board cold-booted offline with the post-commit LBU hash, all eight release hashes, verified modloop, v3.25 repository and cached `tree` package intact. The 3.24.4 rollback boot had added `cache/installed`; compare changed files before overwriting a card rather than assuming its raw hash stays constant across boots.

### Review APK trust after an image change

The boot overlay may contain public keys in `etc/apk/keys`. Alpine restores the overlay, then copies the initramfs keys into the running system. It does not remove older keys with different names. An LBU commit can therefore retain a previous image signer alongside the current one. A locally built image can change signing keys even without a kernel version change.

Compare the names and SHA-256 digests of the live keys with the keys in independently verified old and new initramfs archives. Inspect the saved overlay separately. The board APK input keys in the release manifest are **not** an inventory of image signers. Check which keys are needed for the boot index, cached packages, other repositories and recovery media. Keep the original backup and a bootable recovery path before retiring any key. Never delete keys by filename pattern or assume an absent key in a new image is obsolete. Removing a key from the live directory alone does not revoke a key embedded in the current initramfs.

## Standalone kernel staging (experimental)

On a 2 GiB ROCK Pi 4B+ running Alpine 3.25.1 from eMMC, an unprivileged account ran the staging helper with the original signed 7.3.9 board APKs, a local signed index, Alpine repositories and separate ext4 scratch on partition 2. Both CPU clusters were temporarily limited to 816 MHz after a previous run reached the 75 °C bench cutoff during compression. GNU cpio 2.15 was required. The new signed modloop and initramfs passed verification; after remounting scratch read-only, all four staged hashes matched, the kernel, config and DTB matched the installed files, and the entire boot FAT hash was unchanged. This demonstrates native regeneration from APKs, not kernel compilation, activation, rollback or a version upgrade.

`stage-kernel.sh` runs Alpine's unmodified `update-kernel` **with an explicit new destination**. It never installs the result. This is for rebuilding the kernel files of an existing trusted boot repository on the same Alpine branch, not changing branches or updating U-Boot. Prefer the release builder for complete media.

Use a disposable Alpine builder matching the target branch, not your running board. Enable that branch's `main` and `community` repositories and install the builder dependencies:

```sh
apk add alpine-conf alpine-keys mkinitfs squashfs-tools kmod dtc abuild openssl 'cpio>=2.15' zstd coreutils fakeroot
/usr/bin/cpio --version
```

Expect GNU cpio (`cpio-2.15-r0` in Alpine 3.25 aarch64 `community`). Keep the quotes: a bare `cpio` dependency can select `libarchive-tools-bincpio` while `/usr/bin/cpio` still runs BusyBox. Neither supports the required `--no-absolute-filenames`. Staging checks `/usr/bin/cpio` before building and uses that same path for extraction. If the provider conflicts, start with a clean builder; do not drop the safety flag.

Use an unprivileged account, a private disk-backed Unix scratch directory with 8 GiB free, and a new output directory on the same filesystem. Do not put scratch on FAT or in the board's RAM. A sizing test reached 4.37 GiB before accounting for user data.

The builder's `/etc/apk/keys` must contain the independently authenticated public key for the **existing boot APK index**. Use a clean container because `-K` carries the host trust set into the initramfs. Supply a separate trusted local board repository containing a signed `aarch64/APKINDEX.tar.gz`, `linux-rockpi4` and `rockpi4b-plus-firmware`, and a directory of their trusted public keys including the index signer. A directory of loose APKs is not a repository. No public board repository is assumed.

Check actual package retrieval, not just `apk add --simulate`. When the signed index records `A:noarch`, apk-tools 3 fetches the firmware from `noarch/` alongside `aarch64/`. Either supply that path or create the index with `apk index --rewrite-arch aarch64` before signing it if all files are stored under `aarch64/`. Do not modify a signed index in place.

```sh
TMPDIR=/work/scratch sh ./stage-kernel.sh /media-copy/apks /repo/v3.25/board /repo/keys /work/new
(cd /work/new && sha256sum -c SHA256SUMS)
```

The helper regenerates initramfs configuration from this checkout, uses a disposable local modloop key, stages the DTB under `boot/dtbs-rockpi4/` and applies the audio adjustment. It checks early files, signatures, release and firmware inventory. A new signing key does not authenticate a release to another user. The four-file checksum list is a local check, not a complete release manifest. Discard partial output on failure. Do not copy this tree over live media; it lacks boot scripts, the package repository and recovery state. Never disable modloop verification to make a mismatched set boot.

## Regular updates

Verify UTC first (`date -u`), especially without a battery. The build timestamp is only a lower bound. Synchronize the clock before using HTTPS; do not disable TLS checks. Confirm `/etc/apk/repositories` has the selected local boot repository and the intended stable Alpine mirror, not edge. Confirm `/etc/lbu/lbu.conf` and `readlink /etc/apk/cache` refer to your persistence medium. A fresh installation needs LBU and an APK cache configured first; see [Alpine local backup](https://wiki.alpinelinux.org/wiki/Alpine_local_backup).

```sh
lbu status
lbu commit
apk update
apk upgrade --simulate
# Review removals and configuration changes before continuing.
apk upgrade
apk cache download
lbu status
lbu commit
sync
```

Reboot without network access and check an updated package, a saved setting, `rc-status -a`, and `/etc/apk/repositories`. A successful online install alone does not prove persistence. On the test board, `tree` upgraded from 2.2.1-r0 to 2.3.2-r0 and survived a cold start and the later kernel change.

## Kernel and media changes

Bare `update-kernel` could not resolve `linux-rockpi4` from the stock repositories. It also does not reproduce this project's initramfs, signature, firmware, staged device tree and boot-script layout by default. Do not substitute Alpine's generic kernel or disable verification. The 2 GiB board is not a suitable RAM-only kernel assembly host.

1. Start from an independently trusted, unmodified release and matching manifest. On the build host, run `python3 -B release/export_update.py IMAGE.img.gz update.tar`. Record the printed digest through a separate trusted channel. This local bundle contains firmware; do not redistribute it.
2. Prefer a spare card or an **offline**, independently booted rescue system. Save a verified, restorable copy of the complete previous medium elsewhere, including hidden files, raw loader, cache, overlay and any custom files. Protect backups as secrets. Confirm the intended device by type, capacity, identity and mount; never infer it from a generic device number.
3. Follow [bundle verification](release/UPDATE-FORMAT.md#wire-format-and-verification) on independent storage. Verify the new kernel, initramfs, signed modloop, matching APK index and both scripts as one set. Do not copy the old package index over the new one. Review old image trust keys in the saved overlay; do not remove keys needed by the new image or cache.
4. Compare `boot/rockpi4.txt` and `boot/overlays/` with the source. Preserve local changes separately and validate them against the new DTB before reapplying. Verify space for both versions plus FAT allocation overhead. Stop if `.old` or `.new` exists. Those directories may contain the only remaining recovery copy.

### Stage an offline copy (same Alpine version only)

Both offline helpers accept the original single-partition MBR or a full backup with a second, nonbootable Linux partition (type `0x83`) immediately after FAT and extending to the end of the image. They reject GPT headers and check the second partition for the ext-family superblock magic. This is a layout check, not proof of ext4 integrity. Neither helper mounts or resizes that filesystem. They verify all bytes outside FAT, including any data partition. A full backup must be stored independently, not inside the filesystem being backed up.

After rebooting, compare the installed package inventory with the intended world and dependency set. A successful exit alone is insufficient: in an offline x86_64 rehearsal with a missing cached package, APK returned success after restoring only 22 of 24 packages.

On a Linux host with Python 3.11+, GNU mtools and private scratch space,
use an **unmounted raw backup file**, not a device or the compressed release.
Keep the original backup and its separately recorded digest on independent
storage. Allow room for another raw image and twice the bundle size.

```sh
python3 -B release/apply_update.py old.img update.tar new.img \
  --source-sha256 "$TRUSTED_SOURCE_SHA256" \
  --bundle-sha256 "$TRUSTED_BUNDLE_SHA256"
```

The output must not exist. The helper verifies both input hashes, checks the
bundle's member list and checksums, replaces the managed boot and package
files in a private copy, and checks the resulting FAT contents and regions
outside FAT before exposing `new.img`. It prints the new raw SHA-256. Treat
both images as private: they may contain credentials and deleted data.

It preserves `boot/rockpi4.txt`, `boot/overlays/`, the loader, cache, LBU
archives and unrelated root files. It **replaces** the managed DTBs and APKs,
so do not keep customizations at stock paths. Unknown retired DTBs are
rejected. The helper does not authenticate signatures, check electrical
compatibility of overlays, write devices, or test bootability. Use a separate
card for acceptance. Roll back by using the original card or restoring the
original backup, not by assuming a reverse kernel migration is supported.

### Why `setup-bootable -u` alone is insufficient

Alpine's [removable media procedure](https://wiki.alpinelinux.org/wiki/Upgrading_Alpine) is the starting point, not a complete safe updater here. In `alpine-conf` 3.22.0-r0:

- `-u` replaces `boot/`, `apks/` and `.alpine-release`. It does not refresh root `boot.scr`. `-k` is for Syslinux, not custom overlays. An identical release marker can be rejected even when the kernel changes. `-f` does not verify compatibility.
- It deletes `.old` and `.new` before checking the release marker. It can exit successfully after a copy error. Never use those directories or the exit code as your rollback plan.
- With the running modloop mounted, the old backing file can remain open after deletion and prevent a read-only remount. This happened on the test board. Avoid replacing a mounted modloop; use rescue media. Do not load the new module tree under the old kernel.
- Independently compare every installed file against the verified bundle and explicitly account for any preserved customizations. Refresh root `boot.scr` from the verified `boot/rockpi4.scr` via a temporary file and compare them. Verify the original loader, cache and apkovl are unchanged. Sync and verify read-only mount state before power removal.

If anything fails, stop. Do not rerun the upgrade blindly. Restore the complete matched backup from separate recovery media, then confirm the selected repository, loop backing file, kernel and settings on a cold boot. The safest alternative is testing the new image on another card while keeping the old one intact.
