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

## Optional header controllers (source only)

Each `overlays/<name>.dts` changes only the existing controller's `status`
to `okay`. None is enabled automatically. These are offline Linux DTB checks,
not hardware tests. Physical pin numbers follow the
[Radxa pinout](https://docs.radxa.com/en/rock4/hardware/rock4-gpio).

| Name | Controller address | 40-pin header | Conflicts and limits |
| --- | --- | --- | --- |
| `i2c7` | `ff160000` | 3 SDA, 5 SCL | GPIO2_A7, GPIO2_B0 |
| `i2c2` | `ff120000` | 27 SDA, 28 SCL | GPIO2_A0, GPIO2_A1; check add-on board ID EEPROM wiring |
| `pwm0` | `ff420000` | 11 PWM | GPIO4_C2, VOP PWM |
| `pwm1` | `ff420010` | 13 PWM | GPIO4_C6, UART HDCP pin group |
| `spi2` | `ff1e0000` | 7 CLK, 29 MOSI, 31 MISO, 33 CS0 | Pin 7 also routes to MIPI CSI; 29/31 overlap I²C6. Do not combine with camera wiring or I²C6. |

Check your board revision and disconnect power before wiring. All listed
signals use **3.0 V logic**. Pins 3, 5, 27, 28, 29 and 31 have onboard
4.7 kΩ pull-ups to 3.0 V. Do not pull them up to 3.3 V or 5 V. Reserve all
listed pins for the selected function, not GPIO or another peripheral.
U-Boot does not detect pin conflicts. Leave UART2 console pins 8/10 and
SPI1 pins 19/21/23/24 (shared with flash) alone.

PWM needs a separate consumer to configure a waveform. SPI2 adds no slave
and creates no `/dev/spidev*` device. Describe the actual peripheral in a
separate overlay using its documented binding, chip select and clock limit.

For example, to use I²C7 only:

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
each controller's default pin groups and mux, rejects missing targets, and
compares the full tree after undoing each status change. It also checks
fixture order dependency and unchanged MMC aliases. The shell tests simulate both
controllers and failure paths. For your own overlays, run `dtc -@ -I dts -O
dtb -o first.dtbo first.dts` and `fdtoverlay -i "$base" -o check.dtb
first.dtbo second.dtbo` in the requested order before installation.

Optional: with `mkimage`, `fdtput` and a native U-Boot 2026.07 sandbox build
(`sandbox_defconfig`, old hush, hostfs and legacy script support), run
`sh test-overlay-sandbox.sh /absolute/path/to/u-boot "$base"`. This exercises
real script parsing, restricted imports, libfdt and failure handling. It
substitutes hostfs for MMC and a marker for EFI; it does not boot hardware.
