#ifndef CANGYAO_BOOTROM_VALIDATE_H
#define CANGYAO_BOOTROM_VALIDATE_H

#include "bootrom_format.h"

struct CyDescriptor {
    uint32_t type;
    uint32_t flags;
    uint32_t offset;
    uint32_t length;
    uint64_t load_address;
    uint64_t entry_address;
    uint32_t crc32;
    uint32_t reserved;
};

static inline int cy_expected_image(uint32_t type, uint64_t *load,
                                    uint64_t *entry, uint64_t *limit)
{
    switch (type) {
    case CY_IMAGE_SPL:
        *load = CY_SPL_BASE;
        *entry = CY_SPL_BASE;
        *limit = CY_SPL_LIMIT;
        return 1;
    case CY_IMAGE_OPENSBI:
        *load = CY_OPENSBI_BASE;
        *entry = CY_OPENSBI_BASE;
        *limit = CY_OPENSBI_LIMIT;
        return 1;
    case CY_IMAGE_UBOOT:
        *load = CY_UBOOT_BASE;
        *entry = CY_UBOOT_BASE;
        *limit = CY_UBOOT_LIMIT;
        return 1;
    case CY_IMAGE_FDT:
        *load = CY_FDT_BASE;
        *entry = 0;
        *limit = CY_FDT_LIMIT;
        return 1;
    default:
        return 0;
    }
}

static inline int cy_parse_manifest(const uint8_t *header,
                                   struct CyDescriptor *descriptors)
{
    static const uint8_t magic[8] = { 'C', 'A', 'N', 'G', 'Y', 'A', 'O', '1' };
    uint32_t i;
    uint32_t j;

    for (i = 0; i < sizeof(magic); i++) {
        if (header[i] != magic[i]) {
            return 0;
        }
    }
    if (cy_get_le32(header + 8) != 1 ||
        cy_get_le32(header + 12) != CY_HEADER_SIZE ||
        cy_get_le32(header + 16) != CY_BOOT0_SIZE ||
        cy_get_le32(header + 20) != CY_IMAGE_COUNT ||
        cy_get_le32(header + CY_HEADER_CRC_OFFSET) !=
            cy_header_crc32(header) ||
        cy_get_le32(header + 28) != 0) {
        return 0;
    }
    for (i = 0; i < CY_IMAGE_COUNT; i++) {
        const uint8_t *wire = header + 32U + i * CY_DESC_SIZE;
        struct CyDescriptor *desc = &descriptors[i];
        uint64_t expected_load;
        uint64_t expected_entry;
        uint64_t limit;
        uint64_t end;

        desc->type = cy_get_le32(wire);
        desc->flags = cy_get_le32(wire + 4);
        desc->offset = cy_get_le32(wire + 8);
        desc->length = cy_get_le32(wire + 12);
        desc->load_address = cy_get_le64(wire + 16);
        desc->entry_address = cy_get_le64(wire + 24);
        desc->crc32 = cy_get_le32(wire + 32);
        desc->reserved = cy_get_le32(wire + 36);
        if (desc->type != i + 1 || desc->flags != 0 ||
            desc->offset < CY_HEADER_SIZE ||
            (desc->offset & (CY_BLOCK_SIZE - 1)) != 0 ||
            desc->length == 0 || desc->reserved != 0 ||
            !cy_expected_image(desc->type, &expected_load,
                              &expected_entry, &limit) ||
            desc->load_address != expected_load ||
            desc->entry_address != expected_entry ||
            desc->length > limit - expected_load) {
            return 0;
        }
        end = (uint64_t)desc->offset + desc->length;
        if (end < desc->offset || end > CY_BOOT0_SIZE) {
            return 0;
        }
        for (j = 0; j < i; j++) {
            uint64_t other_end = (uint64_t)descriptors[j].offset +
                                 descriptors[j].length;

            if ((uint64_t)desc->offset < other_end &&
                (uint64_t)descriptors[j].offset < end) {
                return 0;
            }
        }
    }
    for (i = 32U + CY_IMAGE_COUNT * CY_DESC_SIZE; i < CY_HEADER_SIZE; i++) {
        if (header[i] != 0) {
            return 0;
        }
    }
    return 1;
}

static inline int cy_valid_fdt(const uint8_t *fdt, uint32_t length)
{
    uint32_t total;

    if (length < 40 || fdt[0] != 0xd0 || fdt[1] != 0x0d ||
        fdt[2] != 0xfe || fdt[3] != 0xed) {
        return 0;
    }
    total = ((uint32_t)fdt[4] << 24) | ((uint32_t)fdt[5] << 16) |
            ((uint32_t)fdt[6] << 8) | (uint32_t)fdt[7];
    return total >= 40 && total <= length && total <= CY_FDT_LIMIT - CY_FDT_BASE;
}

#endif
