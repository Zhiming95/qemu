#ifndef CANGYAO_BOOTROM_SUPPORT_H
#define CANGYAO_BOOTROM_SUPPORT_H

#include "bootrom_validate.h"

#define CY_SDHCI_BASE             UINT64_C(0xfe2b0000)
#define CY_UART0_BASE             UINT64_C(0xfd890000)
#define CY_SDHCI_BLOCK_SIZE       0x04U
#define CY_SDHCI_BLOCK_COUNT      0x06U
#define CY_SDHCI_ARGUMENT         0x08U
#define CY_SDHCI_TRANSFER_MODE    0x0cU
#define CY_SDHCI_COMMAND          0x0eU
#define CY_SDHCI_RESPONSE0        0x10U
#define CY_SDHCI_BUFFER           0x20U
#define CY_SDHCI_PRESENT_STATE    0x24U
#define CY_SDHCI_CLOCK_CONTROL    0x2cU
#define CY_SDHCI_RESET            0x2fU
#define CY_SDHCI_INT_STATUS       0x30U
#define CY_SDHCI_ERROR_STATUS     0x32U
#define CY_SDHCI_NORMAL_ENABLE    0x34U
#define CY_SDHCI_ERROR_ENABLE     0x36U
#define CY_SDHCI_CMD_INHIBIT      0x00000001U
#define CY_SDHCI_CARD_PRESENT     0x00010000U
#define CY_SDHCI_DATA_AVAILABLE   0x00000800U
#define CY_SDHCI_TRNS_BLOCK_COUNT 0x0002U
#define CY_SDHCI_TRNS_READ        0x0010U
#define CY_SDHCI_NIS_ERROR        0x8000U
#define CY_SDHCI_NIS_CMD_COMPLETE 0x0001U
#define CY_SDHCI_NIS_TRANSFER     0x0002U
#define CY_SDHCI_NIS_READ_READY   0x0020U
#define CY_SDHCI_RSP_R2          0x0001U
#define CY_SDHCI_RSP_R1          0x0002U
#define CY_SDHCI_RSP_R3          0x0002U
#define CY_SDHCI_RSP_R1B         0x0003U
#define CY_SDHCI_CMD_DATA_PRESENT 0x0020U
#define CY_CARD_R1_ERROR_MASK    UINT32_C(0xffffe080)

enum CyImageReadResult {
    CY_IMAGE_READ_IO_ERROR = -1,
    CY_IMAGE_READ_CRC_ERROR = 0,
    CY_IMAGE_READ_OK = 1,
};

static inline volatile uint8_t *cy_mmio8(uint64_t address)
{
    return (volatile uint8_t *)(uintptr_t)address;
}

static inline volatile uint16_t *cy_mmio16(uint64_t address)
{
    return (volatile uint16_t *)(uintptr_t)address;
}

static inline volatile uint32_t *cy_mmio32(uint64_t address)
{
    return (volatile uint32_t *)(uintptr_t)address;
}

static inline volatile uint64_t *cy_mmio64(uint64_t address)
{
    return (volatile uint64_t *)(uintptr_t)address;
}

static inline void cy_puts(const char *text)
{
    volatile uint8_t *uart = cy_mmio8(CY_UART0_BASE);

    while (*text != '\0') {
        *uart = (uint8_t)*text++;
    }
}

static inline void cy_put_hex32(uint32_t value)
{
    static const char digits[] = "0123456789abcdef";
    char output[8];
    uint32_t i;

    for (i = 0; i < sizeof(output); i++) {
        output[i] = digits[(value >> (28U - i * 4U)) & 0xfU];
    }
    for (i = 0; i < sizeof(output); i++) {
        volatile uint8_t *uart = cy_mmio8(CY_UART0_BASE);

        *uart = (uint8_t)output[i];
    }
}

static inline void cy_fail(const char *stage, const char *reason)
    __attribute__((noreturn));

static inline void cy_fail(const char *stage, const char *reason)
{
    cy_puts(stage);
    cy_puts(":FAIL:");
    cy_puts(reason);
    cy_puts("\r\n");
    for (;;) {
        __asm__ volatile("wfi");
    }
}

static inline int cy_sdhci_wait_status(uint16_t mask)
{
    uint32_t attempts;

    for (attempts = 0; attempts < 10000000U; attempts++) {
        uint16_t errors = *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_ERROR_STATUS);
        uint16_t status = *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_INT_STATUS);

        if ((status & CY_SDHCI_NIS_ERROR) != 0 || errors != 0) {
            return 0;
        }
        if ((status & mask) == mask) {
            *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_INT_STATUS) = mask;
            return 1;
        }
    }
    return 0;
}

static inline uint32_t cy_sdhci_command(uint8_t command, uint32_t argument,
                                       uint16_t block_size,
                                       uint16_t block_count,
                                       uint16_t transfer_mode,
                                       uint16_t command_flags)
{
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_INT_STATUS) = 0xffffU;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_ERROR_STATUS) = 0xffffU;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_BLOCK_SIZE) = block_size;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_BLOCK_COUNT) = block_count;
    *cy_mmio32(CY_SDHCI_BASE + CY_SDHCI_ARGUMENT) = argument;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_TRANSFER_MODE) = transfer_mode;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_COMMAND) =
        (uint16_t)(((uint16_t)command << 8) | command_flags);
    if (!cy_sdhci_wait_status(CY_SDHCI_NIS_CMD_COMPLETE)) {
        return UINT32_MAX;
    }
    return *cy_mmio32(CY_SDHCI_BASE + CY_SDHCI_RESPONSE0);
}

