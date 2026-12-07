#!/usr/bin/env bash
set -euo pipefail

root_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
gates="$root_dir/scripts/check-cangyao-gates.sh"
negative="$root_dir/scripts/check-cangyao-matrix-negative-controls.sh"
qemu_bin=${CANGYAO_VERIFY_QEMU:-"$root_dir/build/qemu-system-riscv64"}
explicit_qemu=0
environment_qemu=0
no_build=0

[[ -n ${CANGYAO_VERIFY_QEMU:-} ]] && environment_qemu=1

usage()
{
    printf '%s\n' \
        "Usage: scripts/cangyao-verify.sh {quick|no-boot|full|negative} [options]" \
        "  --qemu PATH    use an existing QEMU binary" \
        "  --no-build     do not build QEMU before running the gate" \
        "  -h, --help     show this help"
}

(($# > 0)) || { usage >&2; exit 2; }
mode=$1
shift

case $mode in
quick|no-boot|full)
    args=("--$mode")
    ;;
negative)
    (($# == 0)) || { printf 'negative mode does not accept options\n' >&2; exit 2; }
    [[ -x $qemu_bin ]] || {
        printf 'QEMU binary is not executable: %s\n' "$qemu_bin" >&2
        exit 2
    }
    exec "$negative" "$qemu_bin"
    ;;
help|-h|--help)
    usage
    exit 0
    ;;
*)
    printf 'unknown verification mode: %s\n' "$mode" >&2
    usage >&2
    exit 2
    ;;
esac

while (($#)); do
    case $1 in
    --qemu)
        (($# >= 2)) || { printf 'missing argument for --qemu\n' >&2; exit 2; }
        qemu_bin=$2
        explicit_qemu=1
        args+=(--qemu "$2")
        shift 2
        ;;
    --no-build)
        no_build=1
        args+=(--no-build)
        shift
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        printf 'unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
done

if ((environment_qemu && !explicit_qemu)); then
    args+=(--qemu "$qemu_bin")
fi

if ((explicit_qemu || environment_qemu || no_build)); then
    [[ -x $qemu_bin ]] || {
        printf 'QEMU binary is not executable: %s\n' "$qemu_bin" >&2
        exit 2
    }
fi

exec "$gates" "${args[@]}"
