# Alpine Linux for the Radxa ROCK Pi 4B Plus

This project creates a bootable, diskless Alpine Linux image for the RK3399
ROCK Pi 4B Plus. It combines two independent layers:

- Board firmware: RK3399 BootROM, U-Boot TPL/SPL, TF-A, and U-Boot proper.
- Linux payload: kernel, initramfs, device tree, boot configuration, and the
  userspace source used to construct the root filesystem.

The downloaded `alpine-uboot-3.24.1-aarch64.tar.gz` is useful for the second
layer. Despite its name, it is a generic media payload, not a ready-to-flash
ROCK Pi image. Its bundled RK3399 U-Boot binaries target other boards. This
project builds upstream U-Boot's supported `rock-pi-4-rk3399` target instead.

## Build

Docker is the only host dependency. The current directory already contains the
official Alpine 3.24.1 generic U-Boot archive, so run:

```sh
./build.sh
```

The first build downloads and compiles pinned U-Boot and TF-A releases. Source
and build results are cached under `.cache/`. The output is:

```text
output/alpine-rock-pi-4b-plus-3.24.1-aarch64.img.gz
output/alpine-rock-pi-4b-plus-3.24.1-aarch64.img.gz.sha256
```

When several Alpine archives exist, select one by filename:

```sh
ALPINE_ARCHIVE=alpine-uboot-3.24.1-aarch64.tar.gz ./build.sh
```

`IMAGE_SIZE_MB`, `SERIAL_BAUD`, `UBOOT_VERSION`, and `TFA_VERSION` are also
overridable. The minimum accepted image size is 768 MiB; 1024 MiB is the
default because the current generic media contains roughly 592 MB of files.

For diagnostics, build U-Boot and Linux for 115200 baud and enable early kernel
and Alpine initramfs logging:

```sh
KERNEL_DEBUG=1 ./build.sh
```

This creates `output/alpine-rock-pi-4b-plus-3.24.1-aarch64-debug.img.gz`.
The normal image and the board's default serial rate remain unchanged. If DRM
initialization prevents login, build a UART-only recovery image with:

```sh
KERNEL_DEBUG=1 DISABLE_DRM=1 ./build.sh
```

That creates an image ending in `-debug-nodrm.img.gz` and blacklists
`rockchipdrm`, so Linux HDMI output is intentionally unavailable.

To test native Rockchip HDMI without handing the EFI framebuffer from
`simpledrm` to `rockchipdrm`, build:

```sh
KERNEL_DEBUG=1 DISABLE_SIMPLEDRM=1 ./build.sh
```

This creates an image ending in `-debug-nosimpledrm.img.gz`. The display stays
blank during early Linux boot and should activate when native Rockchip DRM
initializes.

The diagnostic command line itself is tunable. `VERBOSE_LOGLEVEL=0` drops
`ignore_loglevel` and the enlarged log buffer, `INITCALL_DEBUG=0` drops
`debug_init` and per-initcall tracing, and `DRM_DEBUG_MASK=0` removes the
`drm.debug` parameter entirely; defaults preserve the full firehose. When all
three are quiet the output name gains `-quiet`. For example:

```sh
CUSTOM_KERNEL=1 KERNEL_DEBUG=1 VERBOSE_LOGLEVEL=0 INITCALL_DEBUG=0 \
    DRM_DEBUG_MASK=0 ./build.sh
```

creates `output/alpine-rock-pi-4b-plus-3.24.1-aarch64-debug-builtin-drm-quiet.img.gz`
with 115200 UART and earlycon intact but no per-event spew.

To match the driver lifecycle used by official Radxa images, rebuild Alpine's
kernel with the RK3399 display, HDMI, I2C, RK808, regulator, clock, I/O-domain,
and HDMI PHY drivers built in:

```sh
CUSTOM_KERNEL=1 KERNEL_DEBUG=1 ./build.sh
```

