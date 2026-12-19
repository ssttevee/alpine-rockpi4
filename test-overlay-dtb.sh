#!/bin/sh
set -eu
base=${1:?pass the Linux ROCK Pi 4B+ dtb}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[ "$(fdtget -t s "$base" / model)" = 'Radxa ROCK Pi 4B+' ]
dtc -q -I dtb -O dts "$base" > "$tmp/base.dts"

# Compare bank, offset and mux in each tuple; config phandles vary by kernel.
check_controller() {
    name=$1 node=$2
    shift 2
    echo "Checking $name ($node)"
    [ "$(fdtget -ts "$base" "$node" status)" = disabled ]
    [ "$(fdtget -ts "$base" "$node" pinctrl-names)" = default ]
    handles=
    while [ "$#" -gt 0 ]; do
        group=/pinctrl/$name/$name-$1
        handle=$(fdtget -tu "$base" "$group" phandle)
        handles="${handles:+$handles }$handle"
        cells=$(fdtget -tu "$base" "$group" rockchip,pins)
        route=$(printf '%s\n' "$cells" | awk '{
            if (NF % 4) exit 1
            for (i=1; i<=NF; i+=4) printf "%s%d %d %d", i==1 ? "" : " ", $i, $(i+1), $(i+2)
        }')
        [ "$route" = "$2" ]
        shift 2
    done
    [ "$(fdtget -tu "$base" "$node" pinctrl-0)" = "$handles" ]
    dtc -@ -I dts -O dtb -o "$tmp/$name.dtbo" "overlays/$name.dts"
    fdtoverlay -i "$base" -o "$tmp/check.dtb" "$tmp/$name.dtbo"
    [ "$(fdtget -ts "$tmp/check.dtb" "$node" status)" = okay ]
    fdtput -ts "$tmp/check.dtb" "$node" status disabled
    dtc -q -I dtb -O dts "$tmp/check.dtb" > "$tmp/restored.dts"
    diff -u "$tmp/base.dts" "$tmp/restored.dts"

    cp "$base" "$tmp/missing.dtb"
    fdtput -r "$tmp/missing.dtb" "$node"
    if fdtoverlay -i "$tmp/missing.dtb" -o "$tmp/invalid.dtb" "$tmp/$name.dtbo" 2>"$tmp/error"; then
        echo "$name applied without its controller" >&2
        exit 1
    fi
    grep -q FDT_ERR_NOTFOUND "$tmp/error"
}

check_controller i2c7 /i2c@ff160000 xfer '2 8 2 2 7 2'
check_controller i2c2 /i2c@ff120000 xfer '2 1 2 2 0 2'
check_controller pwm0 /pwm@ff420000 pin '4 18 1'
check_controller pwm1 /pwm@ff420010 pin '4 22 1'
[ "$(fdtget -ts "$base" /i2c@ff150000 status)" = disabled ] # I2C6 shares SPI2 pins
check_controller spi2 /spi@ff1e0000 clk '2 11 1' tx '2 10 1' rx '2 9 1' cs0 '2 12 1'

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