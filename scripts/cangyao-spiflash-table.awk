#!/usr/bin/awk -f
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Derive "<model> <expected-6-byte-RDID> <exact-backing-size>" for every entry
# in hw/block/m25p80.c known_devices[].  Both values come straight from the
# model being verified, so the gate cannot drift away from the source.
#
# Usage: tr -d '\n' < hw/block/m25p80.c | awk -f scripts/cangyao-spiflash-table.awk
#
# RDID semantics (m25p80.c JEDEC_READ, ~line 1372): the model copies id[0 ..
# id_len-1] into the response and zero-pads to SPI_NOR_MAX_ID_LEN = 6.
#   INFO         -> id = jedec[3] + ext[2],           id_len = 3 + (ext ? 2 : 0)
#   INFO6        -> id = jedec[3] + ext[3],           id_len = 3 + (ext ? 3 : 0)
#   INFO_STACKED -> id = jedec[3] + ext[2],           id_len = 3 + (ext ? 2 : 0)
# Size = sector_size * n_sectors (INFO_STACKED multiplies by die count).

BEGIN {
    # Sector size is usually "N << M" but a couple of EEPROM parts use a bare
    # byte count (at25*-nonjedec use 1), so the shift is optional.
    pattern = "INFO(6|_STACKED)?\\(\"[^\"]+\",[ \t]*0x[0-9a-fA-F]+,[ \t]*(0x[0-9a-fA-F]+|0),[ \t]*[0-9]+([ \t]*<<[ \t]*[0-9]+)?,[ \t]*[0-9]+"
}

{
    rest = $0
    while (match(rest, pattern)) {
        entry = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)

        kind = "INFO"
        if (entry ~ /^INFO6\(/)        kind = "INFO6"
        else if (entry ~ /^INFO_STACKED\(/) kind = "STACKED"

        match(entry, /"[^"]+"/)
        name = substr(entry, RSTART + 1, RLENGTH - 2)

        n = split(entry, f, /,[ \t]*/)
        jedec = strtonum(f[2])
        ext   = strtonum(f[3])
        if (f[4] ~ /<</) {
            split(f[4], sh, /[ \t]*<<[ \t]*/)
            sector = sh[1] * (2 ^ sh[2])
        } else {
            sector = f[4] + 0
        }
        nsect  = f[5] + 0

        b[0] = int(jedec / 65536) % 256
        b[1] = int(jedec / 256) % 256
        b[2] = jedec % 256
        if (kind == "INFO6") {
            b[3] = int(ext / 65536) % 256
            b[4] = int(ext / 256) % 256
            b[5] = ext % 256
            idlen = (jedec == 0) ? 0 : (ext ? 6 : 3)
        } else {
            b[3] = int(ext / 256) % 256
            b[4] = ext % 256
            b[5] = 0
            idlen = (jedec == 0) ? 0 : (ext ? 5 : 3)
        }

        rdid = ""
        for (i = 0; i < 6; i++)
            rdid = rdid sprintf("%02x", (i < idlen) ? b[i] : 0)

        printf "%s %s %d\n", name, rdid, sector * nsect
    }
}
