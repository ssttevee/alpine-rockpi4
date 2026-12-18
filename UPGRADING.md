# Updating diskless ROCK Pi 4B+ media

## Choose the operation

- **Applications and configuration:** use Alpine's [diskless procedure](https://wiki.alpinelinux.org/wiki/Diskless_Mode). `apk upgrade` updates the running RAM system. It does not replace the kernel on FAT.
- **Kernel or board image:** build a matching [release](RELEASE.md) and export its [boot files](release/UPDATE-FORMAT.md). Do not point `setup-bootable` at a compressed raw image. The exporter makes no changes to a card.
- **Bootloader:** a separate installation decision. A file update does not replace the raw loader or change which loader the ROM runs.

The tests so far cover Alpine 3.24.4 on microSD, with a 6.18.68 → 7.3.9 kernel-track change. They do **not** establish an Alpine branch upgrade, general rollback safety, or a safe live eMMC upgrade.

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

### Why `setup-bootable -u` alone is insufficient

Alpine's [removable media procedure](https://wiki.alpinelinux.org/wiki/Upgrading_Alpine) is the starting point, not a complete safe updater here. In `alpine-conf` 3.22.0-r0:

- `-u` replaces `boot/`, `apks/` and `.alpine-release`. It does not refresh root `boot.scr`. `-k` is for Syslinux, not custom overlays. An identical release marker can be rejected even when the kernel changes. `-f` does not verify compatibility.
- It deletes `.old` and `.new` before checking the release marker. It can exit successfully after a copy error. Never use those directories or the exit code as your rollback plan.
- With the running modloop mounted, the old backing file can remain open after deletion and prevent a read-only remount. This happened on the test board. Avoid replacing a mounted modloop; use rescue media. Do not load the new module tree under the old kernel.
- Independently compare every installed file against the verified bundle and explicitly account for any preserved customizations. Refresh root `boot.scr` from the verified `boot/rockpi4.scr` via a temporary file and compare them. Verify the original loader, cache and apkovl are unchanged. Sync and verify read-only mount state before power removal.

If anything fails, stop. Do not rerun the upgrade blindly. Restore the complete matched backup from separate recovery media, then confirm the selected repository, loop backing file, kernel and settings on a cold boot. The safest alternative is testing the new image on another card while keeping the old one intact.
