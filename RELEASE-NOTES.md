# ROCK Pi 4B+ · 0.1.0-rc.1 (proposed)

**Unpublished.** The revision 6 image tested on microSD used Alpine 3.25.1 with Linux `7.3.10-0-rockpi4`. The point-release resolver now selects `7.3.9-0-rockpi4` instead. The following command builds the same firmware profile, not the tested binary. See [release prerequisites and security considerations](RELEASE.md):

```sh
./build-release.sh --with-tools --revision 6 3.25.1
```

`--with-tools` adds `rockpi4-tools` 0.5.0-r2 and `rockpi4b-plus-ucm` to the offline repository, not the running system. Install the CLI and menu with `apk --no-network add rockpi4-tools`. [Configuration snapshots, package caching and live ext4 storage](PROVISIONING.md) are separate choices. Installing the tools does not enable header overlays, partition storage, save settings or start services.

The build does not authorize publication or distribution. Review [firmware terms, notices and corresponding sources](RELEASE.md#distribution) before sharing artifacts.

## Supervised eMMC installation

Boot a pristine, read-only microSD. Verify an external backup and recovery path, the independently trusted **raw `.img` SHA-256** and the target's full eMMC CID. Start with `rockpi-config storage install check "$SHA"`. A write replaces the first 1 GiB, including the loader and partition table. It is not an upgrade or secure erase.

Both destructive permissions are **off by default**. The r2 installer refuses additional partitions unless you review every partition on an eligible paired GPT and authorize `--erase-existing` with the reviewed layout digest. Clearing the final 33 sectors requires separate `--clear-backup-gpt` approval. Neither `--yes` nor backup confirmation grants either permission. Require verified readback, then power off and remove SD before testing eMMC alone.

## What was tested

[Revision 6](HARDWARE.md#rc1-revision-6-default-distribution-microsd) booted via the existing eMMC loader. The onboard Wi-Fi firmware loaded and the AP6212 configuration matched after the additional exclusions. Offline packages, installer preflight, graphics, video and silent audio checks passed. Wi-Fi association and standalone eMMC boot were not tested on this image.

[Revision 5](HARDWARE.md#rc1-revision-5-distribution-microsd) booted from microSD through the existing eMMC loader. The signed modloop, offline APK installation, installer preflight, GPU, video decoders and silent audio checks passed. H.264 and HEVC each rendered 960 1080p frames offscreen at 24.98 fps. This was not HDMI video playback. The revision 4 eMMC installation was preserved. Revision 5 has not been installed or booted on eMMC alone.

[Revision 4](HARDWARE.md#rc1-revision-4-offline-installation-and-standalone-emmc) used its bundled r2 installer to replace a single-partition revision 3 installation. The full eMMC image matched the trusted digest after cold boot without SD. The signed index, modloop, firmware aliases and offline tools installation passed. Factory GPT replacement was tested separately with the signed r2 installer loaded in RAM on revision 3, not by overwriting a second factory board with revision 4.

After configuring LBU and the APK cache on eMMC with the bundled CLI, a second cold boot without SD or Ethernet restored all 43 installed package versions and the saved fstab. No second partition was needed.

## Known limitations

- The [default profile](RELEASE.md#distribution) omits eleven legacy device firmware files and twelve Wi-Fi configuration files for other boards or chip variants. It retains the drivers and ROCK Pi 4B+ AP6212 configuration. Use `--full-firmware` only for a local build that needs the omitted files.
- Bluetooth reset previously timed out after idle. Pairing and reconnect are not qualified. Wi-Fi throughput varied between tests.
- Avoid unattended deep suspend: RTC wake failed on an earlier kernel. A successful suspend-to-idle test on revision 2 does not establish deep resume.
- No PCIe endpoint was present. NVMe, SuperSpeed throughput, electrical header signalling and MIPI devices remain unqualified.
