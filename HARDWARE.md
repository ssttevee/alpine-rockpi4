# ROCK Pi 4B+ hardware and boot notes

Initial tests used two RK3399/OP1 boards with 2 GiB RAM, 32 GB soldered eMMC and AP6212 wireless. Most later tests used just one board. Results apply to the builds and boot paths below, not every image made with the same kernel. The [release default](RELEASE.md) now uses Alpine v3.25.1’s 7.3.9 kernel recipe. Earlier 7.3.9 and 7.3.10 results do not qualify a new build. The `default` and `current` labels in the boot evidence table refer to the historical Alpine 3.24.4 tests, not the new default. None of these builds requires board-specific Linux source changes.

## Boot evidence

### RC2 revision 7

The [published 0.1.0-rc.2 image](https://github.com/ssttevee/alpine-rockpi4/releases/tag/0.1.0-rc.2) came from `354b9b5` (raw SHA-256 `e07f96bfe6008c85e6bbb25225ef0d3090b824e6f51b1533211af00f8055d41b`). Tests used a 2 GiB ROCK Pi 4B+. These are separate stages on the same image, not results inferred from earlier builds.

| Boot path | What was verified |
| --- | --- |
| Existing eMMC loader → read-only microSD | Cold boot, signed modloop and APK index, 13 file checks and a read-only installer check. The SD image and first GiB of eMMC remained unchanged. This did not test the SD loader. |
| microSD loader (SPL MMC2) → eMMC installation | After backup, only the first 16 MiB of the previous installation had been cleared to present an unpartitioned target. The bundled `rockpi4-tools` 0.5.0-r2 installed offline and passed check, write and readback. No backup GPT clearance. This was not a [factory GPT test](#factory-gpt-replacement-and-standalone-emmc-boot) or a required preparation step. |
| eMMC alone (SPL MMC1) | After shutdown and card removal, power-on reached U-Boot 2026.07, Alpine 3.25.1 and Linux `7.3.9-0-rockpi4`. No SD detected. HS400 Enhanced Strobe, six cores, tmpfs root, repository and verified modloop on read-only eMMC FAT. The signed index and 13 file checks passed. The first GiB matched the published raw digest before and after workloads, **before** persistence was configured. |

On both the SD and standalone eMMC systems, the mounted firmware inventory matched all 2,130 Alpine Standard 3.25.1 aarch64 regular files by path and SHA-256. The SD inventory contained 2,137 regular files including the extras, and six repaired aliases resolved. Offline installation brought each system to 52 packages. Ethernet negotiated 1 Gbit/s. Wi-Fi and Bluetooth firmware initialized; association and pairing were not tested.

Both systems passed Panfrost, RGA, Hantro JPEG, five reference decoder tests and silent stereo PCM on both cards. Only the missing PCIe endpoint made the suite partial (77). H.264 and HEVC rendered 960 offscreen 1080p DMA-BUF frames each at 24.98 and 24.99 fps respectively, with 8,640 RGB samples checked per codec. Peak sampled video temperatures were 58.3 °C on SD and 57.8 °C on eMMC. These tests did not exercise HDMI presentation.

### RC2 Ethernet follow-up

Six additional 30-second TCP receive tests reproduced retransmissions both uncapped and with sender pacing at 700, 850 and 900 Mbit/s. Board interface error and drop counters did not rise during those tests. Only CPU0 showed increased processing in `/proc/net/softnet_stat`; its receive budget exhaustion counter rose by 5,574, with no increase in softnet drops. This suggests a direction for investigation, not proof that the board caused the retransmissions. No interrupt, network or thermal settings were tuned.

### RC2 persistence and endurance

On configured standalone eMMC, two offline boots showed the same package inventory, `rockpi4-tools` 0.5.0-r2, LBU archive and fstab hashes. The APK cache was configured on partition 1. `/home`, `/root`, `/srv` and `/data` all verified as writable ext4 mounts on partition 2. Marker files written on the first boot survived the next with the same inodes and no change to the LBU archive. The boot files, notices and optional APKs still matched. This does not test a cache-only package or adoption after reinstall.

The endurance runs used that configured eMMC system without SD, with a **thermal pad only, no heatsink or fan**.

| Test | Result and limits |
| --- | --- |
| Reboots | 20/20 warm and 20/20 cold, excluding pilots. Each had a distinct boot ID, verified modloop, mounts, configuration and package inventory. Mean time to login: 29.99 s from the restart command, 27.39 s from power-on. These have different starting points. |
| Six-core CPU load | **Incomplete.** Six workers stopped at the 80 °C test limit. No retry or thermal policy change. |
| Memory | 4,447 verification sweeps of 512 MiB in one hour. Peak sampled CPU/GPU temperatures 74.4/67.2 °C. Not a full RAM test. |
| Ethernet | One TCP stream for 900 s each way: board TX 931 Mbit/s, RX 873 Mbit/s. No sender retransmissions on TX. On RX the peer reported 108,660 retransmissions across all 15 one-minute intervals. Board RX drops rose from 0 to 16 without CRC or interface error increases. Not a loss-free result; retransmissions do not locate or count lost packets. |
| Offscreen 1080p | 23 H.264 and 24 HEVC clips alternated for 1,804.03 s of cumulative verified rendering at 24.98–24.99 fps per clip. All 45,120 frames used DMA-BUF; 406,080 RGB samples checked, zero bad frames. Peak CPU/GPU readings 56.1/53.9 °C. Not uninterrupted playback or HDMI output. |

After the workloads, the board remained powered on and idle for 24 hours with Ethernet down and no microSD. The serial monitor received no unexpected bytes. The same boot ID, all 52 package versions, LBU archive and fstab hashes, and four writable ext4 mounts were verified at both ends. This tests awake idle, not suspend or network services.

## Historical boot evidence

### RC1 revision 6: public main rebuild

The fresh `438a8ff` build (raw SHA-256 `eb3c7a72b68e23be50b2b6c98e2ba998ae385023d1b2303aba91445173e94766`) cold-booted through the installed eMMC loader with repository and signed modloop on the read-only microSD. All 13 file checks passed. Offline installation reached 52 packages with apk-tools and libapk 3.0.15-r0. Installer preflight verified the raw image without writing. All 23 exclusions and six repaired aliases checked out. Wi-Fi firmware 7.45.98.118 and Bluetooth build 1049 loaded; association and pairing were not tested.

Panfrost, RGA, Hantro JPEG, five reference decoder workloads and silent stereo PCM on both cards passed. The probe suite returned 77 solely for a missing PCIe endpoint. Offscreen 1080p H.264 and HEVC each rendered 960 DMA-BUF frames at 24.99 fps with 8,640 RGB samples checked per codec. Peak sampled video temperature was 58.3 °C. After testing, the SD image matched its raw hash and the first GiB of unmounted eMMC retained its previous digest. No standalone revision 6 eMMC boot or HDMI playback claim.

### RC1 revision 6: default distribution microSD

The installed eMMC loader selected the read-only revision 6 microSD on cold boot (`405bc23`, raw SHA-256 `262bba9a632374d68ebf16f064393d7f3fcc1a34c65be1844047e61bb5f33df1`). The signed modloop and APK index verified. All eight boot files, three notices and two optional APKs matched. All 23 excluded paths were absent, six repaired links resolved and the legacy drivers remained. `wlan0` bound to brcmfmac with BCM43430/1 firmware 7.45.98.118. The board NVRAM matched AP6212. Bluetooth loaded build 1049. This does not prove wireless association or Bluetooth idle recovery.

Offline installation reached 52 packages. Installer preflight verified the SD digest without writing. Panfrost, RGA, Hantro JPEG, five hardware decoders and both silent stereo PCM checks passed; only the PCIe endpoint was missing. A UART SysRq HELP event interrupted login before the paced trial; the same boot was reverified. H.264 and HEVC each rendered 960 offscreen 1080p DMA-BUF frames at 24.99 and 24.98 fps respectively, checking 8,640 RGB samples each. Peak sampled video temperature was 54.4 °C. The first GiB of unmounted eMMC retained its hash and the SD image still matched after testing. This was not a standalone revision 6 eMMC boot.

### RC1 revision 5: public main rebuild

The uncached public `a1c9ea1` build (raw SHA-256 `29771d6d71a34258ba94a995c97304de199ba32897322ff5333f8b62b6fb08a2`) cold-booted from microSD through the installed eMMC loader. The signed modloop and index, eight boot hashes, three notices, two optional packages, firmware exclusions, retained drivers and repaired aliases verified. Offline installation reached 52 packages. The bundled installer verified the raw digest in check-only mode. No eMMC write was requested.

Panfrost, RGA, Hantro JPEG, all five eight-frame decoder checks and silent stereo PCM on both cards passed. PCIe was the only missing endpoint (suite exit 77). After a UART SysRq HELP event before the video trial, the same boot was verified. Offscreen 1080p HEVC and H.264 each rendered 960 DMA-BUF frames with 8,640 RGB samples checked at 24.99 and 24.98 fps respectively. Peak sampled video temperature was 53.9 °C. The SD image still matched its raw digest, and the first GiB of the unmounted eMMC matched before and after the video trial. This does not qualify standalone eMMC boot or HDMI video presentation for this artifact.

### RC1 revision 5: distribution microSD

The installed eMMC loader selected the revision 5 SD script on normal power-up (`f8e14d0`, raw SHA-256 `d4e0177e0fffa17ce90dbd69b99b8260c93d1463b96906b415d37d06a0793ed3`). Alpine 3.25.1 and 7.3.10 used the read-only SD repository and verified modloop. All eight boot files, three notices and two optional APKs matched. The eleven excluded firmware paths were absent, the five kernel drivers remained and six repaired aliases resolved. Offline tools, UCM and ALSA installation reached 52 packages. The bundled installer verified the raw SD image in check-only mode; eMMC was not written.

RAM probes over Gigabit Ethernet verified Panfrost (120 offscreen 1024×1024 frames), RGA copies, Hantro JPEG encoding, eight reference frames per decoder (H.264, HEVC, VP8, VP9 and MPEG-2), and silent stereo PCM on both devices. The suite returned partial (77) solely because no PCIe endpoint was detected. This is not a standalone revision 5 eMMC boot or a test of the affected legacy peripherals.

On the same revision 5 SD boot, the 25 fps 1080p HEVC and H.264 tests each rendered 960 DMA-BUF frames offscreen through Panfrost at 24.98 verified fps, with 8,640 RGB samples checked per codec. Peak reported temperature was 57.2 °C. DHCP, hostname, LBU and APK cache previews succeeded. The first GiB of eMMC matched before and after the workload; eMMC remained unmounted. The SD image still matched its raw digest and the APK index verified afterward. This does not qualify HDMI playback or sustained thermal endurance.

### RC1 revision 4: offline installation and standalone eMMC

The revision 4 tools image (`5ec0ffc`, packages `0ca3f9b`, raw SHA-256 `f8793ba2736e1d437e748ebe53db086673ec9c97fb4acccb284e21813deda015`) booted from SD via the installed revision 3 eMMC loader. With Ethernet down, Alpine installed the bundled `rockpi4-tools` 0.5.0-r2 into RAM. The CLI verified the pristine SD and replaced revision 3 on the same SLD32G eMMC. No external installer, factory override or backup GPT clearance was used. The writer and a separate direct read matched the raw digest. The final 33 sectors remained zero.

After SD removal, power-on reset and SPL MMC1 led to Alpine 3.25.1, Linux 7.3.10-0-rockpi4 and a verified modloop. The eMMC CID matched; no SD device was present. Both repository and modloop came from the read-only eMMC FAT. HS400 enhanced strobe, six CPUs, tmpfs root and zero kernel taint were observed. The full image still matched, as did all eight boot files, three licensing files and two optional APKs. All six repaired firmware aliases resolved. Offline tools installation, interface listing and LBU setup preview passed. No configuration was committed in this test.

### RC1 revision 4: offline persistence on eMMC

On the same standalone board, `rockpi-config lbu setup --yes` and `rockpi-config apk-cache setup --yes` selected eMMC partition 1. After `apk --no-network cache download`, the CLI committed the overlay. The archived fstab, APK world and repository list matched the live files. A power-off and cold start without SD or Ethernet restored the same 43 installed package versions including `rockpi4-tools-0.5.0-r2`. The overlay and fstab hashes matched, the signed modloop verified and both setup previews reported already configured. Root remained tmpfs and the eMMC FAT was mounted read-only. This changed the installed FAT, not the release artifact or partition layout. All requested packages were on the local repository; this does not prove restoration of packages available only from cache.

### Factory GPT replacement and standalone eMMC boot

A fresh ROCK Pi 4B+ with eight factory GPT partitions cold-booted revision 3 (`6ccbffc`, packages `bdba714`) from microSD with Maskrom held until TPL. The bundled 0.5.0-r1 installer refused the multi-partition target. After backing up the affected regions, the signed 0.5.0-r2 installer (`0ca3f9b`) was run from RAM with the same writer. Its layout digest matched an independent calculation over the backed-up tables and expected identities. With explicit replacement and backup GPT approval, the CLI verified the first GiB and cleared the final 33 sectors. Independent reads matched the raw image and zeroed tail.

With SD removed, a normal power-on showed SPL MMC1, verified modloop and Alpine 3.25.1 on 7.3.10-0-rockpi4. The eMMC CID matched the installation target, HS400 enhanced strobe was active, and both the read-only boot repository and modloop came from eMMC. The raw image and cleared tail still matched. All eight boot-file hashes, three firmware notices and two optional APKs passed. The signed index verified and the bundled r1 tools installed offline in RAM. This was not a boot of an image containing r2.

### Alpine 3.25.1 microSD upgrade: 7.3.9 to 7.3.10

The offline updater (`dca05c7`) applied an image built from `0f170e5` with packages `aca7803` to a full backup of a configured two-partition SD card. Only the FAT partition was written. Whole-card readback matched the staged copy, including the unchanged loader and ext4 partition. This was not an in-place `apk upgrade` or a fresh eMMC install.

On a cold start, the installed eMMC loader selected SD. Linux `7.3.10-0-rockpi4` and `rockpi4-tools-0.4.0-r0` booted offline with the original LBU and fstab hashes, all eight release boot-file hashes, signed modloop verification and working `/home`, `/data` and `/srv` ext4 binds. No overlays were enabled. The eMMC boot region retained its prior hash.

RAM probes verified Panfrost rendering, RGA, Hantro JPEG encoding, eight reference frames per hardware decoder (H.264, HEVC, VP8, VP9 and MPEG-2), and silent stereo PCM on both cards. Ethernet negotiated 1 Gbit/s and fetched the test archive. PCIe enumeration was the only missing check (suite exit 77). Wi-Fi and Bluetooth were enumerated only. The 7.3.9 throughput and suspend results do not transfer to this kernel.

### Offline microSD upgrade to rockpi4-tools 0.5.0

Revision 2 (`9162b30`, packages `0c136fb`) was applied to a backup of the configured 7.3.10 SD card. Only the FAT partition was written. Full-card readback matched the candidate; the original raw loader and ext4 data partition were preserved. On power-on, eMMC U-Boot selected SD and modloop verification passed. With Ethernet down, the installed `rockpi4-tools-0.5.0-r0` verified `/home`, `/data` and `/srv` on the SD ext4 partition. All eight boot files, three firmware notices, the tools APK and the original LBU archive matched expected digests. The fstab and first GiB of eMMC also retained their hashes.

The LBU setup preview recognized the SD boot partition. Previews for the existing persistent directories and empty overlay selection reported no changes. LBU status reported the new image signing public key alongside the previously trusted key. No LBU commit or key removal was performed. This test does not qualify fresh provisioning or the SD loader.

### CLI persistence on revision 2

In a subsequent test, `rockpi-config repositories add main --yes` and `rockpi-config lbu commit --yes` saved the Alpine 3.25 main URL. After a cold boot with Ethernet down, the live file and archived copy matched the URL. APK reported a DNS warning for the offline mirror. Removing the entry with `rockpi-config repositories remove main --yes`, committing again and cold-booting removed it from both locations. Repeating each change before saving reported no change. Both power-on captures showed successful modloop verification. The installed package inventory and fstab hashes stayed unchanged and the three ext4 binds passed verification. The new LBU archive retains both image public keys and the empty repositories.d directory; it is not a byte-for-byte rollback.

### RAM-only CLI and video checks on the upgraded SD system

On the existing 7.3.10 SD boot, the signed 0.5.0-r0 tools from the revision 2 tools image were verified and run from tmpfs, temporarily covering the installed 0.4.0 helper directory. Thirteen JSON requests passed: info, pinout, persistence status and verification, interfaces list, audio status, storage status, LBU status and previews for LBU setup, hostname, Ethernet DHCP, OpenSSH and Chrony. The original mounts were verified again after removing the temporary helpers. The LBU archive and fstab digests remained unchanged. This did not test writing settings or booting revision 2.

With 25 fps 1920×1080 inputs, the V4L2 stateless decoders delivered NV12 DMA-BUFs to Panfrost for offscreen EGL rendering. Each codec completed 960 frames with 8,640 RGB samples checked. HEVC reached 24.99 fps over 38.381 s and H.264 reached 24.98 fps over 38.389 s. Maximum reported CPU/GPU temperature was 57.222 °C. This tests paced offscreen rendering, not HDMI scanout, audio synchronization or long-term thermal behavior.

### RTC and suspend-to-idle on 7.3.10

On the upgraded revision 2 microSD system, a 12-second awake RK808 alarm incremented the RTC interrupt count from 0 to 1. After unmounting the ext4 data directories and backing mount, a second alarm woke `freeze` at the expected RTC second (+18). The kernel logged s2idle entry and exit, the interrupt count advanced to 2, the boot ID stayed unchanged and suspend statistics showed one success and no failures. All three ext4 binds verified after remount. Ethernet obtained a DHCP lease and both ping requests succeeded. The alarm was cleared and Ethernet returned to its original down state.

This does not test `mem`, which defaults to deep sleep on this build. The release kernel lacks `pm_test`. Do not assume deep resume works based on the s2idle result.

### Installer refusal on a configured card

On the modified revision 2 SD installation, `rockpi-config storage install check` with the trusted pristine image digest refused the source at the raw checksum comparison. No write was requested. The first GiB of eMMC had identical hashes before and after. This did not exercise the subsequent eMMC partition checks or a positive install. A partition creation preview also refused mounted data; adoption recognized the existing selection and made no changes.

### Physical ROCKDATA adoption with a simulated reinstall

On the revision 2 SD system, the signed 0.5.0-r1 tools from revision 3 ran in RAM. The test unmounted the real ext4 data partition, checked it with `e2fsck -fn` and removed only the managed block from RAM fstab, retaining the stock UUID-based LBU entry. Inspection refused an unexpected backup file in the partition root. With it temporarily secured inside an existing tree, the CLI identified home, srv and data. Token-confirmed adoption restored the expected RAM fstab block. After explicit mounts, all three binds verified and test files retained their contents, inodes, ownership and permissions. Temporary files were removed, the backup restored and the original fstab and overlay hashes verified. No reinstall, LBU commit or reboot of the adopted configuration was performed.

### Earlier builds

| Kernel | Boot path | What passed |
| --- | --- | --- |
| 6.18.68 (default) | Installed r1 eMMC loader → pristine [microSD build](https://github.com/ssttevee/alpine-rockpi4/commit/db6725935803b93987c54aa1e662f4d72556030f), older 6.18.44 still on eMMC | Cold boot to both consoles. Only SD mounted; SD APK repository, signed modloop and all eight boot file hashes checked. |
| 6.18.68 | r2 loader and OS on microSD, older eMMC system present (`b5561bc`) | Cold boot to HDMI and UART login, eight manifest hashes matched, modloop verified, only SD mounted. No overlays requested. |
| 7.3.9 (`current`) | EFI network boot with network-enabled initramfs and verified modloop | Combined media workloads below. A separate upgraded SD system exercised the clock fix, not a pristine release image. |
| 6.18.44 (historical baseline) | microSD and eMMC | Alpine 3.24.4 booted on both boards. Tests included cold boots from both media, SD priority, HS400 Enhanced Strobe on eMMC, six CPU cores online, two frequency policies and CPU/GPU temperature readings. |

**Standalone eMMC acceptance, Alpine 3.25.1 (7.3.9-0-rockpi4).** A fresh board initially booted the factory 4.4.154 system despite an inserted SD. Maskrom-assisted SD startup, supervised installation with validated backup GPT removal, and full 1 GiB readback succeeded. With SD removed, power-on reached UART login without intervention. SPL selected MMC1; the repository and verified modloop came from read-only eMMC in HS400 Enhanced Strobe mode. All eight manifest hashes matched. Image source `2e76797`, packages `b2dfb36`, revision 1, raw SHA-256 `35094cd301819f7cc3ce64a9d10a59d20528bf7ebe07996d207ec09e4e50c442`.

On this boot, RAM-only probes verified Panfrost rendering, RGA copies, Hantro JPEG encoding, eight reference frames each of H.264, HEVC, VP9, MPEG-2 and VP8, and silent stereo PCM on both cards. Ethernet negotiated 1 Gbit/s and transferred the verified test archive. The suite returned PARTIAL (77) solely for missing PCIe enumeration. HDMI reported connected but remote video capture timed out. Radio enumeration is not a connectivity test.

Starting an SD system through eMMC does not test the SD loader or the eMMC system. Unrelated SPI firmware may also affect startup.

In a Maskrom-assisted SD cold boot, r2 reported `Radxa ROCK Pi 4B+` in U-Boot and both SMBIOS names. Network addresses matched r1. The environment CRC and EFI persistence warnings disappeared, but EFI discovery still reported a voltage-select timeout on an unidentified controller.

### Clock recovery on 7.3.9

Without a backup battery, the RK808 kept UTC through a warm reboot but reset to 2013 after power removal. Older images could save both clock services in an `apkovl`. On the upgraded SD system, a replacement initramfs recovered that configuration, honored `hwclock` alone on a warm reboot and `swclock` alone on a cold boot, and restored HTTPS package updates despite the 2013 RTC. This tests the build-time fallback, not synchronization or battery retention. See [clock configuration](README.md#system-time-and-the-optional-rtc-battery).

## Graphics, video and audio

The 6.18.68 runs used temporary tools in RAM; extended tests used a network-enabled initramfs. On **one 7.3.9 network boot**, all five hardware decoders, Panfrost, RGA, Hantro JPEG and silent stereo playback on both audio cards passed together. The kernel remained untainted.

| Workload | 6.18.68 evidence | Limit |
| --- | --- | --- |
| Hardware decode | GStreamer V4L2 stateless H.264, VP9, MPEG-2 and VP8 each produced eight 320×256 frames matching reference hashes | No HEVC decoder exposed on 6.18.68. The same hash test included HEVC on 7.3.9. No high-resolution throughput claim. |
| Panfrost | Mali-T860 MC4, OpenGL ES 3.1; pixel checks on 120 offscreen 1024×1024 frames. Separate 600-frame run scaled 200 → 800 → 200 MHz. | Offscreen only |
| RGA and Hantro | 120 verified 640×480 RGB565 copies; 120 changing 640×480 YUYV frames encoded to JPEG and checked by software decoding | Not a video encoding benchmark |
| Analog and HDMI | Both ALSA cards accepted 48 kHz stereo silence. The integrated r2 SD boot showed no headphone DAPM errors or deferred audio probes. | No audible HDMI or microphone signal test |

For comparison, Alpine's signed `linux-stable-7.1.5-r0` passed all five decode tests in a RAM-only network trial, but only HDMI audio registered and no Bluetooth controller appeared. This was not a board image. See the [6.19 RK3399 HEVC driver](https://github.com/torvalds/linux/blob/v6.19/drivers/media/platform/rockchip/rkvdec/rkvdec.c).

### Headphones and mixer setup

A listener confirmed left, right and combined output with attenuated 48 kHz, 16-bit tones on **6.18.68 with r1 and a temporary device tree in RAM**. Both DAC paths were enabled manually and mixer settings restored afterward. The GPIO and ALSA `Headphones Jack` control tracked insertion and removal. This does not establish a safe volume for full-scale content.

`audio-dtb.sh` now adds the tested `Headphones` widget and `HPOL`/`HPOR` routes to the image's device tree, not the kernel APK. It disables the two unused digital audio endpoints only if the S/PDIF controller is explicitly disabled. Upstream widgets or routing stop the build for review. Copying a DTB directly from a kernel package bypasses this fix.

On RC2, install the optional profile and utilities with `apk --no-network add rockpi4b-plus-ucm alsa-utils`. For builds without the offline tools, export the profile from the companion package sources, verify its signing key and install it alongside `alsa-ucm-conf`. Select `HiFi` / `Headphones` in a UCM client; direct `hw:` playback does not configure the mixer. Start at low volume. The r1 trial verified both DAC routes and jack control. The integrated r2 card passed profile discovery, enable, silent playback and disable, not a repeat of the listening test.

## Full HD decode on the 3.25.1 eMMC installation

These earlier measurements are separate from the [RC2 tests](#rc2-revision-7).

After a normal reboot, explicit GStreamer `v4l2slh264dec` and `v4l2slh265dec` each decoded three eight-frame streams: aligned 1920×1088, cropped 1920×1080 and a separate 1920×1080 control. All 48 frames matched software references. An earlier pipeline with stricter output dimensions failed H.264 negotiation before preroll; the original stream passed with relaxed negotiation and frame checks. This verifies short-stream correctness, not sustained playback or 4K.

### 1080p throughput on the same eMMC installation

A separate unpaced GStreamer test counted 160 output frames per codec after an eight-frame reference check. Repeated short clips through a FIFO reached 9.12 fps HEVC and 9.14 fps H.264. A continuous file (one I-frame and 159 P-frames) reached 9.19 and 9.22 fps respectively. Both paths used explicit V4L2 stateless decoders, NV12 to I420 conversion and a counting sink. A padded NV12 conversion-only control reached 52.60 fps. These are end-to-end pipeline rates, not decoder ceilings. The control does not model access to hardware-backed buffers. Neither decoded pipeline demonstrated real-time 1080p playback.

With the same continuous inputs, a VideoMeta-aware sink accepted 160 NV12 DMA-BUF frames per codec without mapping pixels. Throughput during PLAYING was 379.12 fps HEVC and 377.99 fps H.264 (0.42 seconds each; 0.66 seconds wall time per process). The 1920×1080 visible frame used a 1920×1088 buffer layout. The hardware counter advanced by 336 interrupts for 320 timed frames plus 16 separately checked reference frames. This rules out a 9 fps hardware ceiling for these streams, not all possible decoder limits. The sink did not display or validate timed pixels. Prefer a DMA-BUF consumer that accepts the decoder's stride and padding; sustained display throughput remains untested.

A separate offscreen EGL test on the Alpine 3.25.1 tools-enabled microSD boot imported NV12 decoder DMA-BUFs into Panfrost (Mali-T860 MC4) and rendered 160 synchronized 1080p frames per codec. During PLAYING it measured 95.20 fps HEVC and 140.30 fps H.264 (75.47 and 107.38 fps including startup and teardown). All 27 sampled RGBA pixels per codec passed; no application-side decoder pixel mapping was used. These short tests do not establish sustained throughput, HDMI presentation or audio synchronization.

## Networking, power and expansion

On Alpine 3.25.1 with 7.3.9, two separate RAM-only Bluetooth device tree trials still timed out on HCI reset (opcode `0x0c03`, error `-110`) after idle. Removing `host-wakeup-gpios` disabled runtime PM without fixing the timeout. Lowering the Bluetooth UART maximum to 115200 with the wake GPIO restored also failed. Neither change is shipped.

These are 6.18.68 results unless noted. Throughput is outbound/inbound at the receivers on the test LAN.

| Test | Observation | Limit or failure |
| --- | --- | --- |
| Ethernet | Gigabit link; a 10-second TCP stream measured 940/883 Mbit/s. Earlier tests also covered DHCP, TFTP and HTTP. | No endurance test |
| Wi-Fi | Isolated WPA2-PSK/CCMP AP. Channel 1 SD retest: 22.7/34.2 Mbit/s over 12 seconds with default power saving, 17.4/32.5 disabled, about −60 dBm. | Earlier channel 6 run: 1.31/0.61 Mbit/s. AP settings and boot environment also changed; cause unresolved. |
| Bluetooth | Rebinding the UART driver restored short activation cycles and passive BLE scanning. | HCI Reset timed out after idle on both tracks. No pairing claim. |
| CPU cooling | Clusters reached 1.512/2.016 GHz, then throttled. Stopped at 80 °C after 51 samples; 55.6 °C after 30 s cooling. | Not a sustained-load pass |
| RTC wake | Awake alarm IRQ and suspend-to-idle wake passed with unchanged boot ID and working Ethernet. | **Deep suspend failed to wake** on alarm and required a power cycle. Avoid unattended deep sleep. |
| Watchdog | DesignWare watchdog registered, inactive. | No reset test |
| USB and PCIe | Two 5 Gbit/s root hubs, only a 480 Mbit/s peripheral. Earlier keyboard, mouse and storage enumeration. | No SuperSpeed throughput, Linux gadget or NVMe test; no PCIe endpoint detected. |
| Header and MIPI | I²C7 example checked offline. | No electrical GPIO/SPI/I²C/PWM, camera or panel test. |

Bluetooth reset failed even before Wi-Fi association on SD. Keeping UART runtime power management on did not prevent a timeout after 185 seconds. A temporary `brcm,bcm43438-bt` substitution for `brcm,bcm4345c5` passed once but also failed after 180 seconds. On 7.3.9 initial activation succeeded and reset timed out after 180 seconds. Firmware download alone does not establish readiness.

### Ordered overlays

On Alpine 3.25.1 with `--with-tools` (image `47cde5f`, packages `a21ee4e`), the installed eMMC loader selected microSD. The pristine card matched the full release digest and eight boot-file hashes. The default 28-package system reached 52 packages after offline installation of the tools, UCM and ALSA utilities. After SD data partition creation, selecting I²C7 in `rockpi-config` over UART produced `Applying i2c7.dtbo` on cold boot and registered `ff160000.i2c` as `i2c-7`. Clearing the selection restored the original configuration bytes; the next cold boot returned the node to `disabled` and removed the adapter. Both boots verified the modloop. This tests controller activation, not electrical communication. The eMMC boot region retained its original hash.

With r1 on eMMC selecting SD, `overlays=marker replace` produced `second` at `/proc/device-tree/rockpi4-overlay-test/marker`. Restoring the configuration and removing the fixtures eliminated the node on the next cold boot. Both boots used the SD repository and modloop. This verifies ordering, not pin routing. The modified card was no longer byte-identical to the installer image. See [optional overlays](OVERLAYS.md).

## How boot media are selected

The BootROM can start a valid eMMC loader before trying SD. To test the SD loader itself, hold Maskrom at power-on with the card inserted. Release at the first TPL banner; holding too long can prevent eMMC initialization. No USB-A-to-A cable is needed.

U-Boot r1 and r2 check for `/boot/rockpi4.scr` on SD, then eMMC, falling back to standard discovery if neither script exists. The script calls `bootefi` with the EFI kernel, initramfs and 4B+ Linux device tree. The older r1 loader uses a 4A control tree and can read saved settings. The r2 loader uses a 4B+ control tree and volatile environment and EFI variables.

The script passes `alpine_repo=` for the selected medium (`mmcblk0` = eMMC, `mmcblk1` = SD). The initramfs unmounts competing boot media and filters saved configuration archives so the repository, `apkovl` and modloop stay together. Compare all of these, not just the kernel version:

```sh
uname -r
cat /proc/cmdline /etc/apk/repositories
cat /sys/block/loop*/loop/backing_file
mount | grep mmc
cat /proc/asound/cards
```

With the older U-Boot 2026.07 tested here, interrupt autoboot, run `bootmeth order script` then `bootflow scan -lb mmc1` to try the card explicitly. Do not save temporary settings or disable signature checks. Rebuild through this project, not with bare `update-kernel`, to retain media selection and clock handling.

[HISTORY.md](HISTORY.md) records earlier experiments, not current build or boot instructions.