This creates an image ending in `-debug-builtin-drm.img.gz`. The builder uses
Alpine's exact `6.18.35-r0` source recipe (aports revision
`954487c7d11ef901fdf7350f9fa8638e7a45df4e`) and configuration, flips the whole
display/PMIC dependency chain to built-in (`CONFIG_DRM`, `CONFIG_DRM_ROCKCHIP`,
`CONFIG_DRM_DW_HDMI`, `CONFIG_MFD_RK8XX`, `CONFIG_MFD_RK8XX_I2C`,
`CONFIG_REGULATOR_RK808`, `CONFIG_COMMON_CLK_RK808`, `CONFIG_I2C`,
`CONFIG_I2C_RK3X`, `CONFIG_ROCKCHIP_IODOMAIN`,
`CONFIG_PHY_ROCKCHIP_INNO_HDMI`), plus `CONFIG_DEVFREQ_GOV_SIMPLE_ONDEMAND`
so the Mali GPU probe succeeds instead of losing the devfreq-governor
coldplug race, and the built-in Bluetooth UART stack (`CONFIG_BT`,
`CONFIG_BT_HCIUART`, `CONFIG_BT_HCIUART_BCM`) that claims the board's
serdev bluetooth node. It then rebuilds every module for the changed
configuration, and replaces the kernel, board DTB, initramfs, and modloop as
one ABI-matched set. Module signing and module compression are disabled;
compressed `.ko` files combined with the container's `depmod` once produced
empty `modules.dep` indexes, and the initramfs and modloop compress their
contents as wholes anyway. Custom builds also pass `modloop_verify=no`: the
rebuilt modloop carries no Alpine release signature, and OpenRC's modloop
service refuses unsigned images by default, which would leave the running
system without `/lib/modules` entirely.

The rationale is driver lifecycle: Radxa's official images use a downstream
6.1 kernel that compiles this entire chain into the kernel image, so display
probing completes inside one in-kernel component loop. Alpine ships the same
hardware support as parallel initramfs modules whose coldplug defers on PMIC
suppliers; the stock payload stops after binding both VOPs while
`ff940000.hdmi` waits for RK808 regulators, even with the `rk8xx-*` injection
workaround applied. Building the chain in removes initramfs probe ordering
from the equation entirely.

Kernel compilation is performed inside the container because Linux source
filenames collide on the default case-insensitive macOS filesystem. The
resulting `vmlinuz-lts` is a plain arm64 `Image` instead of Alpine's EFI-stub
kernel, so U-Boot can also boot the extlinux entry directly with `booti`.
The initial build takes substantially longer than normal image assembly.

Verify the result before flashing it. The sidecar checksum must match, and
inside the image `boot/config-6.18.35-0-lts` must set every symbol above to
`=y`; `modules.builtin` in both `boot/initramfs-lts` and `boot/modloop-lts`
must list `gpu/drm/rockchip/rockchipdrm.ko`, `mfd/rk8xx-core.ko`,
`mfd/rk8xx-i2c.ko`, `synopsys/dw-hdmi.ko`, and
`phy/rockchip/phy-rockchip-inno-hdmi.ko` while no matching loadable `.ko`
files exist anywhere; and both `modules.dep` files must be nonempty. Only
`rk8xx-spi.ko` remains modular, which this board never uses because its PMIC
sits on I2C.

## Flash

Verify the checksum, identify the whole target device carefully, unmount it,
and write the decompressed image. On Linux:

```sh
(cd output && sha256sum -c alpine-rock-pi-4b-plus-3.24.1-aarch64.img.gz.sha256)
gzip -dc output/alpine-rock-pi-4b-plus-3.24.1-aarch64.img.gz \
  | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

On macOS, use the raw whole-disk device returned by `diskutil list`:

```sh
(cd output && shasum -a 256 -c alpine-rock-pi-4b-plus-3.24.1-aarch64.img.gz.sha256)
diskutil unmountDisk /dev/diskN
gzip -dc output/alpine-rock-pi-4b-plus-3.24.1-aarch64.img.gz \
  | sudo dd of=/dev/rdiskN bs=4m
