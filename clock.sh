# Only seed a fresh diskless root. Preserve Alpine's policy for user overlays.
rockpi_clock() {
    local floor=$1 now=$2 stamp=$sysroot/var/lib/misc/openrc-shutdowntime
    if rtc_exists && { [ -f "${ovl:-}" ] || [ "$now" -ge "$floor" ]; }; then
        rc_add hwclock boot
    else
        if [ ! -f "${ovl:-}" ] && [ ! -e "$stamp" ]; then
            mkdir -p "${stamp%/*}" && touch -d "@$floor" "$stamp" ||
                echo 'Unable to seed diskless clock; using OpenRC fallback' >&2
        fi
        rc_add swclock boot
    fi
}
