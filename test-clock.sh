#!/bin/sh
set -eu
. ./clock.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sysroot=$tmp/root; rockpi_defaults=yes; have=1
boot=$sysroot/etc/runlevels/boot
stamp=$sysroot/var/lib/misc/openrc-shutdowntime
mkdir -p "$boot"
rtc_exists() { [ "$have" = 1 ]; }
rc_add() { ln -sf "/etc/init.d/$1" "$sysroot/etc/runlevels/$2/$1"; }
# Never change the test host's time.
date() {
    case "$*" in
        '-u -s @1797573712') current=1797573712 ;;
        '-u +%s') echo "$current" ;;
        *) exit 1 ;;
    esac
}
check() {
    current=$1
    rockpi_clock 1797573712 "$current"
    [ "$current" = "$2" ]
    [ "$(ls -1 "$boot")" = "$3" ]
}
check 1797573713 1797573713 swclock
[ "$(stat -c %Y "$stamp")" = 1797573713 ]
rm "$stamp" "$boot/swclock"; have=0
check 0 1797573712 swclock
[ "$(stat -c %Y "$stamp")" = 1797573712 ]
rockpi_defaults=no; have=1
rm "$stamp"; check 1358499016 1797573712 swclock
[ "$(stat -c %Y "$stamp")" = 1797573712 ]
touch -d @1800000000 "$stamp"; check 0 1797573712 swclock
[ "$(stat -c %Y "$stamp")" = 1800000000 ]
rc_add hwclock boot; check 0 1797573712 swclock
rm "$boot/swclock"; rc_add hwclock boot; rm "$stamp"
check 1800000000 1800000000 hwclock; [ ! -e "$stamp" ]
rm "$boot/hwclock"; check 0 1797573712 ''; [ ! -e "$stamp" ]
rc_add swclock boot; touch -d @1358499016 "$stamp"; check 0 1797573712 swclock
[ "$(stat -c %Y "$stamp")" = 1797573712 ]
rm "$stamp"; touch -d @100 "$tmp/target"; ln -s "$tmp/target" "$stamp"
check 0 1797573712 swclock
[ "$(stat -c %Y "$tmp/target")" = 100 ]
