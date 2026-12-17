# Sourced after diskless discovery, before apkovl selection or package install.
# Keep the chosen repository, overlay and modloop together. Leave other block
# devices available to Linux, but not mounted as alternative boot media.
rockpi_select_media() {
    local selected dir dev rest overlay
    case "$ALPINE_REPO" in
        /media/mmcblk[01]p1/apks) selected=${ALPINE_REPO%/apks} ;;
        *) return 0 ;;
    esac
    [ -f "$ROOT$ALPINE_REPO/.boot_repository" ] &&
        [ -s "$ROOT$ALPINE_REPO/aarch64/APKINDEX.tar.gz" ] &&
        [ -s "$ROOT$selected/boot/modloop-rockpi4" ] || return 1
    while read -r dev dir rest; do
        case "$dir" in
            "$selected") ;;
            /media/*) umount "$dir" || return 1 ;;
        esac
    done < "$ROOT/proc/mounts"
    if [ -f "$ROOT/tmp/apkovls" ]; then
        while IFS= read -r overlay; do
            case "$overlay" in "$selected"/*) printf '%s\n' "$overlay" ;; esac
        done < "$ROOT/tmp/apkovls" > "$ROOT/tmp/rockpi-overlays" || return 1
        mv "$ROOT/tmp/rockpi-overlays" "$ROOT/tmp/apkovls" || return 1
    fi
    printf '%s\n' "$ALPINE_REPO" > "$repofile"
}
