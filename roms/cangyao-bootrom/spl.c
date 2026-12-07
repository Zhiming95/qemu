#include "bootrom_support.h"

struct CyFwDynamicInfo {
    uint64_t magic;
    uint64_t version;
    uint64_t next_address;
    uint64_t next_mode;
    uint64_t options;
    uint64_t boot_hart;
};

_Static_assert(sizeof(struct CyFwDynamicInfo) == 6 * sizeof(uint64_t),
               "fw_dynamic_info v2 ABI size mismatch");

void cy_spl_main(void) __attribute__((noreturn));

void cy_spl_main(void)
{
    uint8_t header[CY_HEADER_SIZE];
    struct CyDescriptor descriptors[CY_IMAGE_COUNT];
    uint8_t *opensbi = (uint8_t *)(uintptr_t)CY_OPENSBI_BASE;
    uint8_t *uboot = (uint8_t *)(uintptr_t)CY_UBOOT_BASE;
    uint8_t *fdt = (uint8_t *)(uintptr_t)CY_FDT_BASE;
    volatile uint32_t *gate = (volatile uint32_t *)(uintptr_t)CY_DDR_GATE_BASE;
    volatile uint32_t *boot_context =
        (volatile uint32_t *)(uintptr_t)CY_BOOT_CONTEXT_ADDR;
    volatile struct CyFwDynamicInfo *fw_info =
        (volatile struct CyFwDynamicInfo *)(uintptr_t)CY_FW_INFO_ADDR;
    volatile uint64_t *mailboxes =
        (volatile uint64_t *)(uintptr_t)CY_HART_MAILBOX_BASE;
    uint32_t hart;
    uint32_t byte_addressed;

    cy_puts("SPL:START\r\n");
    if (gate[0] != CY_DDR_GATE_ID) {
        cy_fail("SPL", "DDR_GATE_ID");
    }
    gate[1] = CY_DDR_GATE_INIT;
    if (gate[2] != 1) {
        cy_fail("SPL", "DDR_NOT_READY");
    }
    cy_puts("SPL:DDR_READY\r\n");
    if (boot_context[0] != CY_BOOT_CONTEXT_MAGIC || boot_context[1] > 1) {
        cy_fail("SPL", "ADDRESS_MODE_CONTEXT");
    }
    byte_addressed = boot_context[1];
    if (!cy_sdhci_read_sector(0, header, (int)byte_addressed)) {
        cy_fail("SPL", "HEADER_READ");
    }
    if (!cy_parse_manifest(header, descriptors)) {
        cy_fail("SPL", "HEADER_INVALID");
    }
    {
        int result = cy_sdhci_read_image(&descriptors[1], opensbi,
                                         (int)byte_addressed);

        if (result == CY_IMAGE_READ_IO_ERROR) {
            cy_fail("SPL", "OPENSBI_READ");
        }
        if (result == CY_IMAGE_READ_CRC_ERROR) {
            cy_fail("SPL", "OPENSBI_CRC");
        }
    }
    cy_puts("SPL:OPENSBI_OK\r\n");
    {
        int result = cy_sdhci_read_image(&descriptors[2], uboot,
                                         (int)byte_addressed);

        if (result == CY_IMAGE_READ_IO_ERROR) {
            cy_fail("SPL", "UBOOT_READ");
        }
        if (result == CY_IMAGE_READ_CRC_ERROR) {
            cy_fail("SPL", "UBOOT_CRC");
        }
    }
    cy_puts("SPL:UBOOT_OK\r\n");
    {
        int result = cy_sdhci_read_image(&descriptors[3], fdt,
                                         (int)byte_addressed);

        if (result == CY_IMAGE_READ_IO_ERROR) {
            cy_fail("SPL", "FDT_READ");
        }
        if (result != CY_IMAGE_READ_OK ||
            !cy_valid_fdt(fdt, descriptors[3].length)) {
            cy_fail("SPL", "FDT_CRC_OR_FORMAT");
        }
    }
    cy_puts("SPL:FDT_OK\r\n");
    if (!cy_sdhci_select_partition(0)) {
        cy_fail("SPL", "USER_SELECT");
    }
    cy_puts("SPL:USER_PARTITION\r\n");

    fw_info->magic = CY_FW_DYNAMIC_MAGIC;
    fw_info->version = CY_FW_DYNAMIC_VERSION;
    fw_info->next_address = CY_UBOOT_BASE;
    fw_info->next_mode = CY_FW_DYNAMIC_MODE_S;
    fw_info->options = 0;
    fw_info->boot_hart = CY_FW_DYNAMIC_BOOT_HART;
    for (hart = 0; hart < CY_HART_COUNT; hart++) {
        volatile uint64_t *slot = mailboxes +
                                  hart * (CY_HART_MAILBOX_SIZE / sizeof(uint64_t));

        slot[0] = 0;
        slot[1] = CY_OPENSBI_BASE;
        slot[2] = hart;
        slot[3] = CY_FDT_BASE;
        slot[4] = CY_FW_INFO_ADDR;
    }
    __asm__ volatile("fence rw, rw" ::: "memory");
    __asm__ volatile("fence.i" ::: "memory");
    for (hart = 0; hart < CY_HART_COUNT; hart++) {
        volatile uint64_t *slot = mailboxes +
                                  hart * (CY_HART_MAILBOX_SIZE / sizeof(uint64_t));

        slot[0] = CY_MAILBOX_READY;
    }
    __asm__ volatile("fence rw, rw" ::: "memory");
    cy_puts("SPL:HANDOFF\r\n");
    ((void (*)(uint64_t, uint64_t, uint64_t))(uintptr_t)CY_OPENSBI_BASE)(
        0, CY_FDT_BASE, CY_FW_INFO_ADDR);
    cy_fail("SPL", "OPENSBI_RETURNED");
}
