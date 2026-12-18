# Only seed a fresh diskless root. Preserve Alpine's policy for user overlays.
rockpi_clock() {
    local floor=$1 now=$2 stamp=$sysroot/var/lib/misc/openrc-shutdowntime
    if rtc_exists && { [ -f "${ovl:-}" ] || [ "$now" -ge "$floor" ]; }; then
        rc_add hwclock boot
    else
        if [ ! -f "${ovl:-}" ] && [ ! -e "$stamp" ]; then
            # OpenRC builds its service cache before swclock starts. BusyBox
            # date can exit zero on failure, so read the clock back too.
            if [ "$now" -lt "$floor" ]; then
                date -u -s "@$floor" >/dev/null && [ "$(date -u +%s)" -ge "$floor" ] ||
                    echo 'Unable to advance the early system clock' >&2
            else
                floor=$now
            fi
            mkdir -p "${stamp%/*}" && touch -d "@$floor" "$stamp" ||
                echo 'Unable to seed diskless clock; using OpenRC fallback' >&2
        fi
        rc_add swclock boot
    fi
}
