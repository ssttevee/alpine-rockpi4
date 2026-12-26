# ROCK Pi 4B+ · 0.1.0-rc.2

[Download the prerelease](https://github.com/ssttevee/alpine-rockpi4/releases/tag/0.1.0-rc.2) · [Verify and boot](QUICKSTART.md) · [Hardware results](HARDWARE.md#rc2-revision-7)

Revision 7 ships diskless Alpine 3.25.1 aarch64, Linux 7.3.9 and U-Boot 2026.07. Download the `.img.gz` and both `.sha256` files, not GitHub's source archives. The **raw 1 GiB installer SHA-256** is `e07f96bfe6008c85e6bbb25225ef0d3090b824e6f51b1533211af00f8055d41b`.

RC2 removes the project's firmware exclusions. The image retains all 2,130 regular files from Alpine Standard 3.25.1 aarch64's modloop at matching paths and hashes, its seven symlinks and seven extra files for board support and link targets. This restores coverage for drivers that the module scan can miss when built into the kernel. It does not establish that every peripheral works.

The published manifest identifies builder `354b9b5`. The tag points to merge `88b67d3` with the same source tree. The build reused five signed board packages from `42bc7e3`. To build with the same options, see [release prerequisites](RELEASE.md). Keys, timestamps and rolling package repositories can change the resulting bytes.

```sh
./build-release.sh --with-tools --revision 7 3.25.1
```

`--with-tools` adds `rockpi4-tools` 0.5.0-r2 and `rockpi4b-plus-ucm` to the offline repository, not the running system. Install the CLI and menu with `apk --no-network add rockpi4-tools`. [Configuration snapshots, package caching and live ext4 storage](PROVISIONING.md) are separate choices. Installing the tools does not enable header overlays, partition storage, save settings or start services.

The release includes `SHA256SUMS`, `pairing.json`, the manifest, notices and matching source archives. Review [firmware terms, notices and corresponding sources](RELEASE.md#distribution) before redistribution.

## Supervised eMMC installation

Boot a pristine, read-only microSD. Verify an external backup and recovery path, the independently trusted **raw `.img` SHA-256** and the target's full eMMC CID. Follow the [read-only check and installation steps](QUICKSTART.md#3-optional-install-to-onboard-emmc). A write replaces the first 1 GiB, including the loader and partition table. It is not an upgrade or secure erase.

Both destructive permissions are **off by default**. The r2 installer refuses additional partitions unless you review every partition on an eligible paired GPT and authorize `--erase-existing` with the reviewed layout digest. Clearing the final 33 sectors requires separate `--clear-backup-gpt` approval. Neither `--yes` nor backup confirmation grants either permission. Require verified readback, then power off and remove SD before testing eMMC alone.

## RC2 qualification

The initial microSD test used the existing eMMC loader. **After publication**, the same binary booted via the SD loader and installed offline to an unpartitioned eMMC using the bundled tools. The board cold-booted without SD. Readback of the first GiB matched before and after workloads. This was not a repeat of the earlier factory GPT replacement.

On configured eMMC, offline boots restored the saved settings and tools. Files in `/home`, `/root`, `/srv` and `/data` persisted on ext4 without another LBU commit. [Endurance tests](HARDWARE.md#rc2-persistence-and-endurance) verified 20 warm restarts, 20 cold boots, an hour of 512 MiB memory checks and 45,120 offscreen H.264/HEVC frames. The video runs alternated clips, not continuous HDMI playback.

## Known limitations

- The point-release kernel pin does not pick up later stable security fixes. Check advisories before deploying.
- With a thermal pad only (no heatsink or fan), the six-core test stopped at the 80 °C safety limit. **Sustained six-core operation remains unqualified.**
- Ethernet sustained 931 Mbit/s outbound and 873 Mbit/s inbound over 900 s each, but the peer reported 108,660 retransmissions sending to the board. This was not a clean loss test.
- Wi-Fi and Bluetooth firmware initialized on RC2. Association and pairing were not tested. Bluetooth reset previously timed out after idle. Reconnect remains unqualified; earlier Wi-Fi throughput varied.
- Avoid unattended deep suspend: RTC wake failed on an earlier kernel. A successful suspend-to-idle test on revision 2 does not establish deep resume.
- No PCIe endpoint was present. NVMe, SuperSpeed throughput, electrical header signalling and MIPI devices remain unqualified. Silent audio checks do not establish audible output.

## Earlier RC1 tests

[Revision 6](HARDWARE.md#rc1-revision-6-default-distribution-microsd) booted via the existing eMMC loader. The onboard Wi-Fi firmware loaded and the AP6212 configuration matched after the additional exclusions. Offline packages, installer preflight, graphics, video and silent audio checks passed. Wi-Fi association and standalone eMMC boot were not tested on this image.

[Revision 5](HARDWARE.md#rc1-revision-5-distribution-microsd) booted from microSD through the existing eMMC loader. The signed modloop, offline APK installation, installer preflight, GPU, video decoders and silent audio checks passed. H.264 and HEVC each rendered 960 1080p frames offscreen at 24.98 fps. This was not HDMI video playback. The revision 4 eMMC installation was preserved. Revision 5 has not been installed or booted on eMMC alone.

[Revision 4](HARDWARE.md#rc1-revision-4-offline-installation-and-standalone-emmc) used its bundled r2 installer to replace a single-partition revision 3 installation. The full eMMC image matched the trusted digest after cold boot without SD. The signed index, modloop, firmware aliases and offline tools installation passed. Factory GPT replacement was tested separately with the signed r2 installer loaded in RAM on revision 3, not by overwriting a second factory board with revision 4.

After configuring LBU and the APK cache on eMMC with the bundled CLI, a second cold boot without SD or Ethernet restored all 43 installed package versions and the saved fstab. No second partition was needed.
