# Historical debugging notes (pre-package 3.24.1 prototype)

These are archived investigation notes, not the current build procedure. See README.md for the package-based build, signing, and current hardware limitations.

Technical rationale for everything the build changes, plus the diagnostic
history that produced those decisions. For what the image *is*, read
README.md instead.

## How the image is built

The build uses the same tooling as the official releases:

1. aports is cloned at a pinned commit and three patches are applied:
   the linux-lts config change below (plus a pkgrel/provider_priority
   bump so the local package wins over the mirror), a new
   `mkimg.rockpi4bplus.sh` profile derived from the Generic U-Boot
   profile, and an apk-tools 3 compatibility fix for abuild signing.
2. `abuild` builds `linux-lts` and the `rockpi4b-plus-firmware` package
   into a local repository that is passed to mkimage first.
3. `scripts/mkimage.sh --profile rockpi4bplus` drives everything else:
   it stages a rootfs with apk, then `update-kernel` (alpine-conf)
   installs the kernel, runs `mkinitfs -b <rootfs>` for the initramfs
   and packs modules plus firmware into the modloop squashfs.
4. Two hooks carry the board specifics through that pipeline untouched:
   `modloop_addons` stages the firmware package into the rootfs (its
   files reach the modloop via update-kernel's `*.hcd` sweep and the
   `--modloopfw` list for the Wi-Fi alias names), and the HCDs reach
   the initramfs through mkinitfs.conf's `custom_files`, which build.sh
   writes into the build container. The package also ships an mkinitfs
   feature file, but mkinitfs 3.x routes `*.files` entries through
   `lddtree -l`, which silently drops non-ELF payloads such as firmware
   blobs — so the config route is what actually works.
5. The final tarball is packed into the flashable image: upstream
   TF-A/U-Boot at sector 64, FAT32 media at sector 32768, label ALPINE.
   The `.img.gz` wrapper (pigz when available) happens here rather than
   through an `image_ext` hook: that mkimage dispatch (`create_image_*`)
   builds whole raw disks itself — profile_rpiimg writes an RPi-specific
   FAT layout — while this board needs U-Boot injected at fixed sectors
   after the rootfs tarball exists.

### initfs_features

Trimmed to `base mmc phy rockpi4b-plus scsi squashfs usb`, each entry
pinned to a hard requirement:

- `base` — busybox, nlplug-findfs, modprobe, overlayfs (required)
- `mmc` — `CONFIG_MMC_DW_ROCKCHIP=m`; SD/eMMC are the primary boot media
- `scsi` — `CONFIG_BLK_DEV_SD=m`; sd_mod turns USB storage into a boot
  device (usb-storage alone yields no block device)
- `squashfs` — the modloop filesystem
- `usb` — USB boot media, and it carries `kernel/fs/fat` + `kernel/fs/nls`,
  i.e. the drivers that mount the FAT32 media partition itself
- `phy` — upstream adds this for every arm target; the RK3399 USB/PCIe
  combo PHYs are modules and sit in front of possible USB boot media
- `rockpi4b-plus` — our feature file; inert during the build (the HCDs
  travel via custom_files) but keeps on-device `mkinitfs` runs including
  the Bluetooth firmware after regenerating an initramfs

Dropped versus the base profile: `ext4` (modloop provides it once booted;
rpi makes the same choice), `kms` (the display chain is built into this
kernel by design and asserted so), `nvme`/`raid`/`virtio` (no such boot
media on this board; NVMe via the M.2 slot only appears after modloop).

### modloop signing and verification

`modloop_sign=no` overrides the base profile's `yes` — there is no
mkimage switch for disabling it, only opt-in `--modloopsign`. With no
signature file next to the modloop, the initramfs skips verification by
itself, so the old `modloop_verify=no` kernel argument was removed: if
someone rebuilds with `--modloopsign`, verification engages automatically.

## Why the kernel is rebuilt

The stock Alpine kernel ships its RK3399 display, HDMI, RK808 PMIC and
serial-Bluetooth drivers as modules. On this board every one of those
drivers defers its probe forever when loaded from the modloop: the
supplier devices they depend on (RK808 MFD cells, HDMI PHY, I/O domain)
are themselves modular and never become probeable in the right order.
Symptoms were `probe of ff940000.hdmi returned -517` loops and a dead
console after both VOP binds.

Building the whole chain in makes each driver probe during the initramfs
window, where supplier ordering is deterministic. The enabled symbols and
their reasons:

