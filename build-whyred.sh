#!/usr/bin/env bash
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: [JOBS=8] ./build-whyred.sh [output-directory]

Build the Whyred ARM64 Image.gz with Clang/LLD and AArch64 GNU binutils.
The default output directory is .out/whyred under the source tree.
The output .config is regenerated from whyred_defconfig on each run.
EOF
}

case ${1:-} in
	-h|--help) usage; exit 0 ;;
	-*) usage >&2; exit 2 ;;
esac
if (( $# > 1 )); then
	usage >&2
	exit 2
fi

jobs=${JOBS:-8}
if [[ ! $jobs =~ ^[1-9][0-9]*$ ]]; then
	printf 'JOBS must be a positive integer.\n' >&2
	exit 2
fi

for tool in make gcc clang ld.lld bc gzip aarch64-linux-gnu-{ar,as,elfedit,nm,objcopy,objdump}; do
	if ! command -v "$tool" >/dev/null; then
		printf 'Required build tool not found: %s\n' "$tool" >&2
		exit 1
	fi
done

src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
out=${1:-"$src/.out/whyred"}
mkdir -p -- "$out"
out=$(cd -- "$out" && pwd -P)
if [[ $out == "$src" ]]; then
	printf 'Choose an output directory other than the kernel source root.\n' >&2
	exit 2
fi

build=(
	-C "$src" O="$out" ARCH=arm64 CC=clang
	CROSS_COMPILE=aarch64-linux-gnu- CLANG_TRIPLE=aarch64-linux-gnu-
	CROSS_COMPILE_ARM32=arm-linux-gnueabi-
	# Use Clang's ARM32 assembler and linker for the compat vDSO.
	'CC_ARM32=clang --target=arm-linux-gnueabi -fuse-ld=lld'
	# Empty built-in archives do not give LLD an architecture to infer.
	'LD=ld.lld -m aarch64elf'
	'KCFLAGS=-Wno-error=incompatible-function-pointer-types -Wno-error=strict-prototypes'
)

# Demote legacy Qualcomm Wi-Fi warnings only on the affected objects.
# Older Clang releases may not recognize these warning names.
clang_accepts() {
	clang -Werror=unknown-warning-option "$1" -x c -fsyntax-only /dev/null >/dev/null 2>&1
}
if clang_accepts -Wno-error=array-parameter; then
	build+=('CFLAGS_parser_api.o=-Wno-error=array-parameter')
fi
if clang_accepts -Wno-error=implicit-enum-enum-cast; then
	build+=('CFLAGS_ce_main.o=-Wno-error=implicit-enum-enum-cast'
		'CFLAGS_htt_h2t.o=-Wno-error=implicit-enum-enum-cast')
fi

make "${build[@]}" whyred_defconfig
make -j"$jobs" "${build[@]}" Image.gz
image=$out/arch/arm64/boot/Image.gz
gzip -t -- "$image"
printf '\nBuilt kernel: %s\n' "$image"
