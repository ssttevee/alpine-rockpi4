#!/bin/sh
# Build an init script in a disposable workspace. Fail on an upstream layout change.
set -eu
here=$(dirname "$0")
awk -v helper="$here/select-media.sh" '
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
END {if (count != 1) exit 1}
' "$1" > "$2"
sh -n "$2"
