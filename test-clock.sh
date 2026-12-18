#!/bin/sh
set -eu
. ./clock.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sysroot=$tmp/root; ovl=; have=0
rtc_exists() { [ "$have" = 1 ]; }
rc_add() { service=$1; }
date() {
    case "$*" in
        '-u -s @1797573712') changed=yes; current=1797573712 ;;
        '-u +%s') echo "$current" ;;
        *) exit 1 ;;
    esac
}
check() {
    service=; changed=no; current=$1
    rockpi_clock 1797573712 "$1"
    [ "$service" = "$2" ] && [ "$changed" = "${3:-no}" ] || exit 1
}
stamp=$sysroot/var/lib/misc/openrc-shutdowntime
check 1358499016 swclock yes
[ "$(stat -c %Y "$stamp")" = 1797573712 ]
rm "$stamp"; have=1
check 1797573712 hwclock; [ ! -e "$stamp" ]
check 1797573713 hwclock
check 1358499016 swclock yes
[ "$(stat -c %Y "$stamp")" = 1797573712 ]
touch -d @1800000000 "$stamp"; check 0 swclock
[ "$(stat -c %Y "$stamp")" = 1800000000 ]
ovl=$tmp/overlay; touch "$ovl"; check 0 hwclock
[ "$(stat -c %Y "$stamp")" = 1800000000 ]
