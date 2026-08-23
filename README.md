# Alpine Linux image for the Radxa ROCK Pi 4B Plus

A blank-state, diskless [Alpine Linux](https://alpinelinux.org/) image for
the Radxa ROCK Pi 4B Plus (RK3399). It boots to a login prompt on HDMI and
serial, keeps nothing persistent, and is meant as a clean base to build on.
Nothing else — for usage questions consult the official
[Alpine wiki](https://wiki.alpinelinux.org/wiki/Main_Page) (diskless mode,
apk, lbu, setup scripts).

Validated on hardware:

- serial console on the debug UART at 115200 baud
- native HDMI display and login console
- boot from eMMC (flash via Maskrom USB) and microSD
- Wi-Fi (BCM43430/AP6212) attaching automatically at boot
- Bluetooth (hci0, patchram applied)
- Mali GPU probe (panfrost)

## Build

Requires Docker. From a checkout containing an Alpine
`alpine-uboot-*-aarch64.tar.gz` archive:

    ./build.sh

Produces one image plus checksum in `output/`. Version overrides:

| Variable | Default |
|---|---|
| ALPINE_ARCHIVE | single archive in the checkout root |
| UBOOT_VERSION | v2026.07 |
| TFA_VERSION | v2.13.0 |

The first build compiles TF-A, U-Boot and the kernel from source (well
over an hour); later builds reuse `.cache/` and are much faster.

## Flash to eMMC

Put the board in Maskrom mode with the single target connected, then:

    ./flash-emmc.sh [--yes] [image.img.gz]

This erases the eMMC and writes the complete image. The same image boots
from microSD when written with dd.

## Image layout

    sector 0              MBR
    sector 64             TF-A + U-Boot
    sector 32768 (16 MiB) FAT32 diskless media (label ALPINE)

## Deviations from the stock archive

Kept to the minimum that preserves full hardware function; rationale and
diagnostics in [DEBUGGING.md](DEBUGGING.md):

- kernel rebuilt from Alpine's own recipe with the RK3399 display/HDMI,
  RK808 PMIC, GPU-devfreq and serial-Bluetooth chains built in;
  module signing/compression disabled
- unsigned modloop accepted via `modloop_verify=no`
- Wi-Fi/Bluetooth/regulatory firmware baked into initramfs and modloop
  (the module ships without any of it)
- board DTB passed explicitly by the bootloader, serial console enabled
