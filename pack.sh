#!/bin/sh
set -eu
name=$1
pub=$2
. /project/mkimg.rockpi4bplus.sh
rockpi_boot_config
loader=u-boot/rock-pi-4-rk3399/u-boot-rockchip.bin
mod=boot/modloop-rockpi4
init=boot/initramfs-rockpi4
files=".alpine-release apks/.boot_repository apks/aarch64/APKINDEX.tar.gz
    boot/vmlinuz-rockpi4 $init $mod $rockpi_dtb $loader boot.scr boot/rockpi4.scr boot/rockpi4.txt"
# Read only the three named members from the verified, staged APK.
licenses=licenses/rockpi4b-plus-firmware
mkdir -p "media/$licenses"
for leaf in NOTICE LICENSE.rockchip LICENSE.rkwifibt; do
    tar --ignore-zeros -xOzf repo/aarch64/rockpi4b-plus-firmware-*.apk "usr/share/$licenses/$leaf" > "media/$licenses/$leaf"
    test -s "media/$licenses/$leaf"
    files="$files $licenses/$leaf"
done
(cd "media/$licenses" && sha256sum -c - <<'END'
2aad9af50e92c097c73848f457ed46ba38a52467b03b2ecd7bcbcb81db581ebe  LICENSE.rockchip
ec1dabfa95bf2e8f0de4311a9ceacfd841c45a772bf7eab3aa4c121284616df2  LICENSE.rkwifibt
END
)
cat "media/$licenses/NOTICE" "media/$licenses/LICENSE.rockchip" "media/$licenses/LICENSE.rkwifibt" > "$name.THIRD-PARTY-NOTICES.txt"
for f in $files; do test -f "media/$f" || { echo "Missing $f" >&2; exit 1; }; done
set -- media/boot/config-*-rockpi4
test "$#" = 1 && test -s "$1" || exit 1
release=${1#media/boot/config-}
for opt in DRM DRM_KMS_HELPER DRM_CLIENT_LIB DRM_CLIENT_SELECTION DRM_DISPLAY_DP_AUX_BUS \
    DRM_DISPLAY_HELPER DRM_GEM_DMA_HELPER DRM_SYSFB_HELPER DRM_SIMPLEDRM DRM_ROCKCHIP \
    DRM_DW_HDMI CEC_CORE MFD_RK8XX MFD_RK8XX_I2C REGULATOR_RK808 COMMON_CLK_RK808 \
    I2C I2C_RK3X REGMAP_I2C ROCKCHIP_IODOMAIN PHY_ROCKCHIP_INNO_HDMI \
    DEVFREQ_GOV_SIMPLE_ONDEMAND RFKILL SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT \
    POWER_SEQUENCING BT BT_HCIUART BT_HCIUART_BCM FW_LOADER_COMPRESS_ZSTD; do
    grep -Fxq "CONFIG_$opt=y" "$1" || { echo "Missing $opt" >&2; exit 1; }
done
cmp media/boot.scr media/boot/rockpi4.scr
grep -aFq " /$rockpi_dtb &&" media/boot.scr
grep -aFq 'console=tty1 console=ttyS2,1500000n8 ' media/boot.scr
grep -aFq 'baudrate=1500000' "media/$loader"
grep -aFq '/boot/rockpi4.scr' "media/$loader"
grep -aFq 'bootefi ${kernel_addr_r}' media/boot.scr
grep -aFq 'alpine_repo=/media/mmcblk${devnum}p1/apks' media/boot.scr
mkdir unpack
case $(od -An -tx1 -N4 "media/$init" | tr -d ' ') in
    28b52ffd) zstd -dc "media/$init" > init.cpio ;;
    *) gzip -dc "media/$init" > init.cpio ;;
