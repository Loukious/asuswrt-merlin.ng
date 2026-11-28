#!/bin/sh

# Called by the diagnostic image before Ethernet and wireless drivers load.
set -eu
base=$1
base_sha=$2
runner_block=$3
request=/data/.ax86u-runner-next
consumed=$request.consumed
work=/tmp/.ax86u-runner-once

[ -f "$request" ] && [ ! -L "$request" ] || exit 1
[ ! -d "$consumed" ] || exit 1
umask 077
mkdir "$work" || exit 1
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

# Make the request unavailable for the next boot before attempting a load.
mv -f "$request" "$consumed"
sync
cp "$consumed" "$work/request"
[ "$(wc -c < "$work/request")" -eq 32832 ]
expected=$(dd if="$work/request" bs=64 count=1 2>/dev/null)
dd if="$work/request" of="$work/runner-d.bin" bs=64 skip=1 2>/dev/null
[ "$(wc -c < "$work/runner-d.bin")" -eq 32768 ]

actual=$(/usr/sbin/openssl dgst -sha256 "$base")
[ "${actual##* }" = "$base_sha" ]
cp "$base" "$work/rdpa.ko"
dd if="$work/runner-d.bin" of="$work/rdpa.ko" bs=16 seek="$runner_block" conv=notrunc 2>/dev/null
actual=$(/usr/sbin/openssl dgst -sha256 "$work/rdpa.ko")
[ "${actual##* }" = "$expected" ]

/sbin/insmod "$work/rdpa.ko"
printf 'Loaded one-boot Runner D diagnostic (%s)\n' "$expected"
