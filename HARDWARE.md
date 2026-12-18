# ROCK Pi 4B+ hardware and boot notes

The reference test used two RK3399/OP1 boards with 2 GiB RAM, 32 GB soldered eMMC and AP6212 wireless. Alpine 3.24.4 with `6.18.44-0-rockpi4` booted on both. This is a record of those tests, not a guarantee for other RAM sizes, radio variants or later kernels.

| Subsystem | Evidence | Still unverified or limited |
| --- | --- | --- |
| microSD and eMMC | Cold boot on both; eMMC HS400 Enhanced Strobe; SD priority with both installed | Unrelated SPI firmware may take precedence |
| CPU and sensors | Six cores online, two frequency policies, CPU and GPU temperatures reported | Extended thermal and suspend testing |
| Ethernet | Gigabit link, DHCP, TFTP and HTTP transfers | Sustained throughput |
| HDMI and serial | Login consoles, U-Boot interaction | HDMI modes beyond the test display |
| Wi-Fi and Bluetooth | Passive Wi-Fi scan; controller patched to build 1049 | Association, pairing, sustained traffic |
| Analog and HDMI audio | Both ALSA cards accepted 48 kHz stereo silence | Audible playback, microphone and jack sensing. Headphone DAPM warning remains. S/PDIF controller disabled in upstream DT; `sound-dit` defers. |
| Mali, RGA and video codecs | Panfrost render node, RGA, RKVDEC and Hantro device nodes | Actual rendering, decode and encode workloads |
| USB | Keyboard, mouse and storage enumeration | SuperSpeed throughput and Linux gadget mode |
| PCIe, MIPI and expansion buses | No acceptance claim | Test with real NVMe, cameras, panels and peripherals |

## Kernel refresh: 6.18.68