diskutil eject /dev/diskN
```

For eMMC in Maskrom mode, `rkdeveloptool` writes the same complete image. Load
a compatible RK3399 USB download helper first, then write from sector zero:

```sh
./flash-emmc.sh
```

The script defaults to the diagnostic image and
`rk3399_loader_v1.27.126.bin`. It verifies the image checksum, requires exactly
one device in Maskrom mode, asks for confirmation, decompresses into a temporary
directory, writes the complete image, resets the board, and removes the
temporary file. Paths can be supplied explicitly:

```sh
./flash-emmc.sh output/image.img.gz path/to/rk3399_loader.bin
```

If USB permissions require root on Linux, run the complete script with `sudo`.
Use `--yes` only for unattended operation.

Without arguments the script flashes the *module-based* `-debug.img.gz`. To
physically test the built-in-driver kernel, pass its path explicitly:

```sh
./flash-emmc.sh \
  output/alpine-rock-pi-4b-plus-3.24.1-aarch64-debug-builtin-drm.img.gz
```

After display bring-up, prefer the quiet variant for everyday use; it differs
from the verbose build only in `extlinux/extlinux.conf` and
`boot/grub/grub.cfg`:

```sh
./flash-emmc.sh \
  output/alpine-rock-pi-4b-plus-3.24.1-aarch64-debug-builtin-drm-quiet.img.gz
```

This image ships with Wi-Fi firmware baked into its modloop by default.
Rebuild with `WIFI_FIRMWARE=0` for a blank state without it. Keep at most
one `*.apkovl.tar.gz` on the media, because Alpine's initramfs expects a
single overlay.

The USB helper is not part of this repository. Obtain it from Radxa and verify
its provenance before use. Maskrom is a BootROM USB protocol; it does not make
the eMMC appear as a host block device.

## General Image Recipe

A custom Linux image for an ARM board needs all of the following:

1. A firmware chain that initializes this exact SoC and board, including DRAM.
2. A non-overlapping partition layout that preserves the SoC's raw boot areas.
3. A kernel built for the architecture with the board's early storage drivers.
4. A DTB matching the board and normally built with that kernel.
5. An initramfs if drivers or userspace are needed before mounting root.
6. A root filesystem, or an initramfs process that creates one in RAM.
7. A bootloader configuration connecting those pieces with the right paths and
   kernel command line.

For a conventional distro, put its rootfs on ext4 and use an extlinux entry
similar to:

```text
LABEL linux
    LINUX /boot/Image
    INITRD /boot/initramfs
    FDT /boot/dtbs/rockchip/rk3399-rock-pi-4b-plus.dtb
    APPEND root=PARTUUID=<root-partition-id> rootfstype=ext4 rootwait rw console=ttyS2,1500000n8
