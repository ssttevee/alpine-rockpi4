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
mkdir "$t/media/aarch64" "$t/out/aarch64" "$t/bin"
touch "$t/media/.boot_repository"
for d in media out; do echo invalid > "$t/$d/aarch64/APKINDEX.tar.gz"; done
# Reach the extractor gate even in root-run containers. A PATH shadow must
# neither replace GNU cpio nor rescue an incompatible /usr/bin/cpio.
printf '#!/bin/sh\necho 1000\n' > "$t/bin/id"
printf '#!/bin/sh\ntouch "%s/shadow-used"\nexit 1\n' "$t" > "$t/bin/cpio"
chmod +x "$t/bin/id" "$t/bin/cpio"
unset TMPDIR
PATH="$t/bin:$PATH" reject "$t/media" "$t/out" "$t/out" "$t/new"
if /usr/bin/cpio --version 2>/dev/null | grep -q '^cpio (GNU cpio) '; then
    expected='set TMPDIR'
else
    expected='GNU cpio'
fi
grep -F "$expected" "$t/log" || { cat "$t/log"; exit 1; }
test ! -e "$t/shadow-used"
# A bare cpio dependency also accepts the unversioned virtual provider.
srcdir=$t
. ./tools/APKBUILD
set -- $depends
case " $* " in
    *' cpio>=2.15 '*) ;;
    *) echo 'missing versioned GNU cpio dependency' >&2; exit 1;;
esac
test ! -e "$t/new"
