#!/bin/sh
set -eu
base=${1:?pass the Linux ROCK Pi 4B+ dtb}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[ "$(fdtget -t s "$base" / model)" = 'Radxa ROCK Pi 4B+' ]
for name in i2c7 marker replace; do
    dtc -@ -I dts -O dtb -o "$tmp/$name.dtbo" "overlays/$name.dts"
done
bus=/i2c@ff160000
pins=/pinctrl/i2c7/i2c7-xfer
[ "$(fdtget -ts "$base" "$bus" status)" = disabled ]
bus_pins=$(fdtget -tx "$base" "$bus" pinctrl-0)
pin_group=$(fdtget -tx "$base" "$pins" phandle)
[ -n "$bus_pins" ]
[ -n "$pin_group" ]
[ "$bus_pins" = "$pin_group" ]
fdtoverlay -i "$base" -o "$tmp/i2c.dtb" "$tmp/i2c7.dtbo"
[ "$(fdtget -ts "$tmp/i2c.dtb" "$bus" status)" = okay ]
fdtput -ts "$tmp/i2c.dtb" "$bus" status disabled
dtc -q -I dtb -O dts "$base" > "$tmp/base.dts"
dtc -q -I dtb -O dts "$tmp/i2c.dtb" > "$tmp/restored.dts"
diff -u "$tmp/base.dts" "$tmp/restored.dts"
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