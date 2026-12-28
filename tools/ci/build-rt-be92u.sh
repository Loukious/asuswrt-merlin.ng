#!/usr/bin/env bash

set -Eeuo pipefail

readonly repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly sdk_dir="$repo_root/release/src-rt-5.04behnd.4916"
readonly output_dir="${1:-$repo_root/dist/rt-be92u}"
readonly toolchain_base="${TOOLCHAIN_BASE:-/opt/toolchains}"

readonly toolchain_dirs=(
	"crosstools-arm_hf-gcc-13.2-linux-5.15-glibc-2.38-binutils-2.41"
	"crosstools-aarch64-gcc-13.2-linux-5.15-glibc-2.38-binutils-2.41"
)

for toolchain_dir in "${toolchain_dirs[@]}"; do
	if [[ ! -d "$toolchain_base/$toolchain_dir/usr/bin" ]]; then
		echo "Missing toolchain: $toolchain_base/$toolchain_dir" >&2
		exit 1
	fi
done

export TOOLCHAIN_BASE="$toolchain_base"
export BUILDREV="${BUILDREV:-1}"
export PATH="$PATH:$toolchain_base/${toolchain_dirs[0]}/usr/bin:$toolchain_base/${toolchain_dirs[1]}/usr/bin"
unset LD_LIBRARY_PATH

if [[ -d "$sdk_dir/targets/96765GW" ]]; then
	find "$sdk_dir/targets/96765GW" -maxdepth 1 -type f \
		-name 'RT-BE92U_*_nand_squashfs.pkgtb' -delete
fi
if [[ -d "$sdk_dir/image" ]]; then
	find "$sdk_dir/image" -maxdepth 1 -type f \
		-name 'RT-BE92U_*_nand_squashfs.pkgtb' -delete
fi

rm -f "$repo_root/release/src/router/zlib/stamp-h1"

readonly wl_patch="$repo_root/tools/ci/patch-rt-be92u-wl.py"
python3 "$wl_patch" apply "$sdk_dir/router-sysdep.rt-be92u/hnd_extra/prebuilt/wl.o"

make -C "$sdk_dir" rt-be92u

mapfile -t wl_modules < <(find "$sdk_dir" -type f -name wl.ko)
if (( ${#wl_modules[@]} == 0 )); then
	echo "Build completed without producing wl.ko" >&2
	exit 1
fi
for wl_module in "${wl_modules[@]}"; do
	python3 "$wl_patch" verify "$wl_module"
done

image_dir="$sdk_dir/image"
if [[ ! -d "$image_dir" ]]; then
	echo "Build completed without creating $image_dir" >&2
	exit 1
fi

shopt -s nullglob
firmware_candidates=("$image_dir"/RT-BE92U_*_nand_squashfs.pkgtb)
if (( ${#firmware_candidates[@]} != 1 )); then
	echo "Expected one RT-BE92U nand_squashfs pkgtb image, found ${#firmware_candidates[@]}" >&2
	printf 'Candidate: %s\n' "${firmware_candidates[@]}" >&2
	exit 1
fi

firmware_path="${firmware_candidates[0]}"
firmware_name="$(basename "$firmware_path")"
if [[ "$BUILDREV" != "1" && "$firmware_name" != *"-g${BUILDREV}_nand_squashfs.pkgtb" ]]; then
	echo "Firmware name does not contain the requested revision: $firmware_name" >&2
	exit 1
fi
firmware_size="$(stat -c '%s' "$firmware_path")"
if (( firmware_size < 32 * 1024 * 1024 )); then
	echo "Refusing unexpectedly small firmware image: $firmware_size bytes" >&2
	exit 1
fi

rm -rf "$output_dir"
mkdir -p "$output_dir"

package_temp="$(mktemp -d)"
checksum_file="$package_temp/sha256sum.sha256"
trap 'rm -rf "$package_temp"' EXIT
(
	cd "$image_dir"
	sha256sum "$firmware_name" > "$checksum_file"
)

archive_name="${firmware_name%_nand_squashfs.pkgtb}.zip"
zip -qj "$output_dir/$archive_name" \
	"$firmware_path" \
	"$repo_root/README-merlin.txt" \
	"$repo_root/Changelog-3006.txt" \
	"$checksum_file"
(
	cd "$output_dir"
	sha256sum "$archive_name" > "$archive_name.sha256"
)

echo "Packaged $output_dir/$archive_name"
