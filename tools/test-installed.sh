#!/bin/sh
# Inside test.sh's disposable Alpine container only.
set -eu
[ "${1:-}" = --disposable-container ] || { echo 'Run sh tools/test.sh instead' >&2; exit 2; }
apk info -e rockpi4-tools || { echo 'rockpi4-tools not installed' >&2; exit 1; }
lib=/usr/libexec/rockpi4-tools
files='stage-kernel.sh init-media.sh clock.sh select-media.sh mkimg.rockpi4bplus.sh audio-dtb.sh'
{
    for file in $files; do
        cmp "$file" "$lib/$file" || exit 1
        echo "${lib#/}/$file"
    done
    echo usr/bin/rockpi-info
    echo usr/bin/rockpi-update-kernel
    echo usr/share/licenses/rockpi4-tools/LICENSE
} > /tmp/expected
sort /tmp/expected > /tmp/sorted
apk info -L rockpi4-tools | awk 'NR > 1 && NF' | sort > /tmp/actual
diff -u /tmp/sorted /tmp/actual
rockpi-info > /tmp/info
grep -Fx "Alpine: $(cat /etc/alpine-release)" /tmp/info
grep -Fx "Kernel: $(uname -r)" /tmp/info
grep '^Model: ' /tmp/info
rockpi-update-kernel --help | grep 'stage'
reject() {
    expected=$1; shift
    if "$@" > /tmp/log 2>&1; then echo "unexpected success: $*" >&2; exit 1; fi
    grep -F "$expected" /tmp/log || { cat /tmp/log; exit 1; }
    test ! -e /tmp/new
}
reject 'usage:' rockpi-update-kernel install /boot /repo /keys /tmp/new
reject 'absolute paths required' rockpi-update-kernel stage relative /repo /keys /tmp/new
reject 'output already exists' rockpi-update-kernel stage /boot /repo /keys /tmp
reject 'missing boot repository' rockpi-update-kernel stage /boot /repo /keys /tmp/new
mkdir -p /copy/aarch64 /repo/aarch64 /keys
touch /copy/.boot_repository
for d in /copy /repo; do echo invalid > "$d/aarch64/APKINDEX.tar.gz"; done
cmd='rockpi-update-kernel stage /copy /repo /keys /tmp/new'
reject 'use an unprivileged builder' $cmd
reject 'set TMPDIR' su builder -c "unset TMPDIR; $cmd"
reject 'use disk-backed Unix scratch' su builder -c "TMPDIR=/dev/shm $cmd"
mkdir -m 700 /home/builder/scratch
chown builder /home/builder/scratch
cp /home/builder/.config/abuild/*.rsa.pub /keys/
if su builder -c "TMPDIR=/home/builder/scratch $cmd" > /tmp/log 2>&1; then exit 1; fi
grep -F '/repo/aarch64/APKINDEX.tar.gz' /tmp/log || { cat /tmp/log; exit 1; }
test ! -e /tmp/new
test -z "$(ls -A /home/builder/scratch)"
sh "$lib/init-media.sh" /usr/share/mkinitfs/initramfs-init /tmp/init
sh -n /tmp/init
for tool in update-kernel mkinitfs mksquashfs unsquashfs abuild-keygen fdtput fdtget cpio openssl zstd fakeroot; do command -v "$tool"; done
echo 'Installed rockpi4-tools checks passed'
