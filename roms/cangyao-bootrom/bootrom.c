#include "bootrom_support.h"

void cy_bootrom_main(void) __attribute__((noreturn));

void cy_bootrom_main(void)
{
    uint8_t header[CY_HEADER_SIZE];
    struct CyDescriptor descriptors[CY_IMAGE_COUNT];
    uint8_t *spl = (uint8_t *)(uintptr_t)CY_SPL_BASE;
    volatile uint32_t *boot_context =
        (volatile uint32_t *)(uintptr_t)CY_BOOT_CONTEXT_ADDR;
    volatile uint64_t *mailboxes =
        (volatile uint64_t *)(uintptr_t)CY_HART_MAILBOX_BASE;
    uint32_t ocr;
    uint32_t hart;
    int byte_addressed;

    cy_puts("BR:START\r\n");
    for (hart = 0; hart < CY_HART_COUNT; hart++) {
        mailboxes[hart * (CY_HART_MAILBOX_SIZE / sizeof(uint64_t))] = 0;
    }
    if (!cy_sdhci_initialize(&ocr)) {
        cy_fail("BR", "SDHCI_INIT");
    }
    byte_addressed = (ocr & CY_OCR_CARD_CAPACITY) == 0;
    boot_context[0] = CY_BOOT_CONTEXT_MAGIC;
    boot_context[1] = (uint32_t)byte_addressed;
    __asm__ volatile("fence rw, rw" ::: "memory");
    cy_puts("BR:SDHCI0_READY\r\n");
    if (!cy_sdhci_select_partition(1)) {
        cy_fail("BR", "BOOT0_SELECT");
    }
    cy_puts("BR:CMD17:0\r\n");
    if (!cy_sdhci_read_sector(0, header, byte_addressed)) {
        cy_fail("BR", "HEADER_READ");
    }
    if (!cy_parse_manifest(header, descriptors)) {
        cy_fail("BR", "HEADER_INVALID");
    }
    cy_puts("BR:HEADER_OK\r\n");
    {
        int result = cy_sdhci_read_image(&descriptors[0], spl,
                                         byte_addressed);

        if (result == CY_IMAGE_READ_IO_ERROR) {
            cy_fail("BR", "SPL_READ");
        }
        if (result == CY_IMAGE_READ_CRC_ERROR) {
            cy_fail("BR", "SPL_CRC");
        }
    }
    cy_puts("BR:SPL_READY\r\n");
    __asm__ volatile("fence.i" ::: "memory");
    ((void (*)(void))(uintptr_t)descriptors[0].entry_address)();
    cy_fail("BR", "SPL_RETURNED");
}
