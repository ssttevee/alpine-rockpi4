#!/bin/sh
set -eu
base=${1:?pass the Linux ROCK Pi 4B+ dtb}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[ "$(fdtget -t s "$base" / model)" = 'Radxa ROCK Pi 4B+' ]
for name in marker replace; do
    dtc -@ -I dts -O dtb -o "$tmp/$name.dtbo" "overlays/$name.dts"
done
if fdtoverlay -i "$base" -o "$tmp/invalid.dtb" "$tmp/replace.dtbo" 2>"$tmp/error"; then
    echo 'dependent overlay worked without its target' >&2
    exit 1
fi
grep -q FDT_ERR_NOTFOUND "$tmp/error"
fdtoverlay -i "$base" -o "$tmp/result.dtb" "$tmp/marker.dtbo" "$tmp/replace.dtbo"
[ "$(fdtget -t s "$tmp/result.dtb" /rockpi4-overlay-test marker)" = second ]
for alias in mmc0 mmc1; do
    before=$(fdtget -t s "$base" /aliases "$alias")
    [ "$(fdtget -t s "$tmp/result.dtb" /aliases "$alias")" = "$before" ]
done