#!/bin/sh

# Called by the diagnostic image before Ethernet and wireless drivers load.
set -eu
base=$1
base_sha=$2
runner_block=$3
request=/data/.ax86u-runner-next
consumed=$request.consumed
# The kernel mounts devtmpfs before init. ASUS mounts /tmp after the driver launcher.
work=/dev/.ax86u-runner-once

[ -f "$request" ] && [ ! -L "$request" ] || exit 1
umask 077
stage=consume
created=0
log()
{
    printf '<6>ax86u-runner-once: %s\n' "$1" 2>/dev/null >/dev/kmsg || :
}
cleanup()
{
    status=$?
    trap - EXIT
    if [ "$created" = 1 ]; then
        rm -f "$work/request" "$work/runner-d.bin" "$work/rdpa.ko" || :
        rmdir "$work" || :
    fi
    if [ "$status" != 0 ]; then
        log "request failed at $stage"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Make the request unavailable for the next boot before attempting a load.
[ ! -d "$consumed" ]
mv -f "$request" "$consumed"
sync
stage=workspace
mkdir "$work"
created=1

stage=request
cp "$consumed" "$work/request"
[ "$(wc -c < "$work/request")" -eq 32832 ]
expected=$(dd if="$work/request" bs=64 count=1 2>/dev/null)
dd if="$work/request" of="$work/runner-d.bin" bs=64 skip=1 2>/dev/null
[ "$(wc -c < "$work/runner-d.bin")" -eq 32768 ]

export OPENSSL_CONF=/dev/null
stage=packaged-module
actual=$(/usr/sbin/openssl dgst -sha256 "$base")
[ "${actual##* }" = "$base_sha" ]
cp "$base" "$work/rdpa.ko"
dd if="$work/runner-d.bin" of="$work/rdpa.ko" bs=16 seek="$runner_block" conv=notrunc 2>/dev/null
stage=diagnostic-module
actual=$(/usr/sbin/openssl dgst -sha256 "$work/rdpa.ko")
[ "${actual##* }" = "$expected" ]

stage=load
/sbin/insmod "$work/rdpa.ko"
log "loaded Runner D diagnostic $expected"
