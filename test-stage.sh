#!/bin/sh
# Negative gates require no devices, network, APK database or signing keys.
set -eu
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/media" "$t/out"
reject() {
    if sh ./stage-kernel.sh "$@" >"$t/log" 2>&1; then exit 1; fi
    grep -q '^stage-kernel:' "$t/log" || { cat "$t/log"; exit 1; }
}
reject
reject "$t/media" "$t/out"
reject "$t/media" "$t/out" "$t/out" "$t/out"
reject "$t/media" "$t/out" "$t/out" "$t/new"
test ! -e "$t/new"
