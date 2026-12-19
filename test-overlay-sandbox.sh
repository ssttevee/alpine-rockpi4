#!/bin/sh
# Optional integration check with native U-Boot sandbox (old hush).
set -eu
sandbox=${1:?pass absolute path to the sandbox u-boot binary}
base=${2:?pass the Linux ROCK Pi 4B+ dtb}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. ./mkimg.rockpi4bplus.sh
rockpi_boot_config
DESTDIR=$work
install_rockpi_config
mkdir -p "$work/${rockpi_dtb%/*}"
cp "$base" "$work/$rockpi_dtb"
for name in marker replace; do
    dtc -@ -I dts -O dtb -o "$work/boot/overlays/$name.dtbo" "overlays/$name.dts"
done
printf ram > "$work/boot/initramfs-rockpi4"
printf kernel > "$work/boot/vmlinuz-rockpi4"
# Keep the parser, imports, FDT operations and error handling real; replace
# only the backing storage and EFI endpoint. Use sandbox DRAM offsets.
render_rockpi_boot boot.cmd | sed -e 's|mmc ${devnum}:1|hostfs -|g' -e 's| /boot/| boot/|g' \
    -e 's|bootefi |echo HANDOFF |' > "$work/run.cmd"
mkimage -A arm64 -O linux -T script -C none -n rockpi4 -d "$work/run.cmd" "$work/run.scr" >/dev/null
run() (
    cd "$work"
    "$sandbox" -c 'setenv devtype mmc; setenv devnum 1; setenv distro_bootpart 1; setenv overlays stale; setenv fdt_addr_r 1000000; setenv fdtoverlay_addr_r 1100000; setenv ramdisk_addr_r 1180000; setenv kernel_addr_r 2000000; load hostfs - 800000 run.scr; source 800000; echo FINISHED; printenv bootargs; fdt print /rockpi4-overlay-test' > log 2>&1 || :
    grep -q FINISHED log || { cat log; exit 1; }
    if [ "$1" = boot ]; then
        grep -q 'HANDOFF 2000000 1180000:3 1000000' log && grep -q 'alpine_repo=/media/mmcblk1p1/apks' log || { cat log; exit 1; }
    elif grep -q HANDOFF log; then
        cat log; exit 1
    fi
)
run boot
truncate -s 4097 "$work/boot/rockpi4.txt"
run stop
rm "$work/boot/rockpi4.txt"
run boot
printf 'devnum=0\r\nbootargs=bad\r\nfdt_addr_r=0\r\noverlays=marker replace\r\n' > "$work/boot/rockpi4.txt"
run boot
grep -q 'marker = "second"' "$work/log" || { cat "$work/log"; exit 1; }
cp "$work/boot/overlays/replace.dtbo" "$work/boot/escape.dtbo"
cp "$work/boot/overlays/replace.dtbo" "$work/boot/overlays/bad.dtbo"
truncate -s 64 "$work/boot/overlays/bad.dtbo"
cp "$work/boot/overlays/replace.dtbo" "$work/boot/overlays/absent.dtbo"
fdtput -t s "$work/boot/overlays/absent.dtbo" /fragment@0 target-path /nonexistent-target
cp "$work/boot/overlays/marker.dtbo" "$work/boot/overlays/!.dtbo"
for list in '!' 'marker missing' 'marker ../escape' 'replace' 'marker bad' 'marker absent'; do
    printf 'overlays=%s\n' "$list" > "$work/boot/rockpi4.txt"
    run stop
done
grep -q FDT_ERR_NOTFOUND "$work/log" || { cat "$work/log"; exit 1; }
