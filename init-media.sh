#!/bin/sh
# Build an init script in a disposable workspace. Fail on an upstream layout change.
set -eu
here=$(dirname "$0")
awk -v helper="$here/select-media.sh" -v clock="$here/clock.sh" -v floor="$(date -u +%s)" '
/^\trc_add firstboot default$/ { print "\trockpi_defaults=yes"; defaults++ }
/^if rtc_exists \|\| \[ "\$\(uname -m\)" = "s390x" \]; then$/ {
    if (++clocks != 1 || floor !~ /^[0-9]+$/) exit 1
    if (getline <= 0 || $0 != "\trc_add hwclock boot") exit 1
    if (getline <= 0 || $0 != "else") exit 1
    if (getline <= 0 || $0 != "\trc_add swclock boot") exit 1
    if (getline <= 0 || $0 != "fi") exit 1
    while ((getline line < clock) > 0) { print line; clocklines++ }
    close(clock)
    print "rockpi_clock " floor " \"$(date -u +%s)\""
    next
}
/^# Setup network interfaces$/ {
    if (++count != 1 || previous != "eend $?") exit 1
    while ((getline line < helper) > 0) { print line; lines++ }
    if (!lines) exit 1
    close(helper)
    print "if ! rockpi_select_media; then"
    print "    echo \"Cannot isolate selected ROCK Pi medium: $ALPINE_REPO\" >&2"
    print "    while :; do recovery_shell; done"
    print "fi"
}
NF {previous=$0}
{print}
END {if (count != 1 || defaults != 1 || clocks != 1 || !clocklines) exit 1}
' "$1" > "$2"
sh -n "$2"
