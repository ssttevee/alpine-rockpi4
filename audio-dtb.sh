#!/bin/sh
set -eu
dtb=$1
expect() {
    [ "$(fdtget -ts "$dtb" "$1" "$2")" = "$3" ] || {
        echo "Unexpected DTB $1 $2; review audio fix" >&2
        exit 1
    }
}
expect / model 'Radxa ROCK Pi 4B+'
expect /sound compatible audio-graph-card
expect /sound label Analog
props=$(fdtget -p "$dtb" /sound)
if printf '%s\n' "$props" | grep -Exq 'widgets|routing'; then
    echo 'Upstream audio routing changed; review audio fix' >&2
    exit 1
fi
expect /spdif@ff870000 compatible rockchip,rk3399-spdif
status=$(fdtget -ts -d okay "$dtb" /spdif@ff870000 status)
if [ "$status" = disabled ]; then
    expect /sound-dit label SPDIF
    expect /spdif-dit compatible linux,spdif-dit
    for node in /sound-dit /spdif-dit; do
        fdtput -ts "$dtb" "$node" status disabled
        expect "$node" status disabled
    done
fi
fdtput -ts "$dtb" /sound widgets Headphone Headphones
fdtput -ts "$dtb" /sound routing Headphones HPOL Headphones HPOR
expect /sound widgets 'Headphone Headphones'
expect /sound routing 'Headphones HPOL Headphones HPOR'
