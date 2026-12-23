# Explicit paths relative to the modloop root. No drivers are removed.
legacy_firmware() {
    printf '%s\n' modules/firmware/adaptec/starfire_rx.bin.zst \
        modules/firmware/adaptec/starfire_tx.bin.zst \
        modules/firmware/edgeport/boot.fw.zst modules/firmware/edgeport/boot2.fw.zst \
        modules/firmware/edgeport/down.fw.zst modules/firmware/edgeport/down2.fw.zst \
        modules/firmware/edgeport/down3.bin.zst \
        modules/firmware/ti_3410.fw.zst modules/firmware/ti_5052.fw.zst \
        modules/firmware/whiteheat.fw.zst modules/firmware/whiteheat_loader.fw.zst
    # Editable NVRAM texts with uncertain object-code-only redistribution terms.
    # Keep AP6212, the ROCK Pi aliases and all other brcmfmac assets.
    printf '%s\n' modules/firmware/brcm/brcmfmac43430-sdio.raspberrypi,0-compute-module.txt.zst \
        modules/firmware/brcm/brcmfmac43430-sdio.raspberrypi,model-zero-2-w.txt.zst \
        modules/firmware/brcm/brcmfmac43430b0-sdio.raspberrypi,model-zero-2-w.txt.zst \
        modules/firmware/brcm/brcmfmac43430b0-sdio.raspberrypi,model-zero-3-w.txt.zst \
        modules/firmware/brcm/brcmfmac43436-sdio.nolpo.txt.zst \
        modules/firmware/brcm/brcmfmac43436-sdio.raspberrypi,model-zero-2-w.txt.zst \
        modules/firmware/brcm/brcmfmac43436s-sdio.nolpo.txt.zst \
        modules/firmware/brcm/brcmfmac43436s-sdio.raspberrypi,0-compute-module.txt.zst \
        modules/firmware/brcm/brcmfmac43436s-sdio.raspberrypi,model-zero-2-w.txt.zst \
        modules/firmware/brcm/brcmfmac43456-sdio.raspberrypi,4-compute-module.txt.zst \
        modules/firmware/brcm/brcmfmac43456-sdio.raspberrypi,400.txt.zst \
        modules/firmware/brcm/brcmfmac43456-sdio.txt.zst
}

prepare_distribution() {
    case ${ROCKPI_FIRMWARE_PROFILE:-distribution} in
        full) ;;
        distribution)
            legacy_firmware > "$1/firmware.exclude" || return 1
            chmod 644 "$1/firmware.exclude" || return 1
            export MKSQUASHFS_OPTS="$MKSQUASHFS_OPTS -ef $1/firmware.exclude";;
        *) echo 'Unknown firmware profile' >&2; return 1;;
    esac
}

verify_distribution() (
    [ "${ROCKPI_FIRMWARE_PROFILE:-distribution}" = distribution ] || exit 0
    for path in $(legacy_firmware); do
        stem=${path%.zst}
        for suffix in '' .xz .zst .gz; do
            f=$stem$suffix
            if grep -Fxq "squashfs-root/$f" list || [ -e "unpack/lib/${f#modules/}" ] || [ -L "unpack/lib/${f#modules/}" ]; then
                echo "Excluded firmware found: $f" >&2; exit 1
            fi
        done
    done
    for driver in starfire io_edgeport io_ti ti_usb_3410_5052 whiteheat brcmfmac; do
        grep -Eq "/$driver[.]ko([.](gz|xz|zst))?$" list || { echo "Missing driver $driver" >&2; exit 1; }
    done
)
