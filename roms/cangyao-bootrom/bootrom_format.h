#ifndef CANGYAO_BOOTROM_FORMAT_H
#define CANGYAO_BOOTROM_FORMAT_H

#include <stdint.h>

#define CY_BLOCK_SIZE             512U
#define CY_HEADER_SIZE            CY_BLOCK_SIZE
#define CY_BOOT0_SIZE             (2U * 1024U * 1024U)
#define CY_IMAGE_COUNT            4U
#define CY_DESC_SIZE              40U
#define CY_HEADER_CRC_OFFSET      24U
#define CY_HEADER_CRC_SIZE        4U

#define CY_SRAM_BASE              UINT64_C(0x08000000)
#define CY_SRAM_SIZE              UINT64_C(0x00040000)
#define CY_SPL_BASE               CY_SRAM_BASE
#define CY_SPL_LIMIT              UINT64_C(0x08030000)
#define CY_ROM_DATA_BASE          UINT64_C(0x08030000)
#define CY_ROM_DATA_LIMIT         UINT64_C(0x08031000)
#define CY_ROM_STACK_LIMIT        UINT64_C(0x08033000)
#define CY_SPL_STACK_LIMIT        UINT64_C(0x0803b000)
#define CY_FW_INFO_ADDR           UINT64_C(0x0803e000)
#define CY_BOOT_CONTEXT_MAGIC     UINT32_C(0x43425941)
#define CY_BOOT_CONTEXT_ADDR      CY_FW_INFO_ADDR
#define CY_OCR_CARD_CAPACITY      UINT32_C(0x40000000)
#define CY_HART_MAILBOX_BASE      UINT64_C(0x0803f000)
#define CY_HART_MAILBOX_SIZE      UINT64_C(64)
#define CY_HART_COUNT             8U

#define CY_DDR_GATE_BASE          UINT64_C(0x08040000)
#define CY_DDR_GATE_ID            UINT32_C(0x43414e47)
#define CY_DDR_GATE_INIT          UINT32_C(0x434e5941)

#define CY_OPENSBI_BASE           UINT64_C(0x90000000)
#define CY_OPENSBI_LIMIT          UINT64_C(0x90200000)
#define CY_UBOOT_BASE             UINT64_C(0x90200000)
#define CY_UBOOT_LIMIT            UINT64_C(0x90400000)
#define CY_FDT_BASE               UINT64_C(0x96200000)
#define CY_FDT_LIMIT              UINT64_C(0x96300000)
#define CY_MIN_RAM_SIZE           UINT64_C(0x06300000)

#define CY_FW_DYNAMIC_MAGIC       UINT64_C(0x4942534f)
#define CY_FW_DYNAMIC_VERSION     UINT64_C(2)
#define CY_FW_DYNAMIC_MODE_S      UINT64_C(1)
#define CY_FW_DYNAMIC_BOOT_HART   UINT64_C(0)

#define CY_MAILBOX_READY          UINT64_C(0x4359425252454144)

enum CyImageType {
    CY_IMAGE_SPL = 1,
    CY_IMAGE_OPENSBI = 2,
    CY_IMAGE_UBOOT = 3,
    CY_IMAGE_FDT = 4,
};

static inline uint16_t cy_get_le16(const uint8_t *p)
{
    return (uint16_t)p[0] | (uint16_t)((uint16_t)p[1] << 8);
}

static inline uint32_t cy_get_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline uint64_t cy_get_le64(const uint8_t *p)
{
    return (uint64_t)cy_get_le32(p) | ((uint64_t)cy_get_le32(p + 4) << 32);
}

static inline void cy_put_le16(uint8_t *p, uint16_t value)
{
    p[0] = (uint8_t)value;
    p[1] = (uint8_t)(value >> 8);
}

static inline void cy_put_le32(uint8_t *p, uint32_t value)
{
    p[0] = (uint8_t)value;
    p[1] = (uint8_t)(value >> 8);
    p[2] = (uint8_t)(value >> 16);
    p[3] = (uint8_t)(value >> 24);
}

static inline void cy_put_le64(uint8_t *p, uint64_t value)
{
    cy_put_le32(p, (uint32_t)value);
    cy_put_le32(p + 4, (uint32_t)(value >> 32));
}

static inline uint32_t cy_crc32_update(uint32_t crc, const uint8_t *data,
                                       uint32_t size)
{
    uint32_t i;

    for (i = 0; i < size; i++) {
        unsigned int bit;

        crc ^= data[i];
        for (bit = 0; bit < 8; bit++) {
            crc = (crc >> 1) ^ (UINT32_C(0xedb88320) &
                                (uint32_t)-(int32_t)(crc & 1U));
        }
    }
    return crc;
}

static inline uint32_t cy_crc32(const uint8_t *data, uint32_t size)
{
    return ~cy_crc32_update(UINT32_MAX, data, size);
}

static inline uint32_t cy_header_crc32(const uint8_t *header)
{
    uint32_t crc = UINT32_MAX;
    uint32_t i;

    for (i = 0; i < CY_HEADER_SIZE; i++) {
        uint8_t byte = (i >= CY_HEADER_CRC_OFFSET &&
                        i < CY_HEADER_CRC_OFFSET + CY_HEADER_CRC_SIZE) ?
                       0 : header[i];
        crc = cy_crc32_update(crc, &byte, 1);
    }
    return ~crc;
}

#endif