esac
(cd unpack && cpio -id --quiet --no-absolute-filenames < ../init.cpio)
grep -Fq 'if ! rockpi_select_media; then' unpack/init
key=${pub##*/}
cmp "$pub" "unpack/etc/apk/keys/$key"
test -s "unpack/lib/modules/$release/modules.dep"
test -s "unpack/lib/modules/$release/kernel/drivers/dma/pl330.ko"
test -s "unpack/lib/modules/$release/kernel/drivers/rtc/rtc-rk808.ko"
grep -Eq '^rockpi_clock [0-9]+ ' unpack/init
bt=firmware/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd
echo "e405bd94103430107f60083f71de4b8c1e2ac3fc54ecd7935f128bc22534aa60  unpack/lib/$bt" | sha256sum -c -
unsquashfs -cat "media/$mod" "modules/$bt" > modloop.hcd
cmp "unpack/lib/$bt" modloop.hcd
openssl dgst -sha1 -verify "$pub" -signature "unpack/var/cache/misc/modloop-rockpi4.SIGN.RSA.$key" "media/$mod"
verify_rockpi_firmware "media/$mod" "$release"
unsquashfs -l "media/$mod" > list
. /project/distribution.sh
verify_distribution
for entry in "$release/modules.dep" "$release/kernel/sound/soc/codecs/snd-soc-es8316.ko" \
    "$release/kernel/sound/soc/generic/snd-soc-audio-graph-card.ko" firmware/regulatory.db \
    firmware/brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.bin.zst \
    firmware/brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.txt.zst; do
    grep -Fxq "squashfs-root/modules/$entry" list || { echo "Missing $entry" >&2; exit 1; }
done
apk --no-network --keys-dir "$PWD/unpack/etc/apk/keys" --repositories-file /dev/null \
    --arch aarch64 -X "$PWD/media/apks" search -x alpine-release > version
awk -v want="alpine-release-$ALPINE_VERSION-r" '
    NR == 1 && index($0, want) == 1 && substr($0, length(want)+1) ~ /^[0-9]+$/ { ok=1 }
    END { exit !(NR == 1 && ok) }' version || {
    echo "Media alpine-release does not match userspace $ALPINE_VERSION" >&2; exit 1
}
sh /project/audio-dtb.sh "media/$rockpi_dtb"
image=$PWD/$name.img
start=32768
truncate -s 1024M "$image"
printf 'label: dos\nunit: sectors\n\nstart=%s, type=c, bootable\n' "$start" | sfdisk "$image" >/dev/null
size=$(stat -c %s "media/$loader")
[ "$size" -gt 0 ] && [ "$size" -le "$(( (start - 64) * 512 ))" ] || exit 1
dd if="media/$loader" of="$image" bs=512 seek=64 conv=notrunc status=none
fat=$image@@$((start * 512))
mformat -i "$fat" -F -v ALPINE ::
mcopy -s -i "$fat" media/* ::
mcopy -o -i "$fat" media/.alpine-release ::
mcopy -o -i "$fat" media/apks/.boot_repository ::/apks/
cmp -n "$size" "media/$loader" "$image" 0 32768
for f in $files; do
    mcopy -o -i "$fat" "::/$f" checkfile
    cmp "media/$f" checkfile
done
pigz -n -9 -p 6 -c "$image" > "$name.img.gz"
sh /project/run-in-container.sh --check-aports
python3 /project/manifest.py "$name.img" "$ALPINE_VERSION" "$ROCKPI_APORTS_COMMIT" "${IMAGE_SOURCE:-unknown}" "$rockpi_dtb" > "$name.manifest.json"
sha256sum "$name.img.gz" > "$name.img.gz.sha256"
sha256sum "$name.img" > "$name.img.sha256"
set -- "$name.img.gz" "$name.img.gz.sha256" "$name.img.sha256" "$name.THIRD-PARTY-NOTICES.txt" "$name.manifest.json"
chown "$OUTPUT_OWNER" "$@"
mv "$@" /output/
(cd /output && sha256sum -c "$name.img.gz.sha256")
