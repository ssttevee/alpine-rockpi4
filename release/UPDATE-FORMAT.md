# ROCK Pi 4B+ diskless update source

Use an original release image **and an independently authenticated adjacent manifest**. The manifest is not signed by this tool. A digest supplied alongside an untrusted download does not establish authenticity. Do not use live media, backups or personalized images. This is a file exporter, not a secret scanner, installer or rollback system.

## Export on the host

Requires Python 3.11+, GNU mtools (`mdir`, `mcopy`), temporary space for the raw image and largest payload file, and a destination filesystem supporting hard links. No mount, loop device, network or root access is needed.

```sh
image=/path/to/alpine-rock-pi-4b-plus-3.24.4-aarch64.img.gz
python3 -B release/export_update.py "$image" update.tar
```

The tool replaces the input suffix `.img.gz` with `.manifest.json` for lookup. Both original assembly names and versioned release names work. It checks compressed and decompressed sizes and SHA-256, the single bootable FAT32 LBA partition layout from `pack.sh`, the release marker, and the manifest's exported boot files. Both script copies must match the same digest. It rejects unexpected paths, case collisions, traversal, active overlay settings and existing output paths. The output appears only after successful export. Standard output is the **bare SHA-256 of the entire tar**. Record it separately and deliver it over a trusted channel.

## Wire format and verification

Uncompressed USTAR with relative ASCII paths, sorted directories then sorted regular files, no links, fixed ownership and timestamps, no enclosing directory. The final member `SHA256SUMS` contains one line per payload file, including hidden and zero-length files: 64 lowercase hex digits, two spaces, relative path, LF. It excludes itself. The authenticated external hash covers all metadata and the checksum list as well.

```sh
# In a private working directory containing update.tar; set trusted_sha256 independently.
set -eu
printf '%s  update.tar\n' "${trusted_sha256:?}" | busybox sha256sum -c -
mkdir source
(cd source && busybox tar -xf ../update.tar && busybox sha256sum -c SHA256SUMS)
```

Never extract before checking the external digest. Use a fresh directory, not the boot partition. The extracted tree provides the stock `setup-bootable` source: `.alpine-release`, `boot/`, `apks/` (including `.boot_repository` and the index), plus root `boot.scr` for script discovery. Keep `boot.scr` identical to `boot/rockpi4.scr` when installing; do not assume stock tooling refreshes this extra copy. `SHA256SUMS` is verification metadata, not a boot file.

The kernel build config, shipped DTBs, and commented `boot/rockpi4.txt` template are release files, not user settings. No raw sectors, `u-boot/`, bootloader APK, user overlays, saved configurations, signing directory or host files are sourced. Preserve site-specific settings separately. This format does not upgrade the installed loader or guarantee compatibility with it.

## Test

```sh
python3 -B release/test_export_update.py -v
TEST_IMAGE="$image" python3 -B release/test_export_update.py -v
```

The second run also needs BusyBox. It exports a real image, checks the archive layout and digest, extracts it with BusyBox, verifies checksum coverage, and confirms that changing `boot.scr` fails verification. Neither test writes to a device.
