# Offline refresh from `stage-kernel.sh`

`release/stage_boot.py` replaces **only the initramfs and signed modloop together** in a new raw image. It requires the same exact Alpine release, kernel binary and ROCK Pi 4B+ DTB. It is not a kernel or branch upgrade, native on-board install, boot test or rollback mechanism. Keep the original for recovery. Do not pass devices or live media.

## Trust and prerequisites

Use a trusted, quiescent raw image and a successful `stage-kernel.sh` run against **that image's boot repository** and the matching Alpine environment. Record the raw file SHA-256, exact Alpine version (including patch level), and SHA-256 of the completed set's `SHA256SUMS` in a trusted build record. Retrieve those values independently of the files being checked. For an unmodified release image, use the authenticated manifest's `image.sha256` after decompression, not `compressed.sha256`.

The four-entry checksum file does **not** identify the Alpine release, repository or signer. The operator must authenticate their association with the set; `--alpine-version` checks that supplied version against the image marker, not against metadata inside the set. The adapter relies on the producer's APK and modloop signature verification and does not rerun it. Hashing an unknown set does not make it trusted. Do not mix runs, regenerate signatures or disable verification.

Use Python 3.11+, GNU mtools (`mdir`, `mcopy`), a private Unix directory supporting hard links, and room for the raw copy, four staged files and largest FAT file. No root, mount, loop device or network is needed. The output can contain secrets.

```sh
python3 -B release/stage_boot.py original.img /path/to/set refreshed.img \
  --source-sha256 "${trusted_raw_sha256:?}" \
  --sums-sha256 "${trusted_sums_sha256:?}" \
  --alpine-version "${trusted_alpine_version:?}"
```

The adapter snapshots and verifies the source, checksum list and all four listed files. It accepts only the producer's fixed order and literal names. Extra staged files (including configs, System.map and other DTBs) are not authenticated or copied. The kernel and board DTB must already match byte for byte. Source layout, path and repository checks follow `apply_update.py`; unsupported layouts, unsafe names, recovery directories and unexpected managed files fail closed.

Before linking a new mode-0600 file at the requested path, it compares the full FAT directory inventory and file hashes, raw loader prefix, FAT boot sector, total length and trailing data. Scripts, config, overlays, APK repository, cache, saved state and all other files must be unchanged. FAT allocation, timestamps and unused partition space are not byte-preservation guarantees. Existing outputs are never replaced. Standard output is the new raw SHA-256.

Run `python3 -B release/test_stage_boot.py -v` with mtools including `mformat`, `mmd` and `mdel`. Tests use temporary regular files, a real FAT filesystem and synthetic payloads; they do not test signature generation or bootability.
