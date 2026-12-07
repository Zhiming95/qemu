#!/usr/bin/env bash
#
# Derive the expected JEDEC RDID (0x9F) response for every m25p80 SPI-NOR part
# name straight out of hw/block/m25p80.c.  The generated matrix is the golden
# reference used by the Cangyao P3 SPI-NOR readback proof: it must be
# regenerated (never hand-edited) whenever the QEMU part table changes.
#
# Row format:
#   part_name <TAB> id_len <TAB> id_bytes(hex, ':' separated, SPI_NOR_MAX_ID_LEN)
#
# id_bytes always contains SPI_NOR_MAX_ID_LEN (6) entries because JEDEC_READ
# copies id_len bytes and then zero-fills the internal data buffer before the
# controller shifts it out.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
model=${1:-"$script_dir/../hw/block/m25p80.c"}

if [[ ! -f $model ]]; then
    printf 'error: m25p80 model source does not exist: %s\n' "$model" >&2
    exit 1
fi

printf '# cangyao-spi-nor-jedec-matrix-v1\n'
printf 'part_name\tid_len\tid_bytes\n'

awk '
    BEGIN {
        for (i = 0; i < 10; i++) {
            hexval[sprintf("%d", i)] = i
        }
        hexval["a"] = hexval["A"] = 10
        hexval["b"] = hexval["B"] = 11
        hexval["c"] = hexval["C"] = 12
        hexval["d"] = hexval["D"] = 13
        hexval["e"] = hexval["E"] = 14
        hexval["f"] = hexval["F"] = 15
    }

    # Parse a C integer literal (0x-prefixed hex or plain decimal).
    function cnum(s,   v, i, c) {
        gsub(/[ \t]/, "", s)
        if (s ~ /^0[xX]/) {
            v = 0
            for (i = 3; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (!(c in hexval)) {
                    break
                }
                v = v * 16 + hexval[c]
            }
            return v
        }
        return s + 0
    }

    # Emit one matrix row using the same byte layout as the INFO* macros.
    function emit(name, jedec, ext, six,   b, n, i, out) {
        b[0] = int(jedec / 65536) % 256
        b[1] = int(jedec / 256) % 256
        b[2] = jedec % 256
        if (six) {
            # INFO6: ext_id contributes three bytes and id_len is always 6.
            b[3] = int(ext / 65536) % 256
            b[4] = int(ext / 256) % 256
            b[5] = ext % 256
            n = 6
        } else {
            # INFO / INFO_STACKED: ext_id contributes two bytes.
            b[3] = int(ext / 256) % 256
            b[4] = ext % 256
            b[5] = 0
            n = (jedec == 0) ? 0 : (3 + ((ext != 0) ? 2 : 0))
        }

        # JEDEC_READ zero-fills past id_len up to SPI_NOR_MAX_ID_LEN.
        for (i = n; i < 6; i++) {
            b[i] = 0
        }

        out = ""
        for (i = 0; i < 6; i++) {
            out = out sprintf("%s%02x", (i ? ":" : ""), b[i])
        }
        printf "%s\t%d\t%s\n", name, n, out
    }

    # Each part is declared as `{ INFO*("name", jedec, ext, ...) }` on one line.
    function parse(line, macro, six,   rest, args, name) {
        rest = substr(line, index(line, macro) + length(macro))
        split(rest, args, ",")
        name = args[1]
        gsub(/[ \t]/, "", name)
        gsub(/"/, "", name)
        if (name == "") {
            return
        }
        emit(name, cnum(args[2]), cnum(args[3]), six)
    }

    /INFO6\("/        { parse($0, "INFO6(", 1); next }
    /INFO_STACKED\("/ { parse($0, "INFO_STACKED(", 0); next }
    /INFO\("/         { parse($0, "INFO(", 0); next }
' "$model" | LC_ALL=C sort -t $'\t' -k1,1