static inline int cy_sdhci_initialize(uint32_t *ocr)
{
    uint32_t response = 0;
    uint32_t attempts;

    *cy_mmio8(CY_SDHCI_BASE + CY_SDHCI_RESET) = 1;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_NORMAL_ENABLE) =
        CY_SDHCI_NIS_CMD_COMPLETE | CY_SDHCI_NIS_TRANSFER |
        CY_SDHCI_NIS_READ_READY;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_ERROR_ENABLE) = 0xffffU;
    if ((*cy_mmio32(CY_SDHCI_BASE + CY_SDHCI_PRESENT_STATE) &
         CY_SDHCI_CARD_PRESENT) == 0) {
        return 0;
    }
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_CLOCK_CONTROL) = 7;
    if ((*cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_CLOCK_CONTROL) & 7U) != 7U) {
        return 0;
    }
    if (cy_sdhci_command(0, 0, 0, 0, 0, 0) == UINT32_MAX) {
        return 0;
    }
    for (attempts = 0; attempts < 1000U; attempts++) {
        response = cy_sdhci_command(1, UINT32_C(0x40ff8080), 0, 0, 0,
                                    CY_SDHCI_RSP_R3);
        if (response == UINT32_MAX) {
            return 0;
        }
        if ((response & UINT32_C(0x80000000)) != 0) {
            break;
        }
    }
    if ((response & UINT32_C(0x80000000)) == 0 ||
        cy_sdhci_command(2, 0, 0, 0, 0, CY_SDHCI_RSP_R2) == UINT32_MAX ||
        cy_sdhci_command(3, UINT32_C(0x00010000), 0, 0, 0,
                         CY_SDHCI_RSP_R1) == UINT32_MAX ||
        cy_sdhci_command(7, UINT32_C(0x00010000), 0, 0, 0,
                         CY_SDHCI_RSP_R1B) == UINT32_MAX) {
        return 0;
    }
    *ocr = response;
    return 1;
}

static inline int cy_sdhci_select_partition(uint8_t access)
{
    uint32_t argument = (UINT32_C(3) << 24) | (UINT32_C(179) << 16) |
                        ((uint32_t)(UINT8_C(8) | access) << 8);
    uint32_t response = cy_sdhci_command(6, argument, 0, 0, 0,
                                         CY_SDHCI_RSP_R1B);

    return response != UINT32_MAX && (response & (UINT32_C(1) << 7)) == 0;
}

static inline int cy_sdhci_read_sector(uint32_t sector, uint8_t *buffer,
                                       int byte_addressed)
{
    uint32_t i;
    uint32_t response;
    uint32_t argument;

    if (byte_addressed) {
        if (sector > UINT32_MAX / CY_BLOCK_SIZE) {
            return 0;
        }
        argument = sector * CY_BLOCK_SIZE;
    } else {
        argument = sector;
    }

    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_INT_STATUS) = 0xffffU;
    *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_ERROR_STATUS) = 0xffffU;
    response = cy_sdhci_command(17, argument, CY_BLOCK_SIZE, 1,
                                CY_SDHCI_TRNS_READ | CY_SDHCI_TRNS_BLOCK_COUNT,
                                CY_SDHCI_RSP_R1 | CY_SDHCI_CMD_DATA_PRESENT);
    if (response == UINT32_MAX || (response & CY_CARD_R1_ERROR_MASK) != 0) {
        return 0;
    }
    {
        uint32_t attempts;
        int available = 0;

        for (attempts = 0; attempts < 10000000U; attempts++) {
            uint16_t errors = *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_ERROR_STATUS);
            uint16_t status = *cy_mmio16(CY_SDHCI_BASE + CY_SDHCI_INT_STATUS);

            if ((status & CY_SDHCI_NIS_ERROR) != 0 || errors != 0) {
                return 0;
            }
            if ((*cy_mmio32(CY_SDHCI_BASE + CY_SDHCI_PRESENT_STATE) &
                 CY_SDHCI_DATA_AVAILABLE) != 0) {
                available = 1;
                break;
            }
        }
        if (!available) {
            return 0;
        }
    }
    for (i = 0; i < CY_BLOCK_SIZE; i += 4) {
        uint32_t word = *cy_mmio32(CY_SDHCI_BASE + CY_SDHCI_BUFFER);

        buffer[i] = (uint8_t)word;
        buffer[i + 1] = (uint8_t)(word >> 8);
        buffer[i + 2] = (uint8_t)(word >> 16);
        buffer[i + 3] = (uint8_t)(word >> 24);
    }
    return cy_sdhci_wait_status(CY_SDHCI_NIS_TRANSFER);
}

static inline int cy_sdhci_read_image(const struct CyDescriptor *descriptor,
                                      uint8_t *destination,
                                      int byte_addressed)
{
    uint8_t sector_buffer[CY_BLOCK_SIZE];
    uint32_t remaining = descriptor->length;
    uint32_t sector = descriptor->offset / CY_BLOCK_SIZE;
    uint32_t crc = UINT32_MAX;
    uint32_t copied = 0;

    while (remaining != 0) {
        uint32_t count = remaining < CY_BLOCK_SIZE ? remaining : CY_BLOCK_SIZE;
        uint32_t i;

        if (!cy_sdhci_read_sector(sector++, sector_buffer, byte_addressed)) {
            return CY_IMAGE_READ_IO_ERROR;
        }
        for (i = 0; i < count; i++) {
            destination[copied + i] = sector_buffer[i];
        }
        crc = cy_crc32_update(crc, sector_buffer, count);
        copied += count;
        remaining -= count;
    }
    if (~crc != descriptor->crc32) {
        cy_puts("SD:CRC:");
        cy_put_hex32(~crc);
        cy_puts(":");
        cy_put_hex32(descriptor->crc32);
        cy_puts("\r\n");
        return CY_IMAGE_READ_CRC_ERROR;
    }
    return CY_IMAGE_READ_OK;
}

#endif
