#!/bin/sh
# Run in disposable Alpine. Never invoke a real USB tool.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
script=$PWD/flash-emmc.sh
cd "$work"
export PATH="$work:$PATH"
cat > rkdeveloptool <<'EOF'
#!/bin/sh
set -eu
echo "$1" >> calls
[ "$1" != "${FAIL_AT:-}" ] || exit 1
case $1 in
    ld) echo 'DevNo=1 Maskrom'
        if [ -n "${REPLACE:-}" ]; then printf replacement | gzip > selected.gz; fi
        if [ -n "${MIXED:-}" ]; then echo 'DevNo=2 Loader'; fi;;
    db) test "$2" = loader;;
    wl) test "$2" = 0 && cmp "$3" source;;
    rd) :;;
    *) exit 1;;
esac
EOF
chmod +x rkdeveloptool
: > loader
printf 'test recovery' > source
gzip -c source > selected.gz
refuse() {
    if sh "$script" --yes selected.gz loader >log 2>&1 || [ -e calls ]; then
        echo 'accepted missing, malformed, or unrelated checksum' >&2; exit 1
    fi
}
refuse
sha256sum source > selected.gz.sha256
refuse
sha256sum selected.gz source > selected.gz.sha256
refuse
printf 'bogus\n' > selected.gz.sha256
refuse
sha256sum selected.gz > selected.gz.sha256
if printf 'NO\n' | sh "$script" selected.gz loader >log 2>&1; then exit 1; fi
[ "$(cat calls)" = ld ]
steps=
for step in ld db wl rd; do
    : > calls
    steps=${steps:+"$steps "}$step
    if FAIL_AT=$step sh "$script" --yes selected.gz loader >log 2>&1; then exit 1; fi
    [ "$(tr '\n' ' ' < calls)" = "$steps " ]
done
: > calls
log=$(printf 'FLASH\n' | sh "$script" selected.gz loader)
case $log in *erase*) exit 1;; *overwrite*'sector zero'*) :;; *) exit 1;; esac
[ "$(cat calls)" = "$(printf 'ld\ndb\nwl\nrd')" ]
: > calls
REPLACE=1 sh "$script" --yes selected.gz loader
[ "$(cat calls)" = "$(printf 'ld\ndb\nwl\nrd')" ]
gzip -c source > selected.gz
sha256sum selected.gz > selected.gz.sha256
: > calls
if MIXED=1 sh "$script" --yes selected.gz loader; then exit 1; fi
[ "$(cat calls)" = ld ]
echo 'Recovery checks passed'
