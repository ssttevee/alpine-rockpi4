# ROCK Pi 4B+ · 0.1.0-rc.1 (proposed)

**Unpublished. Revision 4 passed offline SD-to-eMMC installation and standalone boot.** The proposed aarch64 image runs diskless Alpine 3.25.1 with the 7.3.10-r0 board kernel. Use the [release build prerequisites](RELEASE.md) and select revision 4 explicitly:

```sh
./build-release.sh --with-tools --revision 4
```

`--with-tools` adds `rockpi4-tools` 0.5.0-r2 and `rockpi4b-plus-ucm` to the offline repository, not the running system. Install the CLI and menu with `apk --no-network add rockpi4-tools`. [Configuration snapshots, package caching and live ext4 storage](PROVISIONING.md) are separate choices. Installing the tools does not enable header overlays, partition storage, save settings or start services.

The build does not authorize publication or distribution. Review [firmware terms, notices and corresponding sources](RELEASE.md#distribution) before sharing artifacts.

## Supervised eMMC installation

Boot a pristine, read-only microSD. Verify an external backup and recovery path, the independently trusted **raw `.img` SHA-256** and the target's full eMMC CID. Start with `rockpi-config storage install check "$SHA"`. A write replaces the first 1 GiB, including the loader and partition table. It is not an upgrade or secure erase.

Both destructive permissions are **off by default**. The r2 installer refuses additional partitions unless you review every partition on an eligible paired GPT and authorize `--erase-existing` with the reviewed layout digest. Clearing the final 33 sectors requires separate `--clear-backup-gpt` approval. Neither `--yes` nor backup confirmation grants either permission. Require verified readback, then power off and remove SD before testing eMMC alone.

## What was tested

[Revision 4](HARDWARE.md#rc1-revision-4-offline-installation-and-standalone-emmc) used its bundled r2 installer to replace a single-partition revision 3 installation. The full eMMC image matched the trusted digest after cold boot without SD. The signed index, modloop, firmware aliases and offline tools installation passed. Factory GPT replacement was tested separately with the signed r2 installer loaded in RAM on revision 3, not by overwriting a second factory board with revision 4.

After configuring LBU and the APK cache on eMMC with the bundled CLI, a second cold boot without SD or Ethernet restored all 43 installed package versions and the saved fstab. No second partition was needed.

On an earlier 7.3.10 SD upgrade, Wi-Fi and Bluetooth were enumerated only, and PCIe enumeration was missing. Earlier throughput and suspend results do not qualify this candidate.