| Symbol | Reason |
|---|---|
| DRM DRM_KMS_HELPER DRM_CLIENT_LIB DRM_CLIENT_SELECTION | KMS core |
| DRM_DISPLAY_DP_AUX_BUS DRM_DISPLAY_HELPER DRM_GEM_DMA_HELPER DRM_SYSFB_HELPER | display helper chain |
| DRM_ROCKCHIP DRM_DW_HDMI CEC_CORE | VOP + HDMI output |
| DRM_SIMPLEDRM | firmware framebuffer fallback |
| MFD_RK8XX MFD_RK8XX_I2C REGULATOR_RK808 COMMON_CLK_RK808 | PMIC (regulators, LPO clock for BT) |
| I2C I2C_RK3X REGMAP_I2C | PMIC bus |
| ROCKCHIP_IODOMAIN PHY_ROCKCHIP_INNO_HDMI | signal levels + HDMI PHY |
| DEVFREQ_GOV_SIMPLE_ONDEMAND | Mali GPU panfrost probes with -22 if this governor loses the coldplug race as a module |
| RFKILL SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT POWER_SEQUENCING | tri-state cap lifters, see below |
| BT BT_HCIUART BT_HCIUART_BCM | serial Bluetooth stack; HCIUART_BCM is a bool and requires its parents built-in |
| (stock) MODULE_SIG off, MODULE_COMPRESS on | left at Alpine defaults; update-kernel decompresses modules and re-runs depmod itself, and the modloop stays unsigned (see below) |

### Tri-state cap lifting

Several Kconfig dependencies have the form `depends on X || !X`. In
tri-state logic, a modular `X` evaluates both operands to `m`, capping the
dependent driver to module-only — silently reverting any `y` request
during `olddefconfig`. That is why RFKILL, SERIAL_DEV_BUS and
POWER_SEQUENCING must be built-in before `BT_HCIUART_BCM=y` sticks. A
build that only enables the leaf symbol produces a config where the whole
chain quietly reverts to `m` or disappears.

### modloop_verify=no

The rebuilt modloop carries no Alpine release signature, so OpenRC's
modloop service refuses it by default and the system boots without
/lib/modules at all. The boot args therefore always include
`modloop_verify=no`.

## Firmware delivery

Firmware reaches the image through the `rockpi4b-plus-firmware` package.
The modloop (`modules/firmware`, symlinked to /lib/firmware by OpenRC)
gets the full set: update-kernel automatically copies every
`/lib/firmware/brcm/*.hcd*` when btbcm is modular, adds regulatory.db
when cfg80211 is modular, and the profile's `modloopfw` list adds the
Wi-Fi alias names that modinfo cannot know about. The initramfs gets
only the two Bluetooth HCDs, via the package's mkinitfs feature file,
because built-in `hci_uart_bcm` probes around 4 s — before any modloop
exists. brcmfmac stays modular and loads after the modloop mount, so it
is served from there.

Naming rules discovered on this hardware:

- Wi-Fi enumerates as SDIO `02D0:A9A6` = Broadcom BCM43430 on an Ampak
  AP6212 module (despite marketing claiming AP6256). brcmfmac derives its
  firmware name from matched chip IDs and the machine compatible:
  `brcmfmac43430-sdio.radxa,rockpi4b-plus.bin/.txt` with plain-name
  fallbacks shipped alongside.
- linux-firmware keeps the real binary under `cypress/` and only symlinks
  into `brcm/`; the NVRAM canonical name is
  `brcmfmac43430-sdio.AP6212.txt`.
- Bluetooth HCD patchram files are not part of linux-firmware at all.

### Bluetooth patch findings

The controller self-identifies as `BCM43430A1 (001.002.009)`. Using the
Raspberry Pi's `BCM43430A1.hcd` (Murata-tuned) results in a deterministic
hang immediately after the ~30 KB patch download:

    hci0: BCM43430A1 'brcm/BCM43430A1.hcd' Patch
    hci0: command 0xfc18 tx timeout          # baudrate update never ACKed
    hci0: BCM: failed to write update baudrate (-110)
    hci0: BCM: Reset failed (-110)

This reproduces identically on an idle system via serdev unbind/rebind,
so it is not load-related corruption; the patch content itself disagrees
with Ampak silicon. The fix is Radxa's Ampak-authored `BCM4343A1.hcd`
installed under the board-specific name
`BCM43430A1.radxa,rockpi4b-plus.hcd`, which hci_bcm tries first. With it
the attach completes:

    hci0: BCM43438A1 26MHz AP6212A1_CL1 BT5.2 OTP-BD[Version: 1022.1049]
    hci0: BCM43430A1 (001.002.009) build 1049     # was build 0000 unpatched

`regulatory.db`/`.p7s` come from the canonical wireless-regdb repository;
the file is not served by linux-firmware.git's cgit plain endpoint.

## Boot chain

BootROM, then TF-A, then U-Boot at sector 64, then the kernel via
extlinux. Notes:

- U-Boot is built from `rock-pi-4-rk3399_defconfig`, whose stock default
  device tree file points at the Rock Pi **4A**; the build rewrites
  `CONFIG_DEFAULT_FDT_FILE` to `rockchip/rk3399-rock-pi-4b-plus.dtb` so
  `$fdtfile` resolves the board DTB that ships in `/boot/dtbs-lts`.
  Without it, board-specific nodes (Wi-Fi power sequence, Bluetooth UART
  child) would be missing.
- `uboot_install=yes` in the profile makes mkimage generate
  `extlinux/extlinux.conf` with the stock generator (`FDTDIR` plus
  `kernel_cmdline`, including the serial console) and stage the u-boot
  packages on the media, exactly like the Generic U-Boot releases.
  build.sh only asserts on the result; it writes no boot config itself.
- `modloop_verify=no` was dropped: the initramfs verifies the modloop
  only when a signature file exists beside it, and this profile builds
  an unsigned modloop. Should a future build enable `--modloopsign`,
  verification engages automatically.

## Serial console

`console=ttyS2,115200n8` plus `console=tty1` (the last console= wins for
/dev/console). 115200 was chosen over the SoC-default 1500000 because it
is survivable under log floods and works with generic USB serial adapters.
earlycon is deliberately not set in the minimal image; add
`earlycon=uart8250,mmio32,0xff1a0000,115200` to the APPEND line to see
pre-console output.

The BT UART (uart0, ff180000) has no DMA channels in the device tree, so
it always runs PIO; `failed to request DMA` at boot is expected and
harmless at HCI speeds.

## Known-benign messages

- `vop_reg_set ... not supported` and AFBC format warnings — upstream VOP2 cosmetics
- `loop: module verification failed ... tainting kernel` — expected, signing disabled
- `WARNING: clock skew detected!` — no RTC battery; resolves once NTP runs
- `FAT-fs ... utf8 is not a recommended IO charset` — cosmetic
- `rockchip-pcie ... gen1 timeout (-110)` — empty M.2 slot
- `hdmi-sound / ff88/ff8a.i2s deferred probe pending` — audio graph gap, video unaffected
- USB descriptor errors on hub port `*.3.1` (Keychron keyboard) — transient across boots
- `depmod: ERROR: fstatat(3, vmlinuz): No such file or directory` — build-time
  only. The kernel package ships `/lib/modules/<ver>/vmlinuz` as an absolute
  symlink to `/boot/vmlinuz-lts`; update-kernel runs depmod with `-b <temp
  rootfs>` but depmod resolves absolute symlinks against the *host* root,
  where that boot file does not exist. Verified in a minimal repro: depmod
  still exits 0 and writes complete `modules.dep`/`modules.alias` maps; the
  dangling entry is simply skipped. The build asserts the dependency map is
  present in the generated initramfs.

## Diagnostic cookbook

    # Rebind Wi-Fi controller (watch dmesg for "new ... SDIO card")
    echo fe310000.mmc > /sys/bus/platform/drivers/dwmmc_rockchip/unbind
    sleep 1
    echo fe310000.mmc > /sys/bus/platform/drivers/dwmmc_rockchip/bind

    # Rebind Bluetooth serdev device
    echo serial0-0 > /sys/bus/serial/drivers/hci_uart_bcm/unbind
    echo serial0-0 > /sys/bus/serial/drivers/hci_uart_bcm/bind

    # A/B test Bluetooth patches without reflashing (modloop is read-only):
    cp -a /lib/modules/firmware /lib/fw-rw
    rm /lib/fw-rw/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd   # drop Ampak
    rm /lib/firmware && ln -s /lib/fw-rw /lib/firmware      # then rebind

    # LPO clock sanity (BT needs rk808-clkout2 enabled by serial0-0)
    mount -t debugfs none /sys/kernel/debug
    grep -iE 'clkout|lpo' /sys/kernel/debug/clk/clk_summary

## Component pins

| Component | Pin |
|---|---|
| Alpine archive | alpine-uboot 3.24.1 aarch64 |
| Kernel recipe | aports 3.24-stable tip + patches/aports (linux-lts, local build, pkgrel=99 to outrank the mirror) |
| TF-A | v2.13.0 |
| U-Boot | v2026.07 |

## Historical note

Earlier builds produced suffixed variants (-debug, -builtin-drm, -quiet,
-nodrm, -nosimpledrm) selected by environment flags. All of that is gone:
the single image is the validated configuration, and the verbosity knobs
it used to expose can be recreated by editing the APPEND lines in
extlinux.conf or grub.cfg directly.

Before the aports-based pipeline, the build ran inside a dedicated
Docker image and hand-replaced kernel, initramfs and modloop inside a
downloaded `alpine-uboot` tarball (manual cpio/mksquashfs work, custom
grub.cfg, MODULE_SIG/MODULE_COMPRESS disabled). That scaffolding —
Dockerfile, `scripts/build-image.sh`, the vendored archive — was retired
in favour of the official mkimage/update-kernel flow described above.