```

Prefer `PARTUUID` or filesystem `UUID` over `/dev/mmcblk*`, because SD and eMMC
enumeration can change. The initramfs must contain any modular MMC, NVMe,
filesystem, encryption, LVM, or RAID support required to reach root.

U-Boot standard boot normally reads `/extlinux/extlinux.conf` or
`/boot/extlinux/extlinux.conf`. Its filesystem support, boot targets, load
addresses, kernel format, and DTB handling must all be compatible with the
payload. This generic recipe applies to any distro; package management and
rootfs creation are distro-specific.

## Alpine Diskless Specialization

Alpine's generic U-Boot archive already supplies:

- `boot/vmlinuz-lts`, `boot/initramfs-lts`, and `boot/modloop-lts`
- DTBs, including `rk3399-rock-pi-4b-plus.dtb`
- A small boot APK repository marked by `apks/.boot_repository`
- A generic `extlinux/extlinux.conf`

The builder copies this payload to FAT32 and replaces the generic extlinux
entry. It names the Plus DTB explicitly; `FDTDIR` would depend on U-Boot's
`fdtfile` value and is not deterministic for this board. It deliberately omits
`root=`. Alpine's initramfs then discovers the boot repository, creates a tmpfs
root, installs the base system into it, and mounts the read-only modloop.

The EFI executable is retained because Alpine's `vmlinuz-lts` is an EFI-stub
kernel, not the raw arm64 `Image` expected by U-Boot's `booti` command. The
builder replaces generic GRUB configuration with a board-specific entry that
loads the Plus DTB and the configured UART arguments. Direct extlinux is kept
for inspection, but current U-Boot reports `Bad Linux ARM64 Image magic` if it
tries to boot this packaged kernel directly.

For the stock Alpine kernel, the builder adds `rk8xx-core.ko` and
`rk8xx-i2c.ko` from modloop to the initramfs, regenerates its module indexes,
and explicitly loads `rk8xx-i2c` as a boot module. Alpine includes
`rockchipdrm.ko` and `rk808-regulator.ko` there but omits these MFD providers,
leaving HDMI waiting for its PMIC regulator while DRM binds its components.
The `CUSTOM_KERNEL=1` build instead makes the complete dependency chain built
in and does not apply this module-injection workaround.

No `*.apkovl.tar.gz` exists in the untouched download. Alpine Local Backup
creates one only after setup. Run `setup-alpine`, choose `none` for the install
disk to remain diskless, configure writable APK cache/LBU storage, and commit:

```sh
setup-apkcache
setup-lbu
lbu commit
```

Uncommitted configuration disappears at reboot. Installed packages are
recovered from `/etc/apk/world` plus the APK cache.

### Wi-Fi Firmware

Loading any runtime module first requires a mounted modloop; if OpenRC's
modloop service has not linked `/lib/modules`, mount it by hand before
`modprobe brcmfmac`:

```sh
mkdir -p /.modloop /lib
mount -o loop,ro /media/mmcblk0p1/boot/modloop-lts /.modloop
ln -sfn /.modloop/modules /lib/modules
```

The ROCK Pi 4B Plus Wi-Fi module enumerates on `sdio0` as Broadcom BCM43430
(SDIO ID `02D0:A9A6`; Ampak AP6212), so `brcmfmac` asks for
`brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.bin`, deriving the suffix from
the machine compatible. The generic Alpine payload ships no Wi-Fi firmware
at all: no `linux-firmware` package exists in its boot repository, the
modloop carries modules only, and there is no kernel package. By default
(`WIFI_FIRMWARE=1`) the builder downloads pinned upstream files and bakes
them into the custom modloop at `modules/firmware/brcm/`; OpenRC's modloop
service symlinks `/lib/firmware` there when the directory exists, so the
driver works with no overlay involved. `WIFI_FIRMWARE=0` omits them.
Stock-kernel builds cannot modify their signed modloop, so with the flag
set they deliver the same files through a generated
`wifi-firmware.apkovl.tar.gz` overlay at the FAT root, which Alpine's
initramfs applies into the tmpfs root on every boot:

- `brcmfmac43430-sdio.bin` from `cypress/cyfmac43430-sdio.bin`
- `brcmfmac43430-sdio.clm_blob`
- NVRAM from `brcmfmac43430-sdio.AP6212.txt`, installed under both the
  board-specific `.radxa,rockpi4b-plus.txt` name and the plain fallback.
- `BCM4343A1.hcd` (Ampak-authored, installed under the board-specific
  name `hci_bcm` tries first), `BCM43430A1.hcd` (Raspberry Pi
  bluez-firmware, generic fallback) and `BCM4345C5.hcd` (AP6256-class).
  The Raspberry Pi patch hangs AP6212-class silicon right after the
  download; the Ampak one attaches cleanly (`hci0 … build 1049`). The
  matching driver is built into these kernels; no Bluetooth userspace
  ships by design — `apk add bluez` once a network is up.

If the SDIO device never appears
(`ls /sys/bus/sdio/devices/` stays empty), rebind the controller once the
system is up and watch `dmesg` for `new ... SDIO card`:

```sh
echo fe310000.mmc > /sys/bus/platform/drivers/dwmmc_rockchip/unbind
sleep 1
echo fe310000.mmc > /sys/bus/platform/drivers/dwmmc_rockchip/bind
```

## Image Layout

The generated image uses this simple layout, in 512-byte sectors:

```text
sector 0              MBR
sector 64             upstream u-boot-rockchip.bin
sector 32768 (16 MiB) FAT32 Alpine diskless media
```

MBR is a convenience, not an RK3399 requirement. GPT also works because its
primary metadata ends before sector 64. Whichever table is used, loader data,
partitions, and GPT backup metadata must not overlap.

Do not confuse the combined upstream image above with Radxa's older split
format. A matched split set uses `idbloader.img` at sector 64, `uboot.img` at
16384, and `trust.img` at 24576. Mixing components or offsets between the two
formats is unsafe.

## Diagnostics And Limits

UART2 is on header pins 6 (ground), 8 (board TX), and 10 (board RX). The image
uses 1,500,000 baud, 8N1 by default; diagnostic builds force 115200. Connect
only GND, adapter RX to board pin 8, and adapter TX to pin 10; do not connect
VCC. To get more kernel output, remove `quiet` if added and append
`debug_init` in `extlinux.conf`.

When reading a UART capture, first identify which variant booted. The
module-based images load `rockchipdrm` and `rk8xx_i2c` late from the modloop,
visible as `[rockchipdrm]`/`[rk8xx_i2c]` log suffixes and `/module/*` uevents;
the `CUSTOM_KERNEL=1` image prints no such suffixes because those drivers are
built in. In a module-based image, stopping immediately after
`bound ff900000.vop` and `bound ff8f0000.vop` is expected behavior:
`ff940000.hdmi` probe defers (`-517`) while its regulator suppliers are
missing. That same point is where the built-in-driver image must instead
continue into `dw_hdmi` connector and RK808 regulator initialization.

An endless stream of `drm_update_vblank_count` lines is not a failure loop.
With `drm.debug=0x1ff`, mask bit `0x20` logs on every vblank interrupt, so an
actively scanning-out display emits dozens of lines per second over one
115200 console and can stall the rest of boot behind UART throughput. A
steadily rising counter there is proof that HDMI output is live. Once the
boot path is known good, switch to a quiet build to see OpenRC and login
promptly.

This build can be checked structurally, but only a physical boot test validates
DRAM initialization, U-Boot's device enumeration and load addresses, regulators,
the kernel, and peripherals. Mainline support is appropriate for general SBC
use; video acceleration and some display/audio features may still differ from
Radxa's BSP. RK3399 BootROM cannot boot directly from NVMe, so firmware must
start from SPI, eMMC, or microSD before U-Boot accesses NVMe.

## Primary References

- [Upstream U-Boot Rockchip documentation](https://docs.u-boot.org/en/latest/board/rockchip/rockchip.html)
- [U-Boot generic distro boot](https://docs.u-boot.org/en/latest/develop/distro.html)
- [U-Boot extlinux/PXE format](https://docs.u-boot.org/en/latest/usage/pxe.html)
- [Linux arm64 boot protocol](https://github.com/torvalds/linux/blob/master/Documentation/arch/arm64/booting.rst)
- [Linux ROCK Pi 4B Plus device tree](https://github.com/torvalds/linux/blob/master/arch/arm64/boot/dts/rockchip/rk3399-rock-pi-4b-plus.dts)
- [Alpine generic U-Boot image profile](https://github.com/alpinelinux/aports/blob/master/scripts/mkimg.uboot.sh)
- [Alpine mkinitfs boot parameters](https://github.com/alpinelinux/mkinitfs/blob/master/mkinitfs-bootparam.7.in)
- [Alpine diskless mode](https://wiki.alpinelinux.org/wiki/Diskless_Mode)
- [Radxa's historical split U-Boot procedure](https://wiki.radxa.com/Rockpi4/dev/u-boot)
- [Radxa eMMC USB installation](https://wiki.radxa.com/Rockpi4/dev/usb-install)
