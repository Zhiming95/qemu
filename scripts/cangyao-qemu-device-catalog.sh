#!/usr/bin/env bash
set -euo pipefail

qemu_binary=${1:-build/qemu-system-riscv64}

if [[ ! -x "$qemu_binary" ]]; then
    printf 'error: executable QEMU binary required: %s\n' "$qemu_binary" >&2
    exit 1
fi

printf '# %s\n' "$("$qemu_binary" --version | head -n 1)"
printf 'category\tdevice_type\tparent_bus\n'

"$qemu_binary" -device help | awk '
/^[[:alnum:]][^:]* devices:$/ {
    category = $0
    sub(/ devices:$/, "", category)
    next
}
/^name "/ {
    device = $0
    sub(/^name "/, "", device)
    sub(/".*$/, "", device)
    bus = "-"
    if ($0 ~ /, bus /) {
        bus = $0
        sub(/^.* bus /, "", bus)
        sub(/,.*/, "", bus)
    }
    print category "\t" device "\t" bus
}'
