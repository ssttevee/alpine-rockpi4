# The RK808 is present even without a backup battery. Do not infer a
# service preference from the presence of rtc0 or the time it reports.
rockpi_clock() {
    local floor=$1 now=$2 boot=$sysroot/etc/runlevels/boot saved
    local stamp=$sysroot/var/lib/misc/openrc-shutdowntime
    # OpenRC caches dependencies before either clock service runs.
    if [ "$now" -lt "$floor" ]; then
        date -u -s "@$floor" >/dev/null && [ "$(date -u +%s)" -ge "$floor" ] ||
            echo 'Unable to advance the early system clock' >&2
    else
        floor=$now
    fi
    if [ "${rockpi_defaults:-}" = yes ]; then
        [ -L "$boot/hwclock" ] || rc_add swclock boot
    fi
    # Runlevel symlinks can still be dangling before apk installs OpenRC.
    [ -L "$boot/swclock" ] || return 0
    if [ -L "$boot/hwclock" ]; then
        # Older images could save both. Repair the RAM root, not the archive.
        rm "$boot/hwclock" || return 1
    fi
    # Never follow a restored symlink when seeding the default reference.
    [ ! -L "$sysroot/var" ] && [ ! -L "$sysroot/var/lib" ] &&
        [ ! -L "${stamp%/*}" ] && [ ! -L "$stamp" ] || return 0
    if [ -e "$stamp" ]; then
        [ -f "$stamp" ] || return 0
        saved=$(stat -c %Y "$stamp") || return 1
        [ "$saved" -lt "$floor" ] || return 0
    fi
    mkdir -p "${stamp%/*}" && touch -d "@$floor" "$stamp" ||
        echo 'Unable to seed diskless clock; using OpenRC fallback' >&2
}
