#!/bin/sh
# Run with the unmodified Linux ROCK Pi 4B+ DTB as the argument.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dtb=$work/media.dtb
fix() { sh "$(dirname "$0")/audio-dtb.sh" "$dtb"; }
reject() {
    cp "$dtb" "$work/before"
    if fix; then echo "Unexpectedly accepted $1" >&2; exit 1; fi
    cmp "$work/before" "$dtb"
}
cp "$1" "$dtb"
fdtput -ts "$dtb" / model 'Different board'
reject model
for prop in routing widgets; do
    cp "$1" "$dtb"
    fdtput -ts "$dtb" /sound "$prop" Upstream Value
    reject "$prop"
done
for status in disabled okay absent; do
    cp "$1" "$dtb"
    case $status in
        absent) fdtput -d "$dtb" /spdif@ff870000 status ;;
        *) fdtput -ts "$dtb" /spdif@ff870000 status "$status" ;;
    esac
    dtc -q -I dtb -O dts "$dtb" > "$work/source"
    fix
    [ "$(fdtget -ts "$dtb" /sound widgets)" = 'Headphone Headphones' ]
    [ "$(fdtget -ts "$dtb" /sound routing)" = 'Headphones HPOL Headphones HPOR' ]
    # Undo only the expected additions and compare the entire tree.
    fdtput -d "$dtb" /sound widgets routing
    if [ "$status" = disabled ]; then
        for node in /sound-dit /spdif-dit; do
            [ "$(fdtget -ts "$dtb" "$node" status)" = disabled ]
            fdtput -d "$dtb" "$node" status
        done
    fi
    dtc -q -I dtb -O dts "$dtb" > "$work/restored"
    diff -u "$work/source" "$work/restored"
done
