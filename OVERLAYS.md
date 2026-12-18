# Optional ROCK Pi 4B+ boot overlays

On partition 1 of the **selected boot medium**, edit `/boot/rockpi4.txt`.
The image supplies a commented template and no active overlays. Removing the
file or leaving it commented uses the image's base DTB, console arguments,
initramfs and repository. No U-Boot script rebuild or `saveenv` is needed.

For example, if you supply `/boot/overlays/first.dtbo` and
`/boot/overlays/second.dtbo`, the entire active configuration is:

```text
overlays=first second
```

Use one assignment, space-separated ASCII letters, digits, `_` and `-` in
file stems, no extension, paths, quotes, tabs or inline comments. Start comments
on separate lines with `#`. Use plain text with LF or CRLF. Only `overlays`
is imported; other keys cannot select a device, change addresses or append
kernel arguments. This uses U-Boot's environment parser, not a strict schema:
unknown keys, including misspellings, can be silently ignored. A failed file
existence probe is indistinguishable from absent configuration.

Overlays apply in order. A detected read, import, size, name, FDT preparation
or application error stops the script before EFI handoff, even after earlier
successes. **To recover**, remove or comment out the assignment on the chosen
medium and reboot from reset. Do not reuse a partially modified in-memory DTB.

Use only trusted media and overlays. Neither this file nor the DTBOs are
signed. A valid overlay can still alter boot-critical nodes, aliases, clocks,
regulators or pins. Do not change storage aliases or enable unverified pins.
Successful application is not proof of electrical safety, driver support or
compatibility across kernel updates. This is unrelated to Alpine's apkovl.

## Optional I²C7 example (source only)

The [Radxa pinout](https://docs.radxa.com/en/rock4/hardware/rock4-gpio)
assigns header pin 3 to SDA and 5 to SCL. Both use 3.0 V logic with onboard
4.7 kΩ pull-ups. Check your board revision, disconnect power before wiring,
and do not connect pull-ups to 3.3 V or 5 V. Do not enable this if either
pin is already in use. This example has been checked against the Linux DTB,
not electrically validated with a peripheral.

```sh
dtc -@ -I dts -O dtb -o i2c7.dtbo overlays/i2c7.dts
```

Copy `i2c7.dtbo` to `/boot/overlays/` on the FAT partition and set
`overlays=i2c7` in `/boot/rockpi4.txt`. The overlay only enables the existing
controller and uses its original pin configuration. For userspace access,
load `i2c-dev` and identify the adapter by its `ff160000` device path under
`/sys/bus/i2c/devices/`; do not assume its Linux bus number.

## Installation cards

Editing the FAT partition changes the raw image hash. Even after restoring
the original text and deleting test overlays, filesystem metadata can differ.
Use a freshly written, verified image for `install-emmc.sh`; never substitute
the modified card's hash for the trusted build checksum.

## Limits and offline checks

The board's U-Boot 2026.07 uses old hush, `env import -t -r` with a variable
list, `test =~` with `CONFIG_REGEX`, hexadecimal `itest`, `fdt move`, `fdt
header get` and `fdt apply` (`CONFIG_OF_LIBFDT_OVERLAY`). `setexpr` is not
required. `fdt move` grows the working Linux tree in place and propagates
libfdt failures, unlike this version's `fdt resize`. The script assumes the
packaged loader's address layout, not arbitrary third-party firmware:

- `fdt_addr_r=0x12000000`: 512 KiB working tree including all additions.
- `fdtoverlay_addr_r=0x12100000`: reuse for config (max 4 KiB) and each
  DTBO (max 256 KiB). Reads request one extra byte to detect overflow;
  each DTBO must match its header's total size. `ramdisk_addr_r=0x12180000`.
- The initramfs size is saved before scratch loads. The kernel loads last.

The tested Linux DTB has no `/__symbols__`. Use explicit `target-path` and
avoid references to external labels. Check against the **exact Linux DTB**,
not U-Boot's control tree. From the project root, with stock dtc tools:

```sh
base=/path/to/boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb
sh test-overlay-dtb.sh "$base"
sh test-media.sh
sh test-overlays.sh
```

`overlays/marker.dts` adds only a test node, and `overlays/replace.dts`
changes its marker. Neither fixture ships on the image. The DTB test checks
order dependency and unchanged MMC aliases. The shell tests simulate both
controllers and failure paths. For your own overlays, run `dtc -@ -I dts -O
dtb -o first.dtbo first.dts` and `fdtoverlay -i "$base" -o check.dtb
first.dtbo second.dtbo` in the requested order before installation.

Optional: with `mkimage`, `fdtput` and a native U-Boot 2026.07 sandbox build
(`sandbox_defconfig`, old hush, hostfs and legacy script support), run
`sh test-overlay-sandbox.sh /absolute/path/to/u-boot "$base"`. This exercises
real script parsing, restricted imports, libfdt and failure handling. It
substitutes hostfs for MMC and a marker for EFI; it does not boot hardware.