On the second board, the unmodified Alpine 3.24.4 image built from [db67259](https://github.com/ssttevee/alpine-rockpi4/commit/db6725935803b93987c54aa1e662f4d72556030f) with `6.18.68-0-rockpi4` reached both login consoles on cold power-on. The installed eMMC U-Boot r1 selected microSD automatically, with the older 6.18.44 system still on eMMC. Only SD was mounted. Its APK repository and signed modloop were used, and all eight boot files matched the build manifest. This was not a standalone eMMC test of 6.18.68.

Both audio cards, the GPU, video devices, Wi-Fi and Bluetooth registered. A separate network boot using the same kernel and signed modloop with a network-enabled initramfs also passed a passive Wi-Fi scan and silent stereo PCM tests at 48 kHz. The S/PDIF deferred probe remains.

## 6.18.68 bench tests: loader and headphone output

The r2 loader cold-booted from microSD with Maskrom held at power-on. U-Boot and both SMBIOS names reported `Radxa ROCK Pi 4B+`. The previous environment CRC and EFI persistence warnings disappeared. Ethernet, Wi-Fi and Bluetooth addresses matched the same board under r1. A voltage-select timeout still appeared during EFI discovery; the affected controller was not identified. This was not an r2 eMMC boot.

A separate warm boot through the installed r1 loader used a temporary Linux device tree in RAM. Adding a `Headphones` widget routed to `HPOL` and `HPOR` resolved the missing-pin warning. With the upstream S/PDIF controller disabled, disabling both dangling digital audio nodes also cleared the deferred probe. Neither edit is part of the stock image.

Headphone insertion changed the detection GPIO from low to high and ALSA reported `Headphones Jack` on. With both DAC mixer paths enabled, a listener confirmed left, right and combined output at a comfortable level using attenuated stereo test tones (48 kHz, signed 16-bit). Mixer settings were restored. On removal the GPIO returned low, ALSA reported `Headphones Jack` off, and the headphone endpoint disconnected without a DAPM warning. This does not establish a safe volume for full-scale content, automatic mixer setup, microphone capture or audible HDMI output.

## Audio on current builds

`audio-dtb.sh` now applies the tested headphone widget and routing to the image's copy of the Linux device tree, not the kernel APK. It disables the two digital audio endpoints only when their S/PDIF controller is explicitly disabled. An upstream tree that already supplies widgets or routing stops the build for review. Replacing the DTB directly from a kernel package bypasses this step.

The optional `rockpi4b-plus-ucm` package in the companion package repository supplies the `HiFi` / `Headphones` profile. It is separate from the three image inputs. Install it with its trusted signing key and `alsa-ucm-conf` on the running system. A UCM client must select the device; direct `hw:` playback alone does not configure the mixer. Start at low volume.

On the physical board with the temporary routing fix and r1 loader, `alsaucm` found the profile and jack control. Enabling headphones set both DAC channels to 108 and connected both routes; disabling disconnected both. This test used silence, not the earlier audible test tones. The r2 card alias was checked in simulation.

## Integrated microSD cold boot (b5561bc)

The second 2 GiB board cold-booted r2 from microSD with the older eMMC system present. Both consoles reached login, the eight manifest hashes matched, modloop verification passed and only SD was mounted. The commented overlay template was read; this test did not request any overlays. The optional UCM profile also passed discovery, enable, silent playback and disable on the physical r2 Analog card. No headphone DAPM errors or deferred audio probes appeared.

Without a [backup battery](https://docs.radxa.com/en/rock4/rock4ab-se/getting-started/interface-usage/rtc), the RTC retained UTC over a warm reboot but returned to 2013 after power removal. The original build selected `hwclock` automatically for recent RTC dates. This could enable both clock services after an LBU restore. Current builds default to `swclock` and honor saved runlevel choices; see [clock configuration](README.md#system-time-and-the-optional-rtc-battery). On the upgraded 7.3.9 SD system, a replacement initramfs recovered a dual-service archive, honored a saved `hwclock`-only warm boot and a `swclock`-only cold boot, and restored HTTPS package updates with the 2013 RTC. Battery retention itself was not tested.

## Ordered overlays on hardware

With the existing r1 eMMC loader selecting the microSD system, the card's
`overlays=marker replace` configuration applied both test fixtures in order.
Linux exposed `second` at `/proc/device-tree/rockpi4-overlay-test/marker`.
Restoring the original configuration and removing both fixtures eliminated
the node on the next cold boot. Both boots used only the SD repository and
modloop. This tests overlay loading, not external pin routing. The card was
no longer byte-identical to the original installer image after the test.

## Hardware workloads

With kernel 6.18.68 and temporary tools in RAM, Panfrost reported Mali-T860
MC4 (OpenGL ES 3.1) and passed pixel checks on 120 offscreen 1024×1024
frames. Rockchip RGA copied 120 verified 640×480 RGB565 frames. Hantro
encoded 120 changing 640×480 YUYV frames to JPEG; software decoding checked
each output. This does not test hardware H.264 or H.265 decoding. A single
10-second TCP stream measured 940 Mbit/s outbound and 883 Mbit/s inbound
at the receiving endpoints on the test LAN.

## Extended hardware matrix (Alpine 3.24.4, 6.18.68)

These additional tests used a network-enabled initramfs and RAM-only tools on
one 2 GiB board. They do not certify every peripheral or board revision.

| Test | Observation | Limit |
| --- | --- | --- |
| Hardware decode | Explicit GStreamer V4L2 stateless H.264, VP9, MPEG-2 and VP8 decoders each produced eight 320×256 frames matching reference hashes | No hardware HEVC decoder exposed; no high-resolution performance claim |
| CPU cooling | Both clusters reached 1.512/2.016 GHz, then throttled. The test stopped at 80 °C after 51 samples and cooled to 55.6 °C after 30 s | Not a sustained-load pass; check cooling before longer runs |
| GPU scaling | 200 → 800 → 200 MHz with Panfrost and 600 verified frames | Offscreen workload only |
| Wi-Fi | Isolated WPA2-PSK/CCMP AP, channel 6, TCP 1.31 Mbit/s out and 0.61 Mbit/s in | Poor throughput; disabling power save did not resolve it. Retest against a second AP |
| Bluetooth | HCI reset timed out after long uptime. Rebinding the UART driver restored the controller and passive BLE scans detected six devices | First activation unreliable; no pairing claim |
| RTC wake | Awake alarm IRQ and suspend-to-idle wake passed with the same boot ID and working Ethernet afterward | Deep suspend did not return on the alarm. A power cycle was required; avoid unattended deep sleep |
| Watchdog | DesignWare watchdog registered, inactive | No reset test |
| USB/PCIe | Two 5 Gbit/s root hubs, only a 480 Mbit/s peripheral. No PCIe endpoint detected | Requires SuperSpeed storage and NVMe for throughput tests |
| Header and audio | I²C7 overlay checked offline. HDMI sink advertises stereo PCM and analog capture is enumerated | No electrical GPIO/SPI/I²C/PWM test, microphone signal test or audible HDMI confirmation |

### Radio retest from microSD

On a later SD boot with the same isolated Raspberry Pi AP on channel 1,
12-second TCP tests measured 22.7 Mbit/s out and 34.2 Mbit/s in at the
receivers with default power saving, versus 17.4 and 32.5 Mbit/s with it
disabled. Signal was about −60 dBm. The AP configuration, time and boot
environment also differed from the channel 6 test, so the cause of the
slow run is unresolved. No change to Wi-Fi defaults is needed for this result.

Bluetooth reset also timed out on an SD boot before Wi-Fi association.
Rebinding the controller allowed multiple short off/on cycles. Temporarily
substituting `brcm,bcm43438-bt` for the upstream `brcm,bcm4345c5` in RAM
did not fix the failure: after 180 seconds idle, HCI Reset (0x0c03) timed
out again. Successful firmware download is not a Bluetooth readiness test.

## Comparative kernel and Bluetooth tests

A RAM-only network boot on the same board using Alpine 3.24's signed
`linux-stable-7.1.5-r0`, an adapted initramfs and matching signed modloop
passed the same eight-frame hash test for all five codecs, including H.265
via `v4l2slh265dec`. The [6.19 RK3399 driver](https://github.com/torvalds/linux/blob/v6.19/drivers/media/platform/rockchip/rkvdec/rkvdec.c)
includes HEVC; the 6.18.68 driver does not. This was not a production image:
only HDMI audio registered and no Bluetooth controller appeared on this boot.
The default kernel remains 6.18.68.

With the stock device tree, three short Bluetooth activation cycles passed.
Holding UART runtime power management on across a 185-second idle period
still resulted in an HCI reset timeout. The same test passed once with the
alternate compatible string. Neither change is a demonstrated fix.

## Board-specific 7.3.9 trial

With the same 18 configuration inputs and all 31 effective requirements, the
7.3.9 board flavor booted via EFI over the network on Alpine 3.24.4 with a
network-enabled initramfs and verified modloop. On that same boot, all five
hardware decoders (including HEVC) passed the frame hash tests, analog and
HDMI accepted silent 48 kHz stereo, and Panfrost, RGA and Hantro JPEG passed
their workloads. Bluetooth activated initially but HCI Reset timed out after
180 seconds idle. The kernel remained untainted. No board-specific kernel
source patch was added. This test does not establish audible output, pairing,
deep resume or standalone 7.3.9 media boot.

## How boot media are selected

The SoC starts a loader before Linux exists. A working eMMC loader can take precedence over the loader on a card. On the tested boards, holding Maskrom at power-on with a bootable SD inserted bypassed the eMMC loader. Release at the first TPL banner; holding too long can prevent eMMC initialization. No USB-A-to-A cable is needed for this procedure.

U-Boot r1 and r2 check for `/boot/rockpi4.scr` on SD, then eMMC. Standard discovery is a fallback only if neither script is found. The script calls `bootefi` with the EFI kernel, initramfs and 4B+ Linux device tree. Older r1 loaders use a 4A control tree and can read saved settings. The r2 loader uses a 4B+ control tree and volatile environment and EFI variables. See [optional overlays](OVERLAYS.md).

The aliases are fixed for this board: `mmcblk0` is eMMC and `mmcblk1` is SD. The script passes the selected repository via `alpine_repo=`. The image builder inserts a small helper into Alpine's diskless initramfs after discovery. It unmounts competing boot media and filters overlay candidates so the package repository, configuration and module loop stay together. Other devices remain available to Linux. Regenerating with bare `update-kernel` can omit this customization. Rebuild through this project.

To diagnose selection, compare all of these, not just the kernel version:

```sh
uname -r
cat /proc/cmdline /etc/apk/repositories
cat /sys/block/loop*/loop/backing_file
mount | grep mmc
cat /proc/asound/cards
```

With the older U-Boot 2026.07 tested here, interrupt autoboot, run `bootmeth order script` then `bootflow scan -lb mmc1` to try the card explicitly. Do not save temporary settings. Missing drivers or an untrusted APK index are not reasons to disable signature checks.

See [HISTORY.md](HISTORY.md) for the earlier experimental design and debugging notes. Its build and boot instructions are historical.
