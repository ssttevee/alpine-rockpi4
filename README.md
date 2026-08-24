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

The image is assembled with Alpine's own release tooling: a cloned
[aports](https://github.com/alpinelinux/aports) tree (patched from
`patches/`), `abuild`-built `linux-lts`, and `scripts/mkimage.sh`, whose
`update-kernel` step produces the initramfs (mkinitfs) and modloop
(mksquashfs) exactly as in the official Generic U-Boot releases.

Run it on an aarch64 Alpine host:

    sudo ./build.sh

Or on any machine with Docker/Podman (ARM64 recommended, e.g. Apple
Silicon), which runs the same script in a throwaway `alpine` container:

    ./run-in-container.sh

To sign locally built packages and the boot repository with an existing
abuild key, specify its configuration directory. The directory is mounted
read-only by the container wrapper:

    ABUILD_USERDIR="$HOME/.abuild" ./run-in-container.sh

Produces one image plus checksum in `output/`. Version overrides:

| Variable | Default |
|---|---|
| APORTS_REF | 3.24-stable tip (73d5493e10884b94fa2fe468f33f9b8427193273) |
| UBOOT_VERSION | v2026.07 |
| TFA_VERSION | v2.13.0 |
| ABUILD_USERDIR | Generate and reuse a key under `.cache/keys` |

The first build fetches all sources and compiles the kernel (well over an
hour); later builds reuse `.cache/` and are much faster.

## Flash to eMMC

Put the board in Maskrom mode with the single target connected, then:

    ./flash-emmc.sh [--yes] [image.img.gz]

This erases the eMMC and writes the complete image. The same image boots
from microSD when written with dd.

## Image layout

    sector 0              MBR
    sector 64             TF-A + U-Boot
    sector 32768 (16 MiB) FAT32 diskless media (label ALPINE)

## Deviations from the stock release

Kept to the minimum that preserves full hardware function; rationale and
diagnostics in [DEBUGGING.md](DEBUGGING.md):

- linux-lts rebuilt via Alpine's own recipe (patched aports, abuild) with
  the RK3399 display/HDMI, RK808 PMIC, GPU-devfreq and serial-Bluetooth
  chains built in
- unsigned modloop accepted via `modloop_verify=no`
- a small board firmware package (AP6212 Wi-Fi/Bluetooth) delivered into
  the modloop and, via an mkinitfs feature, the initramfs
- board DTB passed explicitly by the bootloader, serial console enabled
