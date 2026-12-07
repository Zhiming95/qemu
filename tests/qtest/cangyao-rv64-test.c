/*
 * QTest testcase for Cangyao-RV64 machine
 *
 * Copyright (c) 2025 Cangyao Project
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms and conditions of the GNU General Public License,
 * version 2 or later, as published by the Free Software Foundation.
 */

#include "qemu/osdep.h"
#include "qemu/bswap.h"
#include "qemu/units.h"
#include <poll.h>
#include "libqtest.h"
#include "libqos/sdhci-cmd.h"
#include "qobject/qdict.h"
#include "qobject/qlist.h"
#include "hw/misc/pvpanic.h"
#include "hw/usb/dwc2-regs.h"
#include <libfdt.h>
#include "standard-headers/linux/virtio_config.h"
#include "standard-headers/linux/virtio_crypto.h"
#include "standard-headers/linux/virtio_pci.h"
#include "standard-headers/linux/virtio_ring.h"

#define CANGYAO_ACLINT_BASE  0x02000000ULL
#define CANGYAO_IMSIC_M_BASE 0x0c000000ULL
#define CANGYAO_IMSIC_S_BASE 0x0c080000ULL
#define CANGYAO_APLIC_M_BASE 0x0d000000ULL
#define CANGYAO_APLIC_S_BASE 0x0d080000ULL
#define CANGYAO_UART0_BASE   0xfd890000ULL
#define CANGYAO_UART1_BASE   0xfeb40000ULL
#define CANGYAO_I2C0_BASE    0xfd880000ULL
#define CANGYAO_I2C1_BASE    0xfea90000ULL
#define CANGYAO_SPI0_BASE    0xfeb00000ULL
#define CANGYAO_SPI5_BASE    0xfecc1000ULL
#define CANGYAO_WDT0_BASE    0xfeb05000ULL
#define CANGYAO_GPIO0_BASE   0xfd8a0000ULL
#define CANGYAO_GPIO1_BASE   0xfec20000ULL
#define CANGYAO_TIMER0_BASE  0xfeae0000ULL
#define CANGYAO_PWM0_BASE    0xfd8b0000ULL
#define CANGYAO_TSADC_BASE   0xfec00000ULL
#define CANGYAO_ADC0_BASE    0xfec10000ULL
#define CANGYAO_RTC_BASE     0xff000000ULL
#define CANGYAO_SIFIVE_TEST_BASE 0xff800000ULL
#define CANGYAO_DMA0_BASE    0xfea10000ULL
#define CANGYAO_DMA1_BASE    0xfea30000ULL
#define CANGYAO_DMA2_BASE    0xfed10000ULL
#define CANGYAO_SDHCI0_BASE  0xfe2b0000ULL
#define CANGYAO_SDHCI1_BASE  0xfe2c0000ULL
#define CANGYAO_SDHCI2_BASE  0xfe2d0000ULL
#define CANGYAO_AHCI_BASE    0xfe210000ULL
#define CANGYAO_AHCI1_BASE   0xfe220000ULL
#define CANGYAO_AHCI2_BASE   0xfe230000ULL
#define CANGYAO_GEM0_BASE    0xfe1b0000ULL
#define CANGYAO_GEM1_BASE    0xfe1c0000ULL
#define CANGYAO_USB0_BASE    0xfc000000ULL
#define CANGYAO_USB1_BASE    0xfc400000ULL
#define CANGYAO_PCIE_ECAM    0x0a40000000ULL
#define CANGYAO_PCIE_MMIO32  0x80000000ULL
#define CANGYAO_OTP_BASE      0xfecc0000ULL
#define CANGYAO_RAM_BASE      0x90000000ULL
#define CANGYAO_MGMT_SRAM_BASE 0xff200000ULL
#define CANGYAO_MGMT_PMU_CTRL_BASE 0xff210000ULL
#define CANGYAO_MGMT_DDR_CTRL_BASE 0xff220000ULL
#define CANGYAO_MGMT_NPU_CTRL_BASE 0xff230000ULL
#define CANGYAO_MGMT_MAILBOX_BASE 0xff240000ULL
#define CANGYAO_BOOTROM_MAILBOX_BASE \
    (CANGYAO_BOOTROM_SRAM_BASE + 0x3f000ULL)
#define CANGYAO_BOOTROM_SRAM_BASE 0x08000000ULL
#define CANGYAO_BOOTROM_DDR_GATE_BASE 0x08040000ULL
#define CANGYAO_BOOTROM_DDR_GATE_ID 0x43414e47U
#define CANGYAO_BOOTROM_DDR_GATE_INIT 0x434e5941U

#define CANGYAO_NUM_CPUS 8
#define CANGYAO_NUM_MGMT_CPUS 3
#define CANGYAO_TOTAL_CPUS (CANGYAO_NUM_CPUS + CANGYAO_NUM_MGMT_CPUS)
#define CANGYAO_BIG_HARTS 4
#define CANGYAO_NUM_UART 10
#define CANGYAO_NUM_I2C 9
#define CANGYAO_NUM_SPI 6
#define CANGYAO_NUM_WDT 5
#define CANGYAO_NUM_TIMER 30
#define CANGYAO_NUM_GPIO 5
#define CANGYAO_NUM_PWM 16
#define CANGYAO_NUM_DMA 3
#define CANGYAO_NUM_SDHCI 3
#define CANGYAO_NUM_GEM 2
#define CANGYAO_IMSIC_M_HART_SIZE 0x1000ULL
#define CANGYAO_IMSIC_S_HART_SIZE 0x8000ULL

#define APLIC_SOURCECFG_BASE 0x004
#define APLIC_SOURCECFG_DELEGATE_CHILD0 0x400
#define APLIC_SOURCECFG_SM_LEVEL_HIGH 0x6
#define APLIC_SETIP_BASE 0x1c00
#define APLIC_CLRIP_BASE 0x1d00
#define APLIC_CLRIPNUM 0x1ddc
#define APLIC_SETIE_BASE 0x1e00
#define APLIC_SETIENUM 0x1edc
#define APLIC_CLRIENUM 0x1fdc
#define APLIC_TARGET_BASE 0x3004
#define CANGYAO_UART0_IRQ 156
#define CANGYAO_UART1_IRQ 379
#define CANGYAO_TIMER0_IRQ 338
#define CANGYAO_WDT0_IRQ 368
#define CANGYAO_SPI0_IRQ 373
#define CANGYAO_GPIO0_IRQ 403
#define CANGYAO_RTC_IRQ 424
#define CANGYAO_DMA0_EVENT_IRQ 51
#define CANGYAO_DMA0_ABORT_IRQ 50
#define CANGYAO_USB0_IRQ 96
#define CANGYAO_GEM0_IRQ 300
#define CANGYAO_AHCI_IRQ 302
#define CANGYAO_SDHCI0_IRQ 305
#define CANGYAO_PCIE_IRQ 448
#define CANGYAO_MGMT_IRQ 425

#define CANGYAO_MGMT_REG_CONTROL 0x04
#define CANGYAO_MGMT_REG_STATUS 0x08
#define CANGYAO_MGMT_REG_ENTRY 0x0c
#define CANGYAO_MGMT_REG_FAULT 0x10
#define CANGYAO_MGMT_REG_RECOVERY_COUNT 0x14
#define CANGYAO_MGMT_REG_BOOT_STATUS 0x18
#define CANGYAO_MGMT_REG_FW_SIZE 0x1c
#define CANGYAO_MGMT_REG_RESET_CAUSE 0x20
#define CANGYAO_MGMT_CONTROL_START (1U << 0)
#define CANGYAO_MGMT_CONTROL_RESET (1U << 1)
#define CANGYAO_MGMT_CONTROL_RECOVER (1U << 2)
#define CANGYAO_MGMT_STATUS_RESET_HELD (1U << 0)
#define CANGYAO_MGMT_STATUS_RUNNING (1U << 1)
#define CANGYAO_MGMT_STATUS_FW_LOADED (1U << 2)
#define CANGYAO_MGMT_STATUS_FAULT (1U << 3)
#define CANGYAO_MGMT_STATUS_BOOTED (1U << 4)
#define CANGYAO_MGMT_BOOT_OK 0xb0070001U
#define CANGYAO_MGMT_RESET_POWER_ON 1
#define SDHC_SEND_OP_COND (1 << 8)
#define SDHC_SET_RELATIVE_ADDR (3 << 8)

#define CANGYAO_MGMT_RESET_SOFTWARE 2
#define CANGYAO_MGMT_RESET_FAULT 3
#define CANGYAO_MGMT_RESET_RECOVERY 4
#define CANGYAO_MGMT_MBOX_REQUEST 0x00
#define CANGYAO_MGMT_MBOX_ARG0 0x04
#define CANGYAO_MGMT_MBOX_DOORBELL 0x0c
#define CANGYAO_MGMT_MBOX_RESPONSE 0x10
#define CANGYAO_MGMT_MBOX_STATUS 0x14
#define CANGYAO_MGMT_MBOX_ACK 0x18
#define CANGYAO_MGMT_MBOX_REQUEST_PENDING (1U << 0)
#define CANGYAO_MGMT_MBOX_RESPONSE_VALID (1U << 1)

static void cangyao_wait_incoming_migration(QTestState *qts);

#define RV_LUI(rd, value) \
    (((value) & 0xfffff000U) | ((rd) << 7) | 0x37)
#define RV_ADDI(rd, rs1, value) \
    ((((value) & 0xfffU) << 20) | ((rs1) << 15) | ((rd) << 7) | 0x13)
#define RV_LW(rd, rs1, value) \
    ((((value) & 0xfffU) << 20) | ((rs1) << 15) | (2U << 12) | \
     ((rd) << 7) | 0x03)
#define RV_SW(rs2, rs1, value) \
    (((((value) >> 5) & 0x7fU) << 25) | ((rs2) << 20) | \
     ((rs1) << 15) | (2U << 12) | (((value) & 0x1fU) << 7) | 0x23)
#define RV_ADD(rd, rs1, rs2) \
    (((rs2) << 20) | ((rs1) << 15) | ((rd) << 7) | 0x33)
#define RV_JAL_ZERO 0x0000006fU

/* OTP (sifive) register offsets */
#define OTP_PDOUT            0x18

/* 16550A UART register offsets */
#define UART_THR  0
#define UART_IER  1
#define UART_FCR  2
#define UART_LCR  3
#define UART_MCR  4
#define UART_LSR  5
#define UART_MSR  6
#define UART_SCR  7

/* I2C (imx.i2c) register offsets */
#define I2C_IADR  0x00
#define I2C_IFDR  0x04
#define I2C_I2CR  0x08
#define I2C_I2SR  0x0C
#define I2C_I2DR  0x10

/* SPI (pl022) register offsets */
#define SPICR0   0x00
#define SPICR1   0x04
#define SPIDR    0x08
#define SPICSR   0x0C
#define SPICPSR  0x10
#define SPIIMSC  0x14
#define SPI_INT_TX 0x08

/* PL022 CR1 bits */
#define SPICR1_SSE 0x02

/* SPI-NOR (m25p80) opcodes used by the Cangyao readback proofs. */
#define SPI_NOR_CMD_RDID 0x9f
#define SPI_NOR_CMD_READ 0x03

/* JEDEC_READ always shifts out SPI_NOR_MAX_ID_LEN bytes. */
#define SPI_NOR_MAX_ID_LEN 6

/*
 * "-device <part>,bus=ssi" without an explicit bus id binds to the first SSI
 * bus in qtree order, which on this machine is SPI5 rather than SPI0.
 */
#define CANGYAO_SSI_DEFAULT_BASE CANGYAO_SPI5_BASE

/* WDT (cmsdk-apb) register offsets */
#define WDTLOAD  0x000
#define WDTVALUE 0x004
#define WDTCONTROL 0x008
#define WDTINTCLR 0x00C

/* GPIO (sifive) register offsets */
#define GPIO_VALUE    0x000
#define GPIO_INPUT_EN 0x004
#define GPIO_OUTPUT_EN 0x008
#define GPIO_OUTPUT_VAL 0x00C
#define GPIO_PUE 0x010
#define GPIO_RISE_IE 0x018
#define GPIO_RISE_IP 0x01C

#define TIMER_CTRL 0x000
#define TIMER_RELOAD 0x008
#define TIMER_INTSTATUS 0x00C
#define TIMER_CTRL_EN 0x01
#define TIMER_CTRL_IRQEN 0x08

#define PL330_INTEN 0x020
#define PL330_INT_EVENT_RIS 0x024
#define PL330_INTMIS 0x028
#define PL330_INTCLR 0x02C
#define PL330_DBGCMD 0xD04
#define PL330_DBGINST0 0xD08
#define PL330_DBGINST1 0xD0C
#define PL330_DMASEV 0x34

#define SDHCI_BLKSIZE 0x04
#define SDHCI_PRNSTS 0x24
#define SDHCI_SWRST 0x2F
#define SDHCI_RESET_ALL 0x01
#define SDHCI_CARD_PRESENT 0x00010000
#define SDHCI_INT_STATUS 0x30
#define SDHCI_INT_STATUS_ENABLE 0x34
#define SDHCI_INT_SIGNAL_ENABLE 0x38
#define SDHCI_INT_CMD_COMPLETE 0x0001
#define SDHCI_INT_TRANSFER_COMPLETE 0x0002
#define SDHCI_BLOCK_SIZE 512
#define SDHCI_IMAGE_SIZE (1 << 20)

#define AHCI_GHC 0x04
#define AHCI_GHC_HR 0x01
#define AHCI_PI 0x0C
#define AHCI_GHC_IE 0x02
#define AHCI_GHC_AE 0x80000000
#define AHCI_IS 0x08
#define AHCI_PORT0 0x100
#define AHCI_PX_IS 0x10
#define AHCI_PX_IE 0x14
#define AHCI_PX_CMD 0x18
#define AHCI_PX_TFD 0x20
#define AHCI_PX_SSTS 0x28
#define AHCI_PX_SERR 0x30
#define AHCI_PX_CI 0x38
#define AHCI_PX_CMD_ST 0x01
#define AHCI_PX_CMD_FRE 0x10
#define AHCI_PX_CMD_CR 0x8000
#define AHCI_PX_CMD_FR 0x4000
#define AHCI_PX_TFD_BSY 0x80
#define AHCI_PX_TFD_DRQ 0x08
#define AHCI_PX_IS_DHRS 0x01
#define AHCI_SSTS_DET_ESTABLISHED 0x03
#define AHCI_CMDH_CFL 5
#define AHCI_CMDH_WRITE 0x40
#define AHCI_REG_H2D_FIS 0x27
#define AHCI_REG_H2D_FIS_CMD 0x80
#define AHCI_ATA_DEVICE_LBA 0x40
#define AHCI_CMD_READ_DMA_EXT 0x25
#define AHCI_CMD_WRITE_DMA_EXT 0x35
#define AHCI_SECTOR_SIZE 512
#define AHCI_IMAGE_SIZE (1 << 20)

typedef struct CangyaoAHCICommandHeader {
    uint16_t flags;
    uint16_t prdtl;
    uint32_t prdbc;
    uint64_t ctba;
    uint32_t reserved[4];
} QEMU_PACKED CangyaoAHCICommandHeader;

typedef struct CangyaoAHCIPRD {
    uint64_t dba;
    uint32_t reserved;
    uint32_t dbc;
} QEMU_PACKED CangyaoAHCIPRD;

#define GEM_NWCTRL 0x00
#define GEM_NWCTRL_MAN_PORT_EN 0x10
#define GEM_NWCTRL_LOOPBACK_LOCAL 0x02
#define GEM_NWCTRL_ENABLE_RECEIVE 0x04
#define GEM_NWCTRL_ENABLE_TRANSMIT 0x08
#define GEM_NWCTRL_TRANSMIT_START 0x200
#define GEM_NWCFG 0x04
#define GEM_NWCFG_PROMISC 0x10
#define GEM_RXQBASE 0x18
#define GEM_TXQBASE 0x1c
#define GEM_ISR 0x24
#define GEM_IER 0x28
#define GEM_PHYMNTNC 0x34
#define GEM_PHYMNTNC_OP_READ (2U << 28)
#define GEM_PHYMNTNC_PHY_ADDR(unsigned_addr) ((unsigned_addr) << 23)
#define GEM_PHYMNTNC_REG_ADDR(unsigned_addr) ((unsigned_addr) << 18)
#define GEM_PHY_ID1 2
#define GEM_TX_DESC_WRAP 0x40000000
#define GEM_TX_DESC_LAST 0x00008000
#define GEM_TX_DESC_USED 0x80000000
#define GEM_RX_DESC_WRAP 0x00000002
#define GEM_RX_DESC_OWNERSHIP 0x00000001

#define PCI_COMMAND 0x04
#define PCI_COMMAND_MEMORY 0x02
#define PCI_COMMAND_MASTER 0x04
#define PCI_BASE_ADDRESS_0 0x10
#define PCI_CAPABILITY_LIST 0x34
#define PCI_CAP_LIST_ID 0x00
#define PCI_CAP_LIST_NEXT 0x01
#define PCI_CAP_ID_MSI 0x05
#define PCI_MSI_FLAGS 0x02
#define PCI_MSI_FLAGS_ENABLE 0x0001
#define PCI_MSI_FLAGS_64BIT 0x0080
#define PCI_MSI_ADDRESS_LO 0x04
#define PCI_MSI_ADDRESS_HI 0x08
#define PCI_MSI_DATA_64 0x0c
#define EDU_IRQ_RAISE 0x60
#define EDU_IRQ_LOWER 0x64
#define EDU_DMA_SRC   0x80
#define EDU_DMA_DST   0x88
#define EDU_DMA_COUNT 0x90
#define EDU_DMA_CMD   0x98
#define EDU_DMA_START 0x40000
#define EDU_DMA_RUN   0x1
#define EDU_DMA_TO_PCI 0x2
#define EDU_DMA_IRQ   0x4

#define PCI_CAP_ID_MSIX 0x11
#define PCI_CAP_ID_VNDR 0x09

/* PCIe bridge / ECAM config-space constants */
#define PCI_VENDOR_ID        0x00
#define PCI_DEVICE_ID        0x02
#define PCI_HEADER_TYPE      0x0e
#define PCI_HEADER_TYPE_BRIDGE 0x01
#define PCI_PRIMARY_BUS      0x18
#define PCI_SECONDARY_BUS    0x19
#define PCI_SUBORDINATE_BUS  0x1a
#define PCI_MEMORY_BASE      0x20
#define PCI_MEMORY_LIMIT     0x22
#define PCI_CAP_ID_EXP       0x10
#define PCI_CAP_ID_ERR       0x03
#define PCI_INTERRUPT_PIN    0x3d
#define PCI_BASE_ADDRESS_SPACE        0x01
#define PCI_BASE_ADDRESS_SPACE_MEMORY 0x00
#define PCI_CLASS_DEVICE              0x0a
#define PCI_CLASS_DEVICE_BRIDGE       0x0604
#define PCI_VENDOR_ID_REDHAT 0x1b36
#define PCI_DEVICE_ID_REDHAT_PVPANIC 0x0011
#define PCI_MSIX_FLAGS  0x02
#define PCI_MSIX_FLAGS_TABLE_SIZE_MASK 0x07ff
#define PCI_MSIX_FLAGS_ENABLE 0x8000
#define PCI_MSIX_TABLE 0x04
#define PCI_MSIX_PBA   0x08
#define PCI_MSIX_ENTRY_ADDR_LO 0x00
#define PCI_MSIX_ENTRY_ADDR_HI 0x04
#define PCI_MSIX_ENTRY_DATA    0x08
#define PCI_MSIX_ENTRY_VECTOR_CTRL 0x0c

#define CANGYAO_PCI_EXT_CAP_ID(header) ((header) & 0xffff)
#define CANGYAO_PCI_EXT_CAP_NEXT(header) (((header) >> 20) & 0xffc)
#define CANGYAO_PCI_EXT_CAP_ID_ERR 0x0001
#define CANGYAO_PCI_EXT_CAP_ID_DPC 0x001d
#define CANGYAO_PCI_EXP_DEVCTL 0x08
#define CANGYAO_PCI_EXP_DEVCTL_CERE 0x0001
#define CANGYAO_PCI_EXP_DEVCTL_NFERE 0x0002
#define CANGYAO_PCI_EXP_DEVCTL_FERE 0x0004
#define CANGYAO_PCI_EXP_DEVCTL_URRE 0x0008
#define CANGYAO_PCI_ERR_UNCOR_STATUS 0x04
#define CANGYAO_PCI_ERR_UNCOR_DLP 0x00000010
#define CANGYAO_PCI_ERR_UNCOR_SDN 0x00000020
#define CANGYAO_PCI_ERR_UNCOR_UNSUP 0x00100000
#define CANGYAO_PCI_ERR_UNCOR_SEVER 0x0c
#define CANGYAO_PCI_ERR_COR_STATUS 0x10
#define CANGYAO_PCI_ERR_COR_BAD_TLP 0x00000040
#define CANGYAO_PCI_ERR_ROOT_COMMAND 0x2c
#define CANGYAO_PCI_ERR_ROOT_CMD_COR_EN 0x00000001
#define CANGYAO_PCI_ERR_ROOT_CMD_NONFATAL_EN 0x00000002
#define CANGYAO_PCI_ERR_ROOT_CMD_FATAL_EN 0x00000004
#define CANGYAO_PCI_ERR_ROOT_STATUS 0x30
#define CANGYAO_PCI_ERR_ROOT_COR_RCV 0x00000001
#define CANGYAO_PCI_ERR_ROOT_UNCOR_RCV 0x00000004
#define CANGYAO_PCI_ERR_ROOT_FIRST_FATAL 0x00000010
#define CANGYAO_PCI_ERR_ROOT_NONFATAL_RCV 0x00000020
#define CANGYAO_PCI_ERR_ROOT_FATAL_RCV 0x00000040
#define CANGYAO_PCI_ERR_ROOT_ERR_SRC 0x34
#define CANGYAO_PCI_BRIDGE_CONTROL 0x3e
#define CANGYAO_PCI_BRIDGE_CTL_SERR 0x0002
#define CANGYAO_PCI_EXP_LNKSTA 0x12
#define CANGYAO_PCI_EXP_LNKSTA_DLLLA 0x2000
#define CANGYAO_PCI_EXP_SLTCTL 0x18
#define CANGYAO_PCI_EXP_SLTSTA 0x1a
#define CANGYAO_PCI_EXP_SLTSTA_DLLSC 0x0100
#define CANGYAO_PCI_EXP_DPC_CAP 0x04
#define CANGYAO_PCI_EXP_DPC_CAP_RP_EXT 0x0020
#define CANGYAO_PCI_EXP_DPC_CAP_PIO_LOG_SIZE 0x0f00
#define CANGYAO_PCI_EXP_DPC_CTL 0x06
#define CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL 0x0001
#define CANGYAO_PCI_EXP_DPC_CTL_INT_EN 0x0008
#define CANGYAO_PCI_EXP_DPC_STATUS 0x08
#define CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER 0x0001
#define CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER_RSN_FE 0x0004
#define CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT 0x0008
#define CANGYAO_PCI_EXP_DPC_SOURCE_ID 0x0a

#define XHCI_LEN_REGS 0x4000
#define XHCI_CAPLENGTH   0x0000
#define XHCI_HCSPARAMS1  0x0004
#define XHCI_HCCPARAMS   0x0010
#define XHCI_DBOFF       0x0014
#define XHCI_RTSOFF      0x0018
#define XHCI_USBCMD      0x0040
#define XHCI_USBSTS      0x0044
#define XHCI_PAGESIZE    0x0048
#define XHCI_DNCTRL      0x0054
#define XHCI_CRCR_LO     0x0058
#define XHCI_CRCR_HI     0x005C
#define XHCI_DCBAAP_LO   0x0070
#define XHCI_DCBAAP_HI   0x0074
#define XHCI_CONFIG      0x0078
#define XHCI_PORTSC(n)   (0x0400 + (n) * 0x10)
#define XHCI_MFINDEX     0x1000
#define XHCI_IMAN(v)     (0x1020 + (v) * 0x20)
#define XHCI_IMOD(v)     (0x1024 + (v) * 0x20)
#define XHCI_ERSTSZ(v)   (0x1028 + (v) * 0x20)
#define XHCI_ERSTBA_LO(v) (0x1030 + (v) * 0x20)
#define XHCI_ERSTBA_HI(v) (0x1034 + (v) * 0x20)
#define XHCI_ERDP_LO(v)  (0x1038 + (v) * 0x20)
#define XHCI_ERDP_HI(v)  (0x103C + (v) * 0x20)
#define XHCI_DOORBELL    0x2000

#define XHCI_USBCMD_RS    (1 << 0)
#define XHCI_USBCMD_INTE  (1 << 2)
#define XHCI_USBCMD_HCRST (1 << 1)
#define XHCI_USBSTS_HCH   (1 << 0)
#define XHCI_USBSTS_EINT  (1 << 3)
#define XHCI_USBSTS_PCD   (1 << 4)
#define XHCI_CRCR_RCS     (1 << 0)
#define XHCI_CRCR_CS      (1 << 1)
#define XHCI_CRCR_CA      (1 << 2)
#define XHCI_CRCR_CRR     (1 << 3)
#define XHCI_IMAN_IP      (1 << 0)
#define XHCI_IMAN_IE      (1 << 1)
#define XHCI_ERDP_EHB     (1 << 3)

#define XHCI_TRB_C        (1 << 0)
#define XHCI_TRB_TYPE_SHIFT 10
#define XHCI_TRB_LK_TC    (1 << 1)
#define XHCI_CR_ENABLE_SLOT    9
#define XHCI_TR_LINK           6
#define XHCI_ER_COMMAND_COMPLETE 33
#define XHCI_EVENT_CC_SHIFT 24

/* PWM (sifive) register offsets */
#define PWM_CFG   0x000
#define PWM_IE    0x004
#define PWM_IP    0x008
#define PWM_CMP0  0x020

static void test_machine_create(void)
{
    QTestState *qts;
    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);
    qtest_quit(qts);
}

static void cangyao_assert_qemu_rejects(const char *machine_options,
                                        const char *cpu,
                                        const char *diagnostic)
{
    g_autofree char *dtb_path = NULL;
    g_autofree char *machine = NULL;
    g_autofree char *stderr_output = NULL;
    const char *argv[13];
    GError *error = NULL;
    gboolean spawned;
    int fd;
    int status;
    int argc = 0;

    fd = g_file_open_tmp("cangyao-reject-dtb-XXXXXX", &dtb_path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    close(fd);
    machine = g_strdup_printf("cangyao-rv64%s%s,dumpdtb=%s",
                              machine_options && *machine_options ? "," : "",
                              machine_options ? machine_options : "", dtb_path);
    argv[argc++] = qtest_qemu_binary(NULL);
    argv[argc++] = "-machine";
    argv[argc++] = machine;
    if (cpu) {
        argv[argc++] = "-cpu";
        argv[argc++] = cpu;
    }
    argv[argc++] = "-S";
    argv[argc++] = "-bios";
    argv[argc++] = "none";
    argv[argc++] = "-display";
    argv[argc++] = "none";
    argv[argc++] = "-serial";
    argv[argc++] = "none";
    argv[argc] = NULL;

    spawned = g_spawn_sync(NULL, (char **)argv, NULL, G_SPAWN_DEFAULT,
                           NULL, NULL, NULL, &stderr_output, &status, &error);
    g_unlink(dtb_path);
    g_assert_true(spawned);
    g_assert_no_error(error);
    g_assert_true(WIFEXITED(status));
    g_assert_cmpint(WEXITSTATUS(status), !=, 0);
    g_assert_nonnull(strstr(stderr_output, diagnostic));
}

static void test_machine_default_2g_ram_banks_and_padding(void)
{
    const uint64_t low_ram = CANGYAO_RAM_BASE + 0x1000;
    const uint64_t high_ram = 0x100000000ULL + 0x1000;
    const uint64_t padding = 0xfe2b0200ULL;
    const uint32_t low_value = 0x1379a5c3;
    const uint32_t high_value = 0x2468ace0;
    const uint32_t padding_value = 0x5a3cc3a5;
    QTestState *qts = qtest_initf(
        "-machine cangyao-rv64 -m 2G -S -nographic");

    g_assert_nonnull(qts);
    qtest_writel(qts, low_ram, low_value);
    g_assert_cmphex(qtest_readl(qts, low_ram), ==, low_value);
    qtest_writel(qts, high_ram, high_value);
    g_assert_cmphex(qtest_readl(qts, high_ram), ==, high_value);

    /* Qtest checks that the padding is not an ordinary writable RAM alias. */
    qtest_writel(qts, padding, padding_value);
    g_assert_cmphex(qtest_readl(qts, padding), !=, padding_value);
    qtest_quit(qts);
}

static void test_machine_rejects_usb_off(void)
{
    cangyao_assert_qemu_rejects("usb=off", NULL, "usb=off");
}

static void test_machine_cpu_selection_contract(void)
{
    QTestState *qts;
    QDict *response;
    QList *cpus;
    QObject *entry;
    unsigned int cpu_count = 0;
    qts = qtest_initf("-machine cangyao-rv64 -cpu cangyao-big "
                      "-S -nographic");
    response = qtest_qmp(qts, "{ 'execute': 'query-cpus-fast' }");
    cpus = qdict_get_qlist(response, "return");
    g_assert_nonnull(cpus);
    while ((entry = qlist_pop(cpus))) {
        QDict *cpu = qobject_to(QDict, entry);
        const char *cpu_type = qdict_get_str(cpu, "qom-type");
        int cpu_index = qdict_get_int(cpu, "cpu-index");

        if (cpu_index < CANGYAO_BIG_HARTS) {
            g_assert_cmpstr(cpu_type, ==, "cangyao-big-riscv-cpu");
        } else if (cpu_index < CANGYAO_NUM_CPUS) {
            g_assert_cmpstr(cpu_type, ==, "cangyao-little-riscv-cpu");
        } else {
            g_assert_cmpstr(cpu_type, ==, "rv32i-riscv-cpu");
        }
        cpu_count++;
        qobject_unref(entry);
    }
    qobject_unref(response);
    g_assert_cmpuint(cpu_count, ==, CANGYAO_TOTAL_CPUS);
    qtest_quit(qts);

    cangyao_assert_qemu_rejects("", "rv64", "rv64");
}

static void test_machine_dt_compatible_override(void)
{
    g_autofree char *dtb_path = NULL;
    g_autofree char *machine = NULL;
    const char *compatible = "review-sentinel-cangyao";
    const char *argv[10];
    GError *error = NULL;
    g_autofree char *stderr_output = NULL;
    g_autofree char *dtb = NULL;
    gsize dtb_size;
    gboolean spawned;
    gboolean dtb_read = FALSE;
    int fd;
    int status;

    fd = g_file_open_tmp("cangyao-dtb-XXXXXX", &dtb_path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    close(fd);
    machine = g_strdup_printf("cangyao-rv64,dt-compatible=%s,dumpdtb=%s",
                              compatible, dtb_path);
    argv[0] = qtest_qemu_binary(NULL);
    argv[1] = "-machine";
    argv[2] = machine;
    argv[3] = "-bios";
    argv[4] = "none";
    argv[5] = "-display";
    argv[6] = "none";
    argv[7] = "-serial";
    argv[8] = "none";
    argv[9] = NULL;
    spawned = g_spawn_sync(NULL, (char **)argv, NULL, G_SPAWN_DEFAULT,
                           NULL, NULL, NULL, &stderr_output, &status, &error);
    if (spawned && !error) {
        dtb_read = g_file_get_contents(dtb_path, &dtb, &dtb_size, &error);
    }
    g_unlink(dtb_path);
    g_assert_true(spawned);
    g_assert_no_error(error);
    g_assert_true(WIFEXITED(status));
    g_assert_cmpint(WEXITSTATUS(status), ==, 0);
    g_assert_true(dtb_read);
    g_assert_no_error(error);
    g_assert_cmpint(fdt_check_header(dtb), ==, 0);
    {
        int compatible_len;
        const char *dt_compatible = fdt_getprop(dtb, 0, "compatible",
                                                &compatible_len);

        g_assert_nonnull(dt_compatible);
        g_assert_cmpint(compatible_len, ==, strlen(compatible) + 1);
        g_assert_cmpstr(dt_compatible, ==, compatible);
    }
}

static char *cangyao_mgmt_create_firmware(const uint32_t *instructions,
                                           size_t count)
{
    g_autofree uint32_t *image = g_new(uint32_t, count);
    char *path = NULL;
    GError *error = NULL;
    int fd;

    for (size_t i = 0; i < count; i++) {
        image[i] = cpu_to_le32(instructions[i]);
    }
    fd = g_file_open_tmp("cangyao-mgmt-XXXXXX.bin", &path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(qemu_write_full(fd, image, count * sizeof(*image)), ==,
                    count * sizeof(*image));
    close(fd);
    return path;
}

static void cangyao_mgmt_wait_for(QTestState *qts, uint64_t address,
                                   uint32_t mask, uint32_t expected)
{
    for (unsigned int i = 0; i < 10000; i++) {
        if ((qtest_readl(qts, address) & mask) == expected) {
            return;
        }
        g_usleep(100);
    }
    g_assert_cmphex(qtest_readl(qts, address) & mask, ==, expected);
}

static void test_machine_version_contract(void)
{
    const uint64_t rp0_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    QTestState *qts;
    QDict *response;
    QList *machines;
    const QListEntry *entry;
    bool found = false;
    bool found_legacy = false;

    qts = qtest_initf("-machine cangyao-rv64-1.2 -S -nographic");
    g_assert_nonnull(qts);
    g_assert_cmphex(qtest_readw(qts, rp0_ecam + PCI_VENDOR_ID), ==,
                    PCI_VENDOR_ID_REDHAT);
    g_assert_cmphex(qtest_readw(qts, rp0_ecam + PCI_DEVICE_ID), ==, 0x000c);

    response = qtest_qmp(qts, "{ 'execute': 'query-machines' }");
    machines = qdict_get_qlist(response, "return");
    g_assert_nonnull(machines);
    for (entry = qlist_first(machines); entry; entry = qlist_next(entry)) {
        QDict *machine = qobject_to(QDict, qlist_entry_obj(entry));
        const char *name = qdict_get_try_str(machine, "name");

        if (g_strcmp0(name, "cangyao-rv64-1.2") == 0) {
            g_assert_null(qdict_get_try_str(machine, "alias"));
            found_legacy = true;
        }
        if (g_strcmp0(name, "cangyao-rv64-1.3") == 0) {
            g_assert_cmpstr(qdict_get_try_str(machine, "alias"), ==,
                            "cangyao-rv64");
            found = true;
        }
    }
    g_assert_true(found);
    g_assert_true(found_legacy);
    qobject_unref(response);
    qtest_quit(qts);

    qts = qtest_initf("-machine cangyao-rv64-1.1 -S -nographic");
    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command', "
        "  'arguments': { 'command-line': 'info qtree' } }");
    g_assert_null(strstr(qdict_get_str(response, "return"),
                         "cangyao-mgmt"));
    g_assert_nonnull(strstr(qdict_get_str(response, "return"), "pca9552"));
    qobject_unref(response);
    qtest_quit(qts);

    qts = qtest_initf("-machine cangyao-rv64-1.0 -S -nographic");
    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command', "
        "  'arguments': { 'command-line': 'info qtree' } }");
    g_assert_null(strstr(qdict_get_str(response, "return"), "pca9552"));
    qobject_unref(response);
    qtest_quit(qts);
}

static void test_application_harts_reset_to_rom(void)
{
    QTestState *qts = qtest_initf("-machine cangyao-rv64 -S -nographic");

    qtest_writel(qts, CANGYAO_RAM_BASE, 0x51a7e123);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RAM_BASE), ==, 0x51a7e123);

    qtest_writel(qts, CANGYAO_RAM_BASE, 0x51a7e123);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RAM_BASE), ==, 0x51a7e123);

    for (unsigned int reset = 0; reset < 2; reset++) {
        if (reset) {
            qtest_system_reset(qts);
        }
        for (unsigned int hart = 0; hart < CANGYAO_NUM_CPUS; hart++) {
            QDict *response = qtest_qmp(qts,
                "{ 'execute': 'human-monitor-command', 'arguments': {"
                " 'command-line': 'info registers', 'cpu-index': %u } }",
                hart);
            const char *registers = qdict_get_str(response, "return");
            const char *pc = strstr(registers, " pc ");
            uint64_t value;

            g_assert_nonnull(pc);
            g_assert_cmpint(sscanf(pc, " pc %" SCNx64, &value), ==, 1);
            g_assert_cmphex(value, ==, 0);
            qobject_unref(response);
        }
    }
    qtest_quit(qts);
}

static void test_p0_topology(void)
{
    QTestState *qts;
    QDict *response;
    QList *cpus;
    QObject *entry;
    bool seen[CANGYAO_TOTAL_CPUS] = {};
    unsigned int cpu_count = 0;
    unsigned int hart;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts, "{ 'execute': 'query-cpus-fast' }");
    g_assert(qdict_haskey(response, "return"));
    cpus = qdict_get_qlist(response, "return");
    g_assert_nonnull(cpus);

    while ((entry = qlist_pop(cpus))) {
        QDict *cpu = qobject_to(QDict, entry);
        int cpu_index = qdict_get_int(cpu, "cpu-index");
        const char *cpu_type = qdict_get_str(cpu, "qom-type");

        g_assert_cmpint(cpu_index, >=, 0);
        g_assert_cmpint(cpu_index, <, CANGYAO_TOTAL_CPUS);
        g_assert_false(seen[cpu_index]);
        if (cpu_index < CANGYAO_BIG_HARTS) {
            g_assert_cmpstr(cpu_type, ==, "cangyao-big-riscv-cpu");
        } else if (cpu_index < CANGYAO_NUM_CPUS) {
            g_assert_cmpstr(cpu_type, ==, "cangyao-little-riscv-cpu");
        } else {
            g_assert_cmpstr(cpu_type, ==, "rv32i-riscv-cpu");
        }
        seen[cpu_index] = true;
        cpu_count++;
        qobject_unref(entry);
    }
    qobject_unref(response);
    g_assert_cmpuint(cpu_count, ==, CANGYAO_TOTAL_CPUS);

    for (hart = 0; hart < CANGYAO_NUM_CPUS; hart++) {
        qtest_writel(qts, CANGYAO_ACLINT_BASE + hart * sizeof(uint32_t), 1);
        g_assert_cmphex(qtest_readl(qts,
                                    CANGYAO_ACLINT_BASE +
                                    hart * sizeof(uint32_t)), ==, 1);
        qtest_writel(qts, CANGYAO_ACLINT_BASE + hart * sizeof(uint32_t), 0);

        (void)qtest_readl(qts, CANGYAO_IMSIC_M_BASE +
                          hart * CANGYAO_IMSIC_M_HART_SIZE);
        (void)qtest_readl(qts, CANGYAO_IMSIC_S_BASE +
                          hart * CANGYAO_IMSIC_S_HART_SIZE);
    }

    (void)qtest_readl(qts, CANGYAO_APLIC_M_BASE);
    (void)qtest_readl(qts, CANGYAO_APLIC_S_BASE);
    qtest_quit(qts);
}

static void test_uart0_aplic_source(void)
{
    QTestState *qts;
    uint32_t pending_offset = APLIC_SETIP_BASE +
                              (CANGYAO_UART0_IRQ / 32) * sizeof(uint32_t);
    uint32_t pending_mask = 1u << (CANGYAO_UART0_IRQ % 32);

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SOURCECFG_BASE +
                 (CANGYAO_UART0_IRQ - 1) * sizeof(uint32_t),
                 APLIC_SOURCECFG_SM_LEVEL_HIGH);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SETIENUM,
                 CANGYAO_UART0_IRQ);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0x02);

    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_M_BASE + pending_offset) &
                    pending_mask, ==, pending_mask);

    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_CLRIPNUM,
                 CANGYAO_UART0_IRQ);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_M_BASE + pending_offset) &
                    pending_mask, ==, 0);
    qtest_quit(qts);
}

static void test_p1_aplic_delegation_mask(void)
{
    QTestState *qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    uint32_t source = CANGYAO_UART0_IRQ;
    uint32_t cfg = APLIC_SOURCECFG_BASE + (source - 1) * sizeof(uint32_t);
    uint32_t word = (source / 32) * sizeof(uint32_t);
    uint32_t mask = 1u << (source % 32);

    qtest_writel(qts, CANGYAO_APLIC_S_BASE + cfg,
                 APLIC_SOURCECFG_SM_LEVEL_HIGH);
    /* Child 1 does not exist: it must not alias the supervisor domain. */
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + cfg,
                 APLIC_SOURCECFG_DELEGATE_CHILD0 | 1);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0x02);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0);

    qtest_writel(qts, CANGYAO_APLIC_M_BASE + cfg,
                 APLIC_SOURCECFG_DELEGATE_CHILD0);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0x02);
    /* Masking delivery does not discard an active source's pending bit. */
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIE_BASE + word) & mask, ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, mask);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_M_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIENUM, source);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIE_BASE + word) & mask, ==, mask);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIENUM, source);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIE_BASE + word) & mask, ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, mask);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);

    /* Revoke delegation while the line is low, then exercise a new edge. */
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + cfg,
                 APLIC_SOURCECFG_SM_LEVEL_HIGH);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0x02);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_M_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, mask);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SETIENUM, source);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + cfg, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_M_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_M_BASE +
                                APLIC_SETIE_BASE + word) & mask, ==, 0);
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_IER, 0);
    qtest_quit(qts);
}

static uint64_t cangyao_i2c_base(unsigned int index)
{
    if (index == 0) {
        return CANGYAO_I2C0_BASE;
    }
    if (index <= 5) {
        return CANGYAO_I2C1_BASE + (index - 1) * 0x1000ULL;
    }
    return 0xfec80000ULL + (index - 6) * 0x1000ULL;
}

static uint64_t cangyao_spi_base(unsigned int index)
{
    if (index < 5) {
        return CANGYAO_SPI0_BASE + index * 0x1000ULL;
    }
    return CANGYAO_SPI5_BASE;
}

static uint64_t cangyao_gpio_base(unsigned int index)
{
    if (index == 0) {
        return CANGYAO_GPIO0_BASE;
    }
    return CANGYAO_GPIO1_BASE + (index - 1) * 0x1000ULL;
}

static void cangyao_aplic_configure_source(QTestState *qts, uint32_t source)
{
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SOURCECFG_BASE +
                 (source - 1) * sizeof(uint32_t),
                 APLIC_SOURCECFG_DELEGATE_CHILD0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_SOURCECFG_BASE +
                 (source - 1) * sizeof(uint32_t),
                 APLIC_SOURCECFG_SM_LEVEL_HIGH);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIENUM, source);
}

static void cangyao_aplic_assert_pending(QTestState *qts, uint32_t source)
{
    uint32_t offset = APLIC_SETIP_BASE +
                      (source / 32) * sizeof(uint32_t);
    uint32_t mask = 1u << (source % 32);

    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + offset) & mask,
                    ==, mask);
}

static void test_p5_management_topology_sram(void)
{
    const uint64_t control_base[] = {
        CANGYAO_MGMT_PMU_CTRL_BASE,
        CANGYAO_MGMT_DDR_CTRL_BASE,
        CANGYAO_MGMT_NPU_CTRL_BASE,
    };
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    for (unsigned int domain = 0; domain < CANGYAO_NUM_MGMT_CPUS;
         domain++) {
        g_assert_cmphex(qtest_readl(qts, control_base[domain]), ==, domain);
        g_assert_cmphex(qtest_readl(qts, control_base[domain] +
                                    CANGYAO_MGMT_REG_STATUS), ==,
                        CANGYAO_MGMT_STATUS_RESET_HELD);
        g_assert_cmphex(qtest_readl(qts, control_base[domain] +
                                    CANGYAO_MGMT_REG_ENTRY), ==,
                        CANGYAO_MGMT_SRAM_BASE + domain * 0x4000);
        g_assert_cmphex(qtest_readl(qts, control_base[domain] +
                                    CANGYAO_MGMT_REG_FW_SIZE), ==, 0);
        g_assert_cmphex(qtest_readl(qts, control_base[domain] +
                                    CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                        CANGYAO_MGMT_RESET_POWER_ON);
        qtest_writel(qts, CANGYAO_MGMT_SRAM_BASE + domain * 0x4000,
                     0x5a000000U | domain);
    }
    for (unsigned int domain = 0; domain < CANGYAO_NUM_MGMT_CPUS;
         domain++) {
        g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_SRAM_BASE +
                                    domain * 0x4000), ==,
                        0x5a000000U | domain);
    }

    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_START);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==,
                    CANGYAO_MGMT_STATUS_RESET_HELD |
                    CANGYAO_MGMT_STATUS_FAULT);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_FAULT);
    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_RESET);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                           CANGYAO_MGMT_REG_STATUS,
                           CANGYAO_MGMT_STATUS_RESET_HELD |
                           CANGYAO_MGMT_STATUS_FAULT,
                           CANGYAO_MGMT_STATUS_RESET_HELD);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_SOFTWARE);
    qtest_quit(qts);
}

static void test_p5_management_firmware_size(const void *opaque)
{
    static const char * const domains[] = { "pmu", "ddr", "npu" };
    const uint64_t control_base[] = {
        CANGYAO_MGMT_PMU_CTRL_BASE,
        CANGYAO_MGMT_DDR_CTRL_BASE,
        CANGYAO_MGMT_NPU_CTRL_BASE,
    };
    size_t size = GPOINTER_TO_UINT(opaque);
    g_autofree uint8_t *image = g_malloc(MAX(size, 1));
    g_autofree uint8_t *actual = g_malloc(MAX(size, 1));

    for (size_t i = 0; i < size; i++) {
        image[i] = i * 37 + 1;
    }
    for (unsigned int domain = 0; domain < ARRAY_SIZE(domains); domain++) {
        g_autofree char *path = NULL;
        g_autofree char *quoted_path = NULL;
        GError *error = NULL;
        int fd = g_file_open_tmp("cangyao-mgmt-size-XXXXXX", &path, &error);

        g_assert_no_error(error);
        g_assert_cmpint(qemu_write_full(fd, image, size), ==, size);
        close(fd);
        quoted_path = g_shell_quote(path);

        if (size == 0 || size > 0x4000) {
            g_autofree char *dtb_path = g_strconcat(path, ".dtb", NULL);
            g_autofree char *machine = g_strdup_printf(
                "cangyao-rv64,%s-firmware=%s,dumpdtb=%s",
                domains[domain], path, dtb_path);
            g_autofree char *err = NULL;
            g_autofree char *expected = g_strdup_printf(
                "%s management firmware", domains[domain]);
            const char *argv[] = {
                qtest_qemu_binary(NULL), "-machine", machine,
                "-accel", "tcg", "-S", "-bios", "none",
                "-display", "none", "-serial", "none", NULL,
            };
            int status;

            g_assert_true(g_spawn_sync(NULL, (char **)argv, NULL,
                                      G_SPAWN_DEFAULT, NULL, NULL, NULL,
                                      &err, &status, &error));
            g_assert_no_error(error);
            unlink(path);
            unlink(dtb_path);
            g_test_message("%s firmware size %zu: wait status %d, stderr: %s",
                           domains[domain], size, status, err);
            g_assert_true(WIFEXITED(status));
            g_assert_cmpint(WEXITSTATUS(status), ==, EXIT_FAILURE);
            g_assert_nonnull(strstr(err, expected));
            g_assert_nonnull(strstr(err, path));
        } else {
            QTestState *qts = qtest_initf(
                "-machine cangyao-rv64,%s-firmware=%s "
                "-S -bios none -nographic", domains[domain], quoted_path);

            qtest_memread(qts, CANGYAO_MGMT_SRAM_BASE + domain * 0x4000,
                          actual, size);
            g_assert_cmpmem(actual, size, image, size);
            g_assert_cmpuint(qtest_readl(qts, control_base[domain] +
                                        CANGYAO_MGMT_REG_FW_SIZE), ==, size);
            g_assert_cmphex(qtest_readl(qts, control_base[domain] +
                                       CANGYAO_MGMT_REG_STATUS), ==,
                            CANGYAO_MGMT_STATUS_RESET_HELD |
                            CANGYAO_MGMT_STATUS_FW_LOADED);
            qtest_quit(qts);
            unlink(path);
        }
    }
}

static void test_p5_management_pmu_boot_reset(void)
{
    const uint32_t firmware[] = {
        RV_LUI(5, CANGYAO_MGMT_PMU_CTRL_BASE),
        RV_LUI(6, CANGYAO_MGMT_BOOT_OK),
        RV_ADDI(6, 6, 1),
        RV_SW(6, 5, CANGYAO_MGMT_REG_BOOT_STATUS),
        RV_JAL_ZERO,
    };
    g_autofree char *path = cangyao_mgmt_create_firmware(
        firmware, ARRAY_SIZE(firmware));
    g_autofree char *quoted_path = g_shell_quote(path);
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64,pmu-firmware=%s "
                      "-accel tcg -S -bios none -nographic", quoted_path);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_SRAM_BASE), ==,
                    firmware[0]);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_FW_SIZE), ==,
                    sizeof(firmware));
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==,
                    CANGYAO_MGMT_STATUS_RESET_HELD |
                    CANGYAO_MGMT_STATUS_FW_LOADED);

    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_START);
    qtest_qmp_assert_success(qts, "{ 'execute': 'cont' }");
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                           CANGYAO_MGMT_REG_BOOT_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_BOOT_OK);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==,
                    CANGYAO_MGMT_STATUS_RUNNING |
                    CANGYAO_MGMT_STATUS_FW_LOADED |
                    CANGYAO_MGMT_STATUS_BOOTED);

    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_RESET);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                           CANGYAO_MGMT_REG_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_STATUS_RESET_HELD |
                           CANGYAO_MGMT_STATUS_FW_LOADED);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_BOOT_STATUS), ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_SOFTWARE);
    qtest_quit(qts);
    unlink(path);
}

static void test_p5_management_nondefault_entry(void)
{
    const uint64_t counter = CANGYAO_MGMT_SRAM_BASE + 0x1000;
    const uint64_t default_entry = CANGYAO_MGMT_SRAM_BASE;
    const uint64_t custom_entry = default_entry + 0x0c;
    const uint32_t firmware[] = {
        RV_LUI(5, counter),
        RV_ADDI(6, 0, 1),
        RV_SW(6, 5, 0),
        RV_LUI(5, counter),
        RV_ADDI(6, 0, 2),
        RV_SW(6, 5, 0),
        RV_LUI(5, CANGYAO_MGMT_PMU_CTRL_BASE),
        RV_LUI(6, CANGYAO_MGMT_BOOT_OK),
        RV_ADDI(6, 6, 1),
        RV_SW(6, 5, CANGYAO_MGMT_REG_BOOT_STATUS),
        RV_JAL_ZERO,
    };
    g_autofree char *path = cangyao_mgmt_create_firmware(
        firmware, ARRAY_SIZE(firmware));
    g_autofree char *quoted_path = g_shell_quote(path);
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64,pmu-firmware=%s "
                      "-accel tcg -S -bios none -nographic", quoted_path);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_ENTRY), ==, default_entry);

    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE + CANGYAO_MGMT_REG_ENTRY,
                 custom_entry + 2);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_ENTRY), ==, default_entry);
    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE + CANGYAO_MGMT_REG_ENTRY,
                 custom_entry);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_ENTRY), ==, custom_entry);

    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                 CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_START);
    qtest_qmp_assert_success(qts, "{ 'execute': 'cont' }");
    cangyao_mgmt_wait_for(qts, counter, UINT32_MAX, 2);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                           CANGYAO_MGMT_REG_BOOT_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_BOOT_OK);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==,
                    CANGYAO_MGMT_STATUS_RUNNING |
                    CANGYAO_MGMT_STATUS_FW_LOADED |
                    CANGYAO_MGMT_STATUS_BOOTED);

    qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                 CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_RESET);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                           CANGYAO_MGMT_REG_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_STATUS_RESET_HELD |
                           CANGYAO_MGMT_STATUS_FW_LOADED);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_ENTRY), ==, custom_entry);

    qtest_system_reset(qts);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_ENTRY), ==, default_entry);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==,
                    CANGYAO_MGMT_STATUS_RESET_HELD |
                    CANGYAO_MGMT_STATUS_FW_LOADED);
    qtest_quit(qts);
    unlink(path);
}

static void test_p5_management_reset_storm(void)
{
    const uint32_t firmware[] = { RV_JAL_ZERO };
    const uint32_t reset_status = CANGYAO_MGMT_STATUS_RESET_HELD |
                                  CANGYAO_MGMT_STATUS_FW_LOADED;
    g_autofree char *path = cangyao_mgmt_create_firmware(
        firmware, ARRAY_SIZE(firmware));
    g_autofree char *quoted_path = g_shell_quote(path);
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64,pmu-firmware=%s "
                      "-accel tcg -S -bios none -nographic", quoted_path);
    for (unsigned int i = 0; i < 64; i++) {
        qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                     CANGYAO_MGMT_REG_FAULT, 0x55);
        qtest_writel(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                     CANGYAO_MGMT_REG_CONTROL,
                     CANGYAO_MGMT_CONTROL_RECOVER);
    }
    qtest_system_reset(qts);
    for (unsigned int i = 0; i < 1000; i++) {
        g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                    CANGYAO_MGMT_REG_STATUS), ==,
                        reset_status);
        g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                    CANGYAO_MGMT_REG_FAULT), ==, 0);
        g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                    CANGYAO_MGMT_REG_RECOVERY_COUNT), ==, 0);
        g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_PMU_CTRL_BASE +
                                    CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                        CANGYAO_MGMT_RESET_POWER_ON);
        g_usleep(100);
    }
    qtest_quit(qts);
    unlink(path);
}

static void test_p5_management_ddr_mailbox(void)
{
    const uint32_t firmware[] = {
        RV_LUI(5, CANGYAO_MGMT_MAILBOX_BASE + 0x1000),
        RV_LW(6, 5, CANGYAO_MGMT_MBOX_REQUEST),
        RV_LW(7, 5, CANGYAO_MGMT_MBOX_ARG0),
        RV_ADD(6, 6, 7),
        RV_SW(6, 5, CANGYAO_MGMT_MBOX_RESPONSE),
        RV_ADDI(7, 0, 1),
        RV_SW(7, 5, CANGYAO_MGMT_MBOX_ACK),
        RV_LUI(5, CANGYAO_MGMT_DDR_CTRL_BASE),
        RV_LUI(6, CANGYAO_MGMT_BOOT_OK),
        RV_ADDI(6, 6, 1),
        RV_SW(6, 5, CANGYAO_MGMT_REG_BOOT_STATUS),
        RV_JAL_ZERO,
    };
    const uint64_t mailbox = CANGYAO_MGMT_MAILBOX_BASE + 0x1000;
    g_autofree char *path = cangyao_mgmt_create_firmware(
        firmware, ARRAY_SIZE(firmware));
    g_autofree char *quoted_path = g_shell_quote(path);
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64,ddr-firmware=%s "
                      "-accel tcg -S -bios none -nographic", quoted_path);
    cangyao_aplic_configure_source(qts, CANGYAO_MGMT_IRQ + 1);
    qtest_writel(qts, CANGYAO_MGMT_DDR_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_START);
    qtest_writel(qts, mailbox + CANGYAO_MGMT_MBOX_REQUEST, 0x41);
    qtest_writel(qts, mailbox + CANGYAO_MGMT_MBOX_ARG0, 0x101);
    qtest_writel(qts, mailbox + CANGYAO_MGMT_MBOX_DOORBELL, 1);
    g_assert_cmphex(qtest_readl(qts, mailbox + CANGYAO_MGMT_MBOX_STATUS), ==,
                    CANGYAO_MGMT_MBOX_REQUEST_PENDING);

    qtest_qmp_assert_success(qts, "{ 'execute': 'cont' }");
    /*
     * The firmware writes RESPONSE (sets VALID) and ACK (clears
     * REQUEST_PENDING) as two separate stores, so a poll can observe the
     * transitional status VALID|REQUEST_PENDING.  Wait for both stores to
     * land instead of asserting on the intermediate value.
     */
    cangyao_mgmt_wait_for(qts, mailbox + CANGYAO_MGMT_MBOX_STATUS,
                           CANGYAO_MGMT_MBOX_RESPONSE_VALID |
                           CANGYAO_MGMT_MBOX_REQUEST_PENDING,
                           CANGYAO_MGMT_MBOX_RESPONSE_VALID);
    g_assert_cmphex(qtest_readl(qts, mailbox + CANGYAO_MGMT_MBOX_RESPONSE),
                    ==, 0x142);
    g_assert_cmphex(qtest_readl(qts, mailbox + CANGYAO_MGMT_MBOX_STATUS), ==,
                    CANGYAO_MGMT_MBOX_RESPONSE_VALID);
    cangyao_aplic_assert_pending(qts, CANGYAO_MGMT_IRQ + 1);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_DDR_CTRL_BASE +
                           CANGYAO_MGMT_REG_BOOT_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_BOOT_OK);
    qtest_writel(qts, mailbox + CANGYAO_MGMT_MBOX_ACK, 2);
    g_assert_cmphex(qtest_readl(qts, mailbox + CANGYAO_MGMT_MBOX_STATUS), ==,
                    0);
    qtest_quit(qts);
    unlink(path);
}

static void test_p5_management_npu_failure_recovery(void)
{
    const uint64_t counter = CANGYAO_MGMT_SRAM_BASE + 0xc000;
    const uint32_t firmware[] = {
        RV_LUI(5, CANGYAO_MGMT_SRAM_BASE + 0xc000),
        RV_LW(6, 5, 0),
        RV_ADDI(6, 6, 1),
        RV_SW(6, 5, 0),
        RV_LUI(5, CANGYAO_MGMT_NPU_CTRL_BASE),
        RV_LUI(6, CANGYAO_MGMT_BOOT_OK),
        RV_ADDI(6, 6, 1),
        RV_SW(6, 5, CANGYAO_MGMT_REG_BOOT_STATUS),
        RV_JAL_ZERO,
    };
    g_autofree char *path = cangyao_mgmt_create_firmware(
        firmware, ARRAY_SIZE(firmware));
    g_autofree char *quoted_path = g_shell_quote(path);
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64,npu-firmware=%s "
                      "-accel tcg -S -bios none -nographic", quoted_path);
    qtest_writel(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_START);
    qtest_qmp_assert_success(qts, "{ 'execute': 'cont' }");
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                           CANGYAO_MGMT_REG_BOOT_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_BOOT_OK);
    g_assert_cmphex(qtest_readl(qts, counter), ==, 1);

    qtest_writel(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                  CANGYAO_MGMT_REG_FAULT, 0x55);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                           CANGYAO_MGMT_REG_STATUS,
                           CANGYAO_MGMT_STATUS_RESET_HELD |
                           CANGYAO_MGMT_STATUS_FAULT,
                           CANGYAO_MGMT_STATUS_RESET_HELD |
                           CANGYAO_MGMT_STATUS_FAULT);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                                CANGYAO_MGMT_REG_FAULT), ==, 0x55);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_FAULT);

    qtest_writel(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                  CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_RECOVER);
    cangyao_mgmt_wait_for(qts, counter, UINT32_MAX, 2);
    cangyao_mgmt_wait_for(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                           CANGYAO_MGMT_REG_BOOT_STATUS, UINT32_MAX,
                           CANGYAO_MGMT_BOOT_OK);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RECOVERY_COUNT), ==, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_RECOVERY);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_MGMT_NPU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==,
                    CANGYAO_MGMT_STATUS_RUNNING |
                    CANGYAO_MGMT_STATUS_FW_LOADED |
                    CANGYAO_MGMT_STATUS_BOOTED);
    qtest_quit(qts);
    unlink(path);
}

static void test_p1_instance_registers(void)
{
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 1; index < CANGYAO_NUM_UART; index++) {
        uint64_t base = CANGYAO_UART1_BASE + (index - 1) * 0x1000ULL;

        qtest_writeb(qts, base + UART_SCR, index);
        g_assert_cmphex(qtest_readb(qts, base + UART_SCR), ==, index);
    }

    for (index = 0; index < CANGYAO_NUM_I2C; index++) {
        uint64_t base = cangyao_i2c_base(index);

        qtest_writel(qts, base + I2C_IFDR, index + 1);
        g_assert_cmphex(qtest_readl(qts, base + I2C_IFDR), ==, index + 1);
    }

    for (index = 0; index < CANGYAO_NUM_SPI; index++) {
        (void)qtest_readl(qts, cangyao_spi_base(index) + SPICR0);
        (void)qtest_readl(qts, cangyao_spi_base(index) + SPICSR);
    }

    for (index = 0; index < CANGYAO_NUM_WDT; index++) {
        uint64_t base = CANGYAO_WDT0_BASE + index * 0x1000ULL;

        qtest_writel(qts, base + WDTLOAD, 0x100 + index);
        g_assert_cmphex(qtest_readl(qts, base + WDTLOAD), ==, 0x100 + index);
    }

    for (index = 0; index < CANGYAO_NUM_TIMER; index++) {
        uint64_t base = CANGYAO_TIMER0_BASE + index * 0x1000ULL;

        qtest_writel(qts, base + TIMER_RELOAD, index + 1);
        g_assert_cmphex(qtest_readl(qts, base + TIMER_RELOAD), ==, index + 1);
    }

    for (index = 0; index < CANGYAO_NUM_GPIO; index++) {
        uint64_t base = cangyao_gpio_base(index);

        qtest_writel(qts, base + GPIO_OUTPUT_EN, 1);
        g_assert_cmphex(qtest_readl(qts, base + GPIO_OUTPUT_EN), ==, 1);
    }

    for (index = 0; index < CANGYAO_NUM_PWM; index++) {
        uint64_t base = index < 4 ? CANGYAO_PWM0_BASE + index * 0x1000ULL :
                                   0xfebd0000ULL + (index - 4) * 0x1000ULL;

        qtest_writel(qts, base + PWM_CMP0, 0x100 + index);
        g_assert_cmphex(qtest_readl(qts, base + PWM_CMP0), ==, 0x100 + index);
    }

    (void)qtest_readl(qts, CANGYAO_TSADC_BASE);
    (void)qtest_readl(qts, CANGYAO_ADC0_BASE);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RTC_BASE + 0x0c), ==, 1);
    (void)qtest_readl(qts, CANGYAO_SIFIVE_TEST_BASE);
    qtest_quit(qts);
}

static void test_p1_uart_timer_aplic_sources(void)
{
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -nographic");
    g_assert_nonnull(qts);

    for (index = 1; index < CANGYAO_NUM_UART; index++) {
        uint32_t source = CANGYAO_UART1_IRQ + index - 1;
        uint64_t base = CANGYAO_UART1_BASE + (index - 1) * 0x1000ULL;

        cangyao_aplic_configure_source(qts, source);
        qtest_writeb(qts, base + UART_IER, 0x02);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writeb(qts, base + UART_IER, 0);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    for (index = 0; index < CANGYAO_NUM_TIMER; index++) {
        uint32_t source = CANGYAO_TIMER0_IRQ + index;
        uint64_t base = CANGYAO_TIMER0_BASE + index * 0x1000ULL;

        cangyao_aplic_configure_source(qts, source);
        qtest_writel(qts, base + TIMER_RELOAD, 1);
        qtest_writel(qts, base + TIMER_CTRL,
                     TIMER_CTRL_EN | TIMER_CTRL_IRQEN);
        qtest_clock_step(qts, 1000);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writel(qts, base + TIMER_CTRL, 0);
        qtest_writel(qts, base + TIMER_INTSTATUS, 1);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    qtest_quit(qts);
}

static void test_p1_spi_wdt_aplic_sources(void)
{
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < CANGYAO_NUM_SPI; index++) {
        uint32_t source = CANGYAO_SPI0_IRQ + index;
        uint64_t base = cangyao_spi_base(index);

        cangyao_aplic_configure_source(qts, source);
        qtest_writel(qts, base + SPIIMSC, SPI_INT_TX);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writel(qts, base + SPIIMSC, 0);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    for (index = 0; index < CANGYAO_NUM_WDT; index++) {
        uint32_t source = CANGYAO_WDT0_IRQ + index;
        uint64_t base = CANGYAO_WDT0_BASE + index * 0x1000ULL;

        cangyao_aplic_configure_source(qts, source);
        qtest_writel(qts, base + WDTLOAD, 1);
        qtest_writel(qts, base + WDTCONTROL, 1);
        qtest_clock_step(qts, 1000);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writel(qts, base + WDTINTCLR, 1);
        qtest_writel(qts, base + WDTCONTROL, 0);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    qtest_quit(qts);
}

static void test_p1_gpio_aplic_sources(void)
{
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < CANGYAO_NUM_GPIO; index++) {
        uint32_t source = CANGYAO_GPIO0_IRQ + index;
        uint64_t base = cangyao_gpio_base(index);

        cangyao_aplic_configure_source(qts, source);
        qtest_writel(qts, base + GPIO_INPUT_EN, 1);
        qtest_writel(qts, base + GPIO_RISE_IE, 1);
        qtest_writel(qts, base + GPIO_PUE, 1);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writel(qts, base + GPIO_RISE_IP, 1);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    qtest_quit(qts);
}

static uint32_t cangyao_gpio_pin_irq(unsigned int bank, unsigned int pin)
{
    return pin == 0 ? CANGYAO_GPIO0_IRQ + bank : 512 + bank * 31 + pin - 1;
}

static void cangyao_gpio_assert_input(QTestState *qts, unsigned int bank,
                                     unsigned int pin, bool high)
{
    uint32_t source = cangyao_gpio_pin_irq(bank, pin);
    uint32_t mask = 1u << (source % 32);
    uint64_t addr = CANGYAO_APLIC_S_BASE + APLIC_CLRIP_BASE +
                    (source / 32) * 4;

    g_assert_cmphex(qtest_readl(qts, addr) & mask, ==, high ? mask : 0);
}

static void test_gpio_all_pin_irqs_reset(void)
{
    QTestState *qts = qtest_init("-machine cangyao-rv64 -S -nographic");

    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_aplic_configure_source(
                qts, cangyao_gpio_pin_irq(bank, pin));
        }
        qtest_writel(qts, base + GPIO_INPUT_EN, UINT32_MAX);
        qtest_writel(qts, base + GPIO_RISE_IE, UINT32_MAX);
        qtest_writel(qts, base + GPIO_PUE, UINT32_MAX);
        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_gpio_assert_input(qts, bank, pin, true);
            cangyao_aplic_assert_pending(qts, cangyao_gpio_pin_irq(bank, pin));
        }
        qtest_writel(qts, base + GPIO_RISE_IP, 1u << 17);
        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_gpio_assert_input(qts, bank, pin, pin != 17);
        }
    }

    qtest_system_reset(qts);
    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        g_assert_cmphex(qtest_readl(qts, base + GPIO_RISE_IE), ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + GPIO_RISE_IP), ==, 0);
        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_aplic_configure_source(
                qts, cangyao_gpio_pin_irq(bank, pin));
            cangyao_gpio_assert_input(qts, bank, pin, false);
        }
    }
    qtest_quit(qts);
}

static void test_gpio_pin_zero_reset(const void *opaque)
{
    const char *machine = opaque;
    QTestState *qts = qtest_initf("-machine %s -S -nographic", machine);

    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        cangyao_aplic_configure_source(qts, CANGYAO_GPIO0_IRQ + bank);
        qtest_writel(qts, base + GPIO_INPUT_EN, 1);
        qtest_writel(qts, base + GPIO_RISE_IE, 1);
        qtest_writel(qts, base + GPIO_PUE, 1);
        cangyao_gpio_assert_input(qts, bank, 0, true);
    }
    qtest_system_reset(qts);
    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        g_assert_cmphex(qtest_readl(qts, base + GPIO_INPUT_EN), ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + GPIO_RISE_IE), ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + GPIO_RISE_IP), ==, 0);
        cangyao_aplic_configure_source(qts, CANGYAO_GPIO0_IRQ + bank);
        cangyao_gpio_assert_input(qts, bank, 0, false);
    }
    qtest_quit(qts);
}

static void test_gpio_pending_migration(void)
{
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src, *dst;

    tmpdir = g_dir_make_tmp("cangyao-gpio-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_init("-machine cangyao-rv64,migration-safe=on "
                     "-accel tcg -S -bios none -nographic");
    dst = qtest_initf("-machine cangyao-rv64,migration-safe=on "
                      "-accel tcg -S -bios none -nographic -incoming %s", uri);
    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_aplic_configure_source(
                src, cangyao_gpio_pin_irq(bank, pin));
        }
        qtest_writel(src, base + GPIO_INPUT_EN, UINT32_MAX);
        qtest_writel(src, base + GPIO_RISE_IE, UINT32_MAX);
        qtest_writel(src, base + GPIO_PUE, UINT32_MAX);
    }
    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_gpio_assert_input(dst, bank, pin, true);
            cangyao_aplic_assert_pending(dst, cangyao_gpio_pin_irq(bank, pin));
        }
        qtest_writel(dst, base + GPIO_RISE_IP, 1u << 17);
        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_gpio_assert_input(dst, bank, pin, pin != 17);
        }
        qtest_writel(dst, base + GPIO_RISE_IP, UINT32_MAX);
        for (unsigned int pin = 0; pin < 32; pin++) {
            cangyao_gpio_assert_input(dst, bank, pin, false);
        }
    }
    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

static void test_gpio_pending_migration_legacy(void)
{
    const uint32_t pins = 1 | (1u << 17);
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src, *dst;

    tmpdir = g_dir_make_tmp("cangyao-gpio-legacy-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_init("-machine cangyao-rv64-1.2,migration-safe=on "
                     "-accel tcg -S -bios none -nographic");
    dst = qtest_initf("-machine cangyao-rv64-1.2,migration-safe=on "
                      "-accel tcg -S -bios none -nographic -incoming %s", uri);
    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        cangyao_aplic_configure_source(src, CANGYAO_GPIO0_IRQ + bank);
        qtest_writel(src, base + GPIO_INPUT_EN, pins);
        qtest_writel(src, base + GPIO_RISE_IE, pins);
        qtest_writel(src, base + GPIO_PUE, pins);
        cangyao_gpio_assert_input(src, bank, 0, true);
    }
    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    for (unsigned int bank = 0; bank < CANGYAO_NUM_GPIO; bank++) {
        uint64_t base = cangyao_gpio_base(bank);

        g_assert_cmphex(qtest_readl(dst, base + GPIO_RISE_IP), ==, pins);
        cangyao_gpio_assert_input(dst, bank, 0, true);
        qtest_writel(dst, base + GPIO_RISE_IP, 1);
        g_assert_cmphex(qtest_readl(dst, base + GPIO_RISE_IP), ==, 1u << 17);
        cangyao_gpio_assert_input(dst, bank, 0, true);
        qtest_writel(dst, base + GPIO_RISE_IP, 1u << 17);
        cangyao_gpio_assert_input(dst, bank, 0, false);
    }
    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

static void test_gpio_nonzero_pin_migration_legacy(void)
{
    const uint32_t pin = 1u << 17;
    const uint32_t source = CANGYAO_GPIO0_IRQ;
    const uint32_t source_mask = 1u << (source % 32);
    const uint64_t base = CANGYAO_GPIO0_BASE;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src, *dst;

    tmpdir = g_dir_make_tmp("cangyao-gpio-nonzero-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_init("-machine cangyao-rv64-1.2,migration-safe=on "
                     "-accel tcg -S -bios none -nographic");
    dst = qtest_initf("-machine cangyao-rv64-1.2,migration-safe=on "
                      "-accel tcg -S -bios none -nographic -incoming %s", uri);

    cangyao_aplic_configure_source(src, source);
    qtest_writel(src, base + GPIO_INPUT_EN, pin);
    qtest_writel(src, base + GPIO_RISE_IE, pin);
    qtest_writel(src, base + GPIO_PUE, pin);
    g_assert_cmphex(qtest_readl(src, base + GPIO_RISE_IP), ==, pin);
    cangyao_aplic_assert_pending(src, source);

    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    g_assert_cmphex(qtest_readl(dst, base + GPIO_RISE_IP), ==, pin);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE + APLIC_CLRIP_BASE +
                                (source / 32) * 4) & source_mask, ==,
                    source_mask);

    /* The first post-load edge update is the last asserted pin going low. */
    qtest_writel(dst, base + GPIO_RISE_IP, pin);
    g_assert_cmphex(qtest_readl(dst, base + GPIO_RISE_IP), ==, 0);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE + APLIC_CLRIP_BASE +
                                (source / 32) * 4) & source_mask, ==, 0);
    qtest_writel(dst, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & source_mask, ==, 0);

    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

static void test_gpio_cleared_pending_migration(void)
{
    const unsigned int bank = 0;
    const unsigned int pin = 0;
    const uint32_t source = cangyao_gpio_pin_irq(bank, pin);
    const uint32_t pin_mask = 1U << pin;
    uint64_t base = cangyao_gpio_base(bank);
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src, *dst;

    tmpdir = g_dir_make_tmp("cangyao-gpio-cleared-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_init("-machine cangyao-rv64-1.3,migration-safe=on "
                     "-accel tcg -S -bios none -nographic");
    dst = qtest_initf("-machine cangyao-rv64-1.3,migration-safe=on "
                      "-accel tcg -S -bios none -nographic -incoming %s", uri);

    cangyao_aplic_configure_source(src, source);
    qtest_writel(src, base + GPIO_INPUT_EN, pin_mask);
    qtest_writel(src, base + GPIO_RISE_IE, pin_mask);
    qtest_writel(src, base + GPIO_PUE, pin_mask);
    g_assert_cmphex(qtest_readl(src, base + GPIO_VALUE) & pin_mask, ==,
                    pin_mask);
    cangyao_aplic_assert_pending(src, source);

    /* Clear APLIC pending only; GPIO IRQ remains asserted across migration. */
    g_assert_cmphex(qtest_readl(src, base + GPIO_VALUE) & pin_mask, ==,
                    pin_mask);
    cangyao_gpio_assert_input(src, bank, pin, true);
    qtest_writel(src, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(qtest_readl(src, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & (1U << (source % 32)),
                    ==, 0);

    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    g_assert_cmphex(qtest_readl(dst, base + GPIO_VALUE) & pin_mask, ==,
                    pin_mask);
    cangyao_gpio_assert_input(dst, bank, pin, true);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & (1U << (source % 32)),
                    ==, 0);

    /* A new real pin transition after migration must still create an IRQ. */
    qtest_writel(dst, base + GPIO_RISE_IP, pin_mask);
    cangyao_gpio_assert_input(dst, bank, pin, false);
    qtest_writel(dst, base + GPIO_PUE, 0);
    qtest_writel(dst, base + GPIO_PUE, pin_mask);
    cangyao_gpio_assert_input(dst, bank, pin, true);
    cangyao_aplic_assert_pending(dst, source);

    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

static void test_p1_controller_system_reset(void)
{
    QTestState *qts;
    const uint32_t m_source = CANGYAO_GPIO0_IRQ;
    const uint32_t s_source = CANGYAO_GPIO0_IRQ + 1;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < CANGYAO_NUM_I2C; index++) {
        qtest_writel(qts, cangyao_i2c_base(index) + I2C_IFDR, 0x3f);
    }
    for (index = 0; index < CANGYAO_NUM_SPI; index++) {
        qtest_writel(qts, cangyao_spi_base(index) + SPIIMSC, SPI_INT_TX);
    }
    for (index = 0; index < CANGYAO_NUM_WDT; index++) {
        qtest_writel(qts, CANGYAO_WDT0_BASE + index * 0x1000ULL +
                     WDTCONTROL, 1);
    }

    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SOURCECFG_BASE +
                 (m_source - 1) * sizeof(uint32_t),
                 APLIC_SOURCECFG_SM_LEVEL_HIGH);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_TARGET_BASE +
                 (m_source - 1) * sizeof(uint32_t), 7);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SETIENUM, m_source);
    qtest_writel(qts, CANGYAO_APLIC_M_BASE + APLIC_SETIP_BASE +
                 (m_source / 32) * sizeof(uint32_t),
                 1u << (m_source % 32));

    cangyao_aplic_configure_source(qts, s_source);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_TARGET_BASE +
                 (s_source - 1) * sizeof(uint32_t), 9);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                 (s_source / 32) * sizeof(uint32_t),
                 1u << (s_source % 32));

    qtest_system_reset(qts);

    for (index = 0; index < CANGYAO_NUM_I2C; index++) {
        g_assert_cmphex(qtest_readl(qts, cangyao_i2c_base(index) + I2C_IFDR),
                        ==, 0);
    }
    for (index = 0; index < CANGYAO_NUM_SPI; index++) {
        g_assert_cmphex(qtest_readl(qts, cangyao_spi_base(index) + SPIIMSC),
                        ==, 0);
    }
    for (index = 0; index < CANGYAO_NUM_WDT; index++) {
        g_assert_cmphex(qtest_readl(qts,
                                    CANGYAO_WDT0_BASE + index * 0x1000ULL +
                                    WDTCONTROL), ==, 0);
    }
    for (index = 0; index < 2; index++) {
        uint64_t base = index ? CANGYAO_APLIC_S_BASE : CANGYAO_APLIC_M_BASE;
        uint32_t source = index ? s_source : m_source;
        uint32_t word = (source / 32) * sizeof(uint32_t);
        uint32_t mask = 1u << (source % 32);

        g_assert_cmphex(qtest_readl(qts, base + APLIC_SOURCECFG_BASE +
                                    (source - 1) * sizeof(uint32_t)), ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + APLIC_TARGET_BASE +
                                    (source - 1) * sizeof(uint32_t)), ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + APLIC_SETIP_BASE + word) & mask,
                        ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + APLIC_SETIE_BASE + word) & mask,
                        ==, 0);
    }

    qtest_quit(qts);
}

static void test_msip_mtip(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_ACLINT_BASE, 1);
    val = qtest_readl(qts, CANGYAO_ACLINT_BASE);
    g_assert_cmpint(val, ==, 1);

    qtest_writel(qts, CANGYAO_ACLINT_BASE, 0);
    val = qtest_readl(qts, CANGYAO_ACLINT_BASE);
    g_assert_cmpint(val, ==, 0);

    qtest_writel(qts, CANGYAO_ACLINT_BASE + 0x4000, 0);
    qtest_writel(qts, CANGYAO_ACLINT_BASE + 0x4004, 0);
    val = qtest_readl(qts, CANGYAO_ACLINT_BASE + 0x4000);
    g_assert_cmpint(val, ==, 0);

    qtest_quit(qts);
}

static void test_uart0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Write scratch register (UART_SCR) */
    qtest_writeb(qts, CANGYAO_UART0_BASE + UART_SCR, 0xAB);
    val = qtest_readb(qts, CANGYAO_UART0_BASE + UART_SCR);
    g_assert_cmpint(val, ==, 0xAB);

    /* Read LSR - should be accessible */
    val = qtest_readb(qts, CANGYAO_UART0_BASE + UART_LSR);
    (void)val;

    qtest_quit(qts);
}

static void cangyao_bootrom_create_test_files(char **rom_path,
                                              char **emmc_path)
{
    GError *error = NULL;
    int rom_fd;
    int emmc_fd;

    rom_fd = g_file_open_tmp("cangyao-bootrom-XXXXXX", rom_path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(rom_fd, >=, 0);
    g_assert_cmpint(ftruncate(rom_fd, 16 * KiB), ==, 0);
    close(rom_fd);
    emmc_fd = g_file_open_tmp("cangyao-bootrom-emmc-XXXXXX", emmc_path,
                              &error);
    g_assert_no_error(error);
    g_assert_cmpint(emmc_fd, >=, 0);
    g_assert_cmpint(ftruncate(emmc_fd, 133 * MiB), ==, 0);
    close(emmc_fd);
}

static void test_bootrom_uart_byte_access(void)
{
    QTestState *qts;
    char *rom_path = NULL;
    char *emmc_path = NULL;

    cangyao_bootrom_create_test_files(&rom_path, &emmc_path);

    qts = qtest_initf("-machine cangyao-rv64,emmc=on,bootrom=%s "
                      "-m 128M -drive if=sd,index=0,format=raw,file=%s "
                      "-S -nographic", rom_path, emmc_path);
    g_assert_nonnull(qts);
    for (unsigned int i = 0; i < CANGYAO_NUM_UART; i++) {
        uint64_t base = i == 0 ? CANGYAO_UART0_BASE :
                        CANGYAO_UART1_BASE + (i - 1) * 0x1000;

        qtest_writeb(qts, base + UART_SCR, (uint8_t)(0xa0U + i));
        g_assert_cmphex(qtest_readb(qts, base + UART_SCR), ==,
                        (uint8_t)(0xa0U + i));
        g_assert_cmphex(qtest_readb(qts, base + UART_LSR) & 0x60, ==, 0x60);
    }
    qtest_quit(qts);
    g_assert_cmpint(g_unlink(rom_path), ==, 0);
    g_assert_cmpint(g_unlink(emmc_path), ==, 0);
    g_free(rom_path);
    g_free(emmc_path);
}

static void test_bootrom_ddr_gate_reset(void)
{
    QTestState *qts;
    char *rom_path = NULL;
    char *emmc_path = NULL;
    uint64_t gate = CANGYAO_BOOTROM_DDR_GATE_BASE;
    uint64_t ram = CANGYAO_RAM_BASE;

    cangyao_bootrom_create_test_files(&rom_path, &emmc_path);
    qts = qtest_initf("-machine cangyao-rv64,emmc=on,bootrom=%s "
                      "-m 128M -drive if=sd,index=0,format=raw,file=%s "
                      "-S -nographic", rom_path, emmc_path);
    g_assert_nonnull(qts);

    g_assert_cmphex(qtest_readl(qts, gate), ==, CANGYAO_BOOTROM_DDR_GATE_ID);
    g_assert_cmphex(qtest_readl(qts, gate + 4), ==, 0);
    g_assert_cmphex(qtest_readl(qts, gate + 8), ==, 0);
    g_assert_cmphex(qtest_readl(qts, ram), ==, 0);
    qtest_writel(qts, ram, 0xdeadbeef);
    g_assert_cmphex(qtest_readl(qts, ram), ==, 0);

    qtest_writel(qts, gate + 4, CANGYAO_BOOTROM_DDR_GATE_ID);
    g_assert_cmphex(qtest_readl(qts, gate + 8), ==, 0);
    qtest_writel(qts, gate + 4, CANGYAO_BOOTROM_DDR_GATE_INIT);
    g_assert_cmphex(qtest_readl(qts, gate + 4), ==,
                    CANGYAO_BOOTROM_DDR_GATE_INIT);
    g_assert_cmphex(qtest_readl(qts, gate + 8), ==, 1);
    g_assert_cmphex(qtest_readl(qts, ram), ==, 0);
    qtest_writel(qts, ram, 0x55667788);
    g_assert_cmphex(qtest_readl(qts, ram), ==, 0x55667788);

    qtest_writeb(qts, 0, 0xff);
    g_assert_cmphex(qtest_readb(qts, 0), ==, 0);
    qtest_writeq(qts, CANGYAO_BOOTROM_MAILBOX_BASE,
                 UINT64_C(0xfeedfacec0decafe));
    g_assert_cmphex(qtest_readq(qts, CANGYAO_BOOTROM_MAILBOX_BASE), ==,
                    UINT64_C(0xfeedfacec0decafe));

    qtest_system_reset(qts);
    g_assert_cmphex(qtest_readl(qts, gate + 8), ==, 0);
    g_assert_cmphex(qtest_readl(qts, ram), ==, 0);
    g_assert_cmphex(qtest_readq(qts, CANGYAO_BOOTROM_MAILBOX_BASE), ==, 0);
    g_assert_cmphex(qtest_readb(qts, 0), ==, 0);
    for (unsigned int hart = 0; hart < CANGYAO_NUM_CPUS; hart++) {
        QDict *response = qtest_qmp(qts,
            "{ 'execute': 'human-monitor-command', 'arguments': {"
            " 'command-line': 'info registers', 'cpu-index': %u } }", hart);
        const char *registers = qdict_get_str(response, "return");
        const char *pc = strstr(registers, " pc ");
        uint64_t value;

        g_assert_nonnull(pc);
        g_assert_cmpint(sscanf(pc, " pc %" SCNx64, &value), ==, 1);
        g_assert_cmphex(value, ==, 0);
        qobject_unref(response);
    }

    qtest_quit(qts);
    g_assert_cmpint(g_unlink(rom_path), ==, 0);
    g_assert_cmpint(g_unlink(emmc_path), ==, 0);
    g_free(rom_path);
    g_free(emmc_path);
}

static void test_bootrom_migration_blocked(void)
{
    QTestState *qts;
    QDict *response;
    QDict *error;
    char *rom_path = NULL;
    char *emmc_path = NULL;

    cangyao_bootrom_create_test_files(&rom_path, &emmc_path);
    qts = qtest_initf("-machine cangyao-rv64,emmc=on,migration-safe=on,"
                      "bootrom=%s "
                      "-m 128M -drive if=sd,index=0,format=raw,file=%s "
                      "-S -nographic", rom_path, emmc_path);
    g_assert_nonnull(qts);
    response = qtest_qmp(qts,
        "{ 'execute': 'migrate', 'arguments': { 'uri': 'exec:/bin/false' } }");
    error = qdict_get_qdict(response, "error");
    g_assert_nonnull(error);
    g_assert_nonnull(strstr(qdict_get_str(error, "desc"),
                            "migration is disabled in Cangyao bootrom mode"));
    qobject_unref(response);
    qtest_quit(qts);
    g_assert_cmpint(g_unlink(rom_path), ==, 0);
    g_assert_cmpint(g_unlink(emmc_path), ==, 0);
    g_free(rom_path);
    g_free(emmc_path);
}

static void test_uart1_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Write scratch register on UART1 */
    qtest_writeb(qts, CANGYAO_UART1_BASE + UART_SCR, 0xCD);
    val = qtest_readb(qts, CANGYAO_UART1_BASE + UART_SCR);
    g_assert_cmpint(val, ==, 0xCD);

    qtest_quit(qts);
}

static void test_i2c0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read I2C address register (IADR) */
    val = qtest_readl(qts, CANGYAO_I2C0_BASE + I2C_IADR);
    (void)val;

    /* Write frequency divider register (IFDR) */
    qtest_writel(qts, CANGYAO_I2C0_BASE + I2C_IFDR, 0x1F);
    val = qtest_readl(qts, CANGYAO_I2C0_BASE + I2C_IFDR);
    g_assert_cmpint(val, ==, 0x1F);

    qtest_quit(qts);
}

static void test_i2c1_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Write frequency divider on I2C1 */
    qtest_writel(qts, CANGYAO_I2C1_BASE + I2C_IFDR, 0x20);
    val = qtest_readl(qts, CANGYAO_I2C1_BASE + I2C_IFDR);
    g_assert_cmpint(val, ==, 0x20);

    qtest_quit(qts);
}

static void test_spi0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read SPI control register 0 (SPICR0) */
    val = qtest_readl(qts, CANGYAO_SPI0_BASE + SPICR0);
    (void)val;

    /* Read SPI status register (SPICSR) */
    val = qtest_readl(qts, CANGYAO_SPI0_BASE + SPICSR);
    (void)val;

    qtest_quit(qts);
}

static void test_wdt0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Write watchdog load register (WDTLOAD) */
    qtest_writel(qts, CANGYAO_WDT0_BASE + WDTLOAD, 0xFFFFFFFF);
    val = qtest_readl(qts, CANGYAO_WDT0_BASE + WDTLOAD);
    g_assert_cmpint(val, ==, 0xFFFFFFFF);

    /* Read watchdog value register (WDTVALUE) */
    val = qtest_readl(qts, CANGYAO_WDT0_BASE + WDTVALUE);
    (void)val;

    /* Write control register (WDTCONTROL) */
    qtest_writel(qts, CANGYAO_WDT0_BASE + WDTCONTROL, 0x01);
    val = qtest_readl(qts, CANGYAO_WDT0_BASE + WDTCONTROL);
    g_assert_cmpint(val, ==, 0x01);

    qtest_quit(qts);
}

static void test_gpio0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Write GPIO output enable register */
    qtest_writel(qts, CANGYAO_GPIO0_BASE + GPIO_OUTPUT_EN, 0xFF);
    val = qtest_readl(qts, CANGYAO_GPIO0_BASE + GPIO_OUTPUT_EN);
    g_assert_cmpint(val, ==, 0xFF);

    /* Write GPIO output value */
    qtest_writel(qts, CANGYAO_GPIO0_BASE + GPIO_OUTPUT_VAL, 0xAA);
    val = qtest_readl(qts, CANGYAO_GPIO0_BASE + GPIO_OUTPUT_VAL);
    g_assert_cmpint(val, ==, 0xAA);

    qtest_quit(qts);
}

static void test_gpio0_rising_edge(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_GPIO0_BASE + GPIO_INPUT_EN, 1);
    qtest_writel(qts, CANGYAO_GPIO0_BASE + GPIO_RISE_IE, 1);
    qtest_writel(qts, CANGYAO_GPIO0_BASE + GPIO_PUE, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_GPIO0_BASE + GPIO_RISE_IP) & 1,
                    ==, 1);

    qtest_writel(qts, CANGYAO_GPIO0_BASE + GPIO_RISE_IP, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_GPIO0_BASE + GPIO_RISE_IP) & 1,
                    ==, 0);

    qtest_quit(qts);
}

static void test_timer0_register(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_TIMER0_BASE + TIMER_RELOAD, 1);
    qtest_writel(qts, CANGYAO_TIMER0_BASE + TIMER_CTRL,
                 TIMER_CTRL_EN | TIMER_CTRL_IRQEN);
    qtest_clock_step(qts, 1000);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_TIMER0_BASE + TIMER_INTSTATUS),
                    ==, 1);

    qtest_writel(qts, CANGYAO_TIMER0_BASE + TIMER_INTSTATUS, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_TIMER0_BASE + TIMER_INTSTATUS),
                    ==, 0);

    qtest_quit(qts);
}

static void test_pwm0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read PWM config register (PWM_CFG) */
    val = qtest_readl(qts, CANGYAO_PWM0_BASE + PWM_CFG);
    (void)val;

    /* Write PWM compare register 0 (PWM_CMP0) */
    qtest_writel(qts, CANGYAO_PWM0_BASE + PWM_CMP0, 0x100);
    val = qtest_readl(qts, CANGYAO_PWM0_BASE + PWM_CMP0);
    g_assert_cmpint(val, ==, 0x100);

    qtest_quit(qts);
}

static void test_adc0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read ADC status register (SR) */
    val = qtest_readl(qts, CANGYAO_ADC0_BASE + 0x00);
    (void)val;

    /* Write ADC control register (CR1) */
    qtest_writel(qts, CANGYAO_ADC0_BASE + 0x04, 0x01);
    val = qtest_readl(qts, CANGYAO_ADC0_BASE + 0x04);
    g_assert_cmpint(val, ==, 0x01);

    qtest_quit(qts);
}

static void test_tsadc_register(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    g_assert_cmphex(qtest_readl(qts, CANGYAO_TSADC_BASE + 0x24), ==,
                    0x00000fff);
    qtest_writel(qts, CANGYAO_TSADC_BASE + 0x08, 0x40000001);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_TSADC_BASE + 0x4c), ==, 7);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_ADC0_BASE + 0x4c), ==, 0);

    qtest_quit(qts);
}

static void test_rtc_load_and_id(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_RTC_BASE + 0x08, 0x65000000);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RTC_BASE + 0x08), ==,
                    0x65000000);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RTC_BASE + 0x0c), ==, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RTC_BASE + 0xfe0), ==, 0x31);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_RTC_BASE + 0xffc), ==, 0xb1);

    qtest_quit(qts);
}

static void test_spi5_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read SPI5 control register 0 (SPICR0) */
    val = qtest_readl(qts, CANGYAO_SPI5_BASE + SPICR0);
    (void)val;

    /* Read SPI5 status register (SPICSR) */
    val = qtest_readl(qts, CANGYAO_SPI5_BASE + SPICSR);
    (void)val;

    qtest_quit(qts);
}

static void test_mmio_readable(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    val = qtest_readl(qts, CANGYAO_UART0_BASE);
    (void)val;
    val = qtest_readl(qts, CANGYAO_ACLINT_BASE);
    (void)val;
    val = qtest_readl(qts, CANGYAO_APLIC_M_BASE);
    (void)val;
    val = qtest_readl(qts, CANGYAO_APLIC_S_BASE);
    (void)val;
    val = qtest_readl(qts, CANGYAO_IMSIC_M_BASE);
    (void)val;
    val = qtest_readl(qts, CANGYAO_IMSIC_S_BASE);
    (void)val;
    val = qtest_readl(qts, CANGYAO_SIFIVE_TEST_BASE);
    (void)val;

    qtest_quit(qts);
}

static void test_dma0_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read PL330 DMA controller ID register */
    val = qtest_readl(qts, CANGYAO_DMA0_BASE + 0xFE8);
    (void)val;

    val = qtest_readl(qts, CANGYAO_DMA0_BASE + 0xE00);
    g_assert_cmpuint((val >> 17) & 0x1f, ==, 4);

    qtest_quit(qts);
}

static void test_dma0_event(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_INTEN, 1);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGINST0,
                 PL330_DMASEV << 16);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGCMD, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_DMA0_BASE + PL330_INT_EVENT_RIS),
                    ==, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_DMA0_BASE + PL330_INTMIS), ==, 1);

    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_INTCLR, 1);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_DMA0_BASE + PL330_INT_EVENT_RIS),
                    ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_DMA0_BASE + PL330_INTMIS), ==, 0);

    qtest_quit(qts);
}

static void test_p2_fabric_instances(void)
{
    static const uint64_t dma_bases[] = {
        CANGYAO_DMA0_BASE, CANGYAO_DMA1_BASE, CANGYAO_DMA2_BASE,
    };
    static const uint64_t sdhci_bases[] = {
        CANGYAO_SDHCI0_BASE, CANGYAO_SDHCI1_BASE, CANGYAO_SDHCI2_BASE,
    };
    static const uint64_t gem_bases[] = {
        CANGYAO_GEM0_BASE, CANGYAO_GEM1_BASE,
    };
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < CANGYAO_NUM_DMA; index++) {
        uint32_t source = CANGYAO_DMA0_EVENT_IRQ + index * 6;

        g_assert_cmpuint((qtest_readl(qts, dma_bases[index] + 0xe00) >> 17) &
                         0x1f, ==, 4);
        cangyao_aplic_configure_source(qts, source);
        qtest_writel(qts, dma_bases[index] + PL330_INTEN, 1);
        qtest_writel(qts, dma_bases[index] + PL330_DBGINST0,
                     PL330_DMASEV << 16);
        qtest_writel(qts, dma_bases[index] + PL330_DBGCMD, 0);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writel(qts, dma_bases[index] + PL330_INTCLR, 1);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    for (index = 0; index < CANGYAO_NUM_SDHCI; index++) {
        qtest_writew(qts, sdhci_bases[index] + SDHCI_BLKSIZE, 512);
        g_assert_cmphex(qtest_readw(qts,
                                    sdhci_bases[index] + SDHCI_BLKSIZE),
                        ==, 512);
        qtest_writeb(qts, sdhci_bases[index] + SDHCI_SWRST, SDHCI_RESET_ALL);
        g_assert_cmphex(qtest_readw(qts,
                                    sdhci_bases[index] + SDHCI_BLKSIZE),
                        ==, 0);
    }

    for (index = 0; index < CANGYAO_NUM_GEM; index++) {
        qtest_writel(qts, gem_bases[index] + GEM_NWCTRL,
                     GEM_NWCTRL_MAN_PORT_EN);
        qtest_writel(qts, gem_bases[index] + GEM_PHYMNTNC,
                     GEM_PHYMNTNC_OP_READ | GEM_PHYMNTNC_PHY_ADDR(0) |
                     GEM_PHYMNTNC_REG_ADDR(GEM_PHY_ID1));
        g_assert_cmphex(qtest_readl(qts, gem_bases[index] + GEM_PHYMNTNC) &
                        0xffff, ==, 0x0141);
    }

    qtest_quit(qts);
}

static void test_p2_dma_transfer_and_abort(void)
{
    static const uint8_t program[] = {
        0xbc, 0x00, 0x00, 0x10, 0x00, 0x90,
        0xbc, 0x02, 0x00, 0x11, 0x00, 0x90,
        0xbc, 0x01, 0x05, 0x40, 0x01, 0x00,
        0x04, 0x08, 0x34, 0x00, 0x00,
    };
    const uint64_t source = CANGYAO_RAM_BASE + 0x1000;
    const uint64_t destination = CANGYAO_RAM_BASE + 0x1100;
    const uint64_t program_address = CANGYAO_RAM_BASE + 0x2000;
    const uint64_t fault_program_address = CANGYAO_RAM_BASE + 0x2100;
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, source, 0x44332211);
    qtest_writel(qts, destination, 0);
    for (index = 0; index < G_N_ELEMENTS(program); index++) {
        qtest_writeb(qts, program_address + index, program[index]);
    }

    cangyao_aplic_configure_source(qts, CANGYAO_DMA0_EVENT_IRQ);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_INTEN, 1);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGINST0, 0x00a00000);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGINST1, program_address);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGCMD, 0);
    g_assert_cmphex(qtest_readl(qts, destination), ==, 0x44332211);
    cangyao_aplic_assert_pending(qts, CANGYAO_DMA0_EVENT_IRQ);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_INTCLR, 1);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_DMA0_EVENT_IRQ);

    qtest_writeb(qts, fault_program_address, 0xff);
    cangyao_aplic_configure_source(qts, CANGYAO_DMA0_ABORT_IRQ);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGINST0, 0x00a00000);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGINST1,
                 fault_program_address);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGCMD, 0);
    cangyao_aplic_assert_pending(qts, CANGYAO_DMA0_ABORT_IRQ);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGINST0, 0x00010001);
    qtest_writel(qts, CANGYAO_DMA0_BASE + PL330_DBGCMD, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_DMA0_ABORT_IRQ);

    qtest_quit(qts);
}

static void test_p2_dwc2_instances(void)
{
    static const uint64_t usb_bases[] = {
        CANGYAO_USB0_BASE, CANGYAO_USB1_BASE,
    };
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < G_N_ELEMENTS(usb_bases); index++) {
        uint32_t source = CANGYAO_USB0_IRQ + index;

        g_assert_cmphex(qtest_readl(qts, usb_bases[index] + 0x40), ==,
                        0x4f54294a);
        cangyao_aplic_configure_source(qts, source);
        qtest_writel(qts, usb_bases[index] + 0x08, 1);
        qtest_writel(qts, usb_bases[index] + 0x18, 0x10000000);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writel(qts, usb_bases[index] + 0x18, 0);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    }

    qtest_quit(qts);
}

static uint32_t cangyao_dwc2_irq_pending(QTestState *qts)
{
    uint32_t pending_offset = APLIC_SETIP_BASE +
        (CANGYAO_USB0_IRQ / 32) * sizeof(uint32_t);

    return qtest_readl(qts, CANGYAO_APLIC_S_BASE + pending_offset) & 0x3;
}

static uint32_t cangyao_dwc2_irq_inputs(QTestState *qts)
{
    uint32_t input_offset = APLIC_CLRIP_BASE +
        (CANGYAO_USB0_IRQ / 32) * sizeof(uint32_t);

    return qtest_readl(qts, CANGYAO_APLIC_S_BASE + input_offset) & 0x3;
}

static void cangyao_dwc2_irq_overlap_cycle(QTestState *qts,
                                           unsigned int first)
{
    static const uint64_t usb_bases[] = {
        CANGYAO_USB0_BASE, CANGYAO_USB1_BASE,
    };
    uint32_t masks[] = {
        1U << (CANGYAO_USB0_IRQ % 32),
        1U << ((CANGYAO_USB0_IRQ + 1) % 32),
    };
    unsigned int second = 1 - first;

    cangyao_aplic_configure_source(qts, CANGYAO_USB0_IRQ);
    cangyao_aplic_configure_source(qts, CANGYAO_USB0_IRQ + 1);
    qtest_writel(qts, usb_bases[0] + 0x08, 1);
    qtest_writel(qts, usb_bases[1] + 0x08, 1);

    qtest_writel(qts, usb_bases[first] + 0x18, 0x10000000);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & masks[first], ==,
                    masks[first]);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts) & masks[first], ==,
                    masks[first]);
    qtest_writel(qts, usb_bases[second] + 0x18, 0x10000000);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==,
                    masks[0] | masks[1]);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, masks[0] | masks[1]);
    for (unsigned int index = 0; index < G_N_ELEMENTS(usb_bases); index++) {
        g_assert_cmphex(qtest_readl(qts, usb_bases[index] + 0x14) &
                        qtest_readl(qts, usb_bases[index] + 0x18), ==,
                        0x10000000);
    }

    qtest_writel(qts, usb_bases[first] + 0x18, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & masks[first], ==, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & masks[second], ==,
                    masks[second]);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_USB0_IRQ + first);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts) & masks[first], ==, 0);
    qtest_writel(qts, usb_bases[second] + 0x18, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_USB0_IRQ + second);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, 0);

    qtest_writel(qts, usb_bases[first] + 0x18, 0x10000000);
    qtest_writel(qts, usb_bases[second] + 0x18, 0x10000000);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==,
                    masks[0] | masks[1]);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, masks[0] | masks[1]);
    qtest_system_reset(qts);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, 0);
    g_assert_cmphex(qtest_readl(qts, usb_bases[0] + 0x08), ==, 0);
    g_assert_cmphex(qtest_readl(qts, usb_bases[0] + 0x18), ==, 0);
    g_assert_cmphex(qtest_readl(qts, usb_bases[1] + 0x08), ==, 0);
    g_assert_cmphex(qtest_readl(qts, usb_bases[1] + 0x18), ==, 0);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, 0);

    cangyao_aplic_configure_source(qts, CANGYAO_USB0_IRQ);
    cangyao_aplic_configure_source(qts, CANGYAO_USB0_IRQ + 1);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, 0);
}

static void test_p2_dwc2_irq_overlap(void)
{
    QTestState *qts = qtest_initf("-machine cangyao-rv64 -S -nographic");

    g_assert_nonnull(qts);
    cangyao_dwc2_irq_overlap_cycle(qts, 0);
    cangyao_dwc2_irq_overlap_cycle(qts, 1);
    qtest_quit(qts);
}

static void test_p2_dwc2_global_irq_enable(void)
{
    const uint32_t source = CANGYAO_USB0_IRQ;
    const uint32_t mask = 1U << (source % 32);
    QTestState *qts = qtest_initf("-machine cangyao-rv64 -S -nographic");

    g_assert_nonnull(qts);
    cangyao_aplic_configure_source(qts, source);
    qtest_writel(qts, CANGYAO_USB0_BASE + 0x08, 1);
    qtest_writel(qts, CANGYAO_USB0_BASE + 0x18, 0x10000000);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, mask);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, mask);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_USB0_BASE + 0x14) &
                    qtest_readl(qts, CANGYAO_USB0_BASE + 0x18), ==,
                    0x10000000);

    qtest_writel(qts, CANGYAO_USB0_BASE + 0x08, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, 0);
    qtest_writel(qts, CANGYAO_USB0_BASE + 0x08, 1);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, mask);
    qtest_writel(qts, CANGYAO_USB0_BASE + 0x18, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, 0);

    qtest_system_reset(qts);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts), ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_USB0_BASE + 0x08), ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_USB0_BASE + 0x18), ==, 0);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, 0);
    cangyao_aplic_configure_source(qts, source);
    g_assert_cmphex(cangyao_dwc2_irq_pending(qts), ==, 0);
    qtest_quit(qts);
}

static void cangyao_dwc2_assert_host_irq(QTestState *qts, uint64_t base,
                                       unsigned int instance, uint32_t pending,
                                       uint32_t mask)
{
    bool asserted = (pending & mask) != 0;
    uint32_t input_mask = 1U << instance;

    g_assert_cmphex(qtest_readl(qts, base + HAINT), ==, pending);
    g_assert_cmphex(qtest_readl(qts, base + HAINTMSK), ==, mask);
    g_assert_cmphex(qtest_readl(qts, base + GINTSTS) & GINTSTS_HCHINT,
                    ==, asserted ? GINTSTS_HCHINT : 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & input_mask,
                    ==, asserted ? input_mask : 0);
}

static void test_p2_dwc2_host_irq_mask(const void *opaque)
{
    static const uint64_t bases[] = {
        CANGYAO_USB0_BASE, CANGYAO_USB1_BASE,
    };
    uint32_t initial_mask = GPOINTER_TO_UINT(opaque);
    QTestState *qts = qtest_initf("-machine cangyao-rv64 -S -nographic");

    for (unsigned int instance = 0;
         instance < G_N_ELEMENTS(bases); instance++) {
        uint64_t base = bases[instance];

        cangyao_aplic_configure_source(qts, CANGYAO_USB0_IRQ + instance);
        qtest_writel(qts, base + GAHBCFG, GAHBCFG_GLBL_INTR_EN);
        qtest_writel(qts, base + GINTMSK, GINTSTS_HCHINT);
        qtest_writel(qts, base + HCINTMSK(0), HCINTMSK_CHHLTD);
        qtest_writel(qts, base + HAINTMSK, initial_mask);
        qtest_writel(qts, base + HCCHAR(0), HCCHAR_CHDIS);
        g_assert_cmphex(qtest_readl(qts, base + HCINT(0)), ==,
                        HCINTMSK_CHHLTD);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 1, initial_mask);

        qtest_writel(qts, base + HAINTMSK, initial_mask ^ 1);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 1, initial_mask ^ 1);
        qtest_writel(qts, base + HAINTMSK, initial_mask);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 1, initial_mask);

        qtest_writel(qts, base + HCINTMSK(1), HCINTMSK_CHHLTD);
        qtest_writel(qts, base + HCCHAR(1), HCCHAR_CHDIS);
        for (uint32_t mask = 0; mask < 4; mask++) {
            qtest_writel(qts, base + HAINTMSK, mask);
            cangyao_dwc2_assert_host_irq(qts, base, instance, 3, mask);
        }

        qtest_writel(qts, base + HCINT(0), HCINTMSK_CHHLTD);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 2, 3);
        qtest_writel(qts, base + HAINTMSK, 1);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 2, 1);
        qtest_writel(qts, base + HAINTMSK, 2);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 2, 2);
        qtest_writel(qts, base + HCINT(1), HCINTMSK_CHHLTD);
        cangyao_dwc2_assert_host_irq(qts, base, instance, 0, 2);
    }

    qtest_quit(qts);
}

static void test_p2_dwc2_host_irq_level_and_same_mask(void)
{
    const uint32_t source = CANGYAO_USB0_IRQ;
    const uint32_t source_mask = 1U << (source % 32);
    const uint64_t base = CANGYAO_USB0_BASE;
    QTestState *qts = qtest_init("-machine cangyao-rv64 -S -nographic");

    cangyao_aplic_configure_source(qts, source);
    qtest_writel(qts, base + GAHBCFG, GAHBCFG_GLBL_INTR_EN);
    qtest_writel(qts, base + GINTMSK, GINTSTS_HCHINT);
    qtest_writel(qts, base + HCINTMSK(0), HCINTMSK_CHHLTD);
    qtest_writel(qts, base + HAINTMSK, 1);
    qtest_writel(qts, base + HCCHAR(0), HCCHAR_CHDIS);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & 1, ==, 1);
    cangyao_aplic_assert_pending(qts, source);

    /* MSI-domain level pending can be cleared even while its input is high. */
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & source_mask, ==, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & 1, ==, 1);

    /* Neither the same mask nor a changed mask may replay the held IRQ. */
    qtest_writel(qts, base + GINTMSK, GINTSTS_HCHINT);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & source_mask, ==, 0);
    qtest_writel(qts, base + GINTMSK, GINTSTS_HCHINT | (1U << 4));
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & source_mask, ==, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & 1, ==, 1);

    /* A real low-to-high transition after migration of the pending bit works. */
    qtest_writel(qts, base + HAINTMSK, 0);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & 1, ==, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + APLIC_SETIP_BASE +
                                (source / 32) * 4) & source_mask, ==, 0);
    qtest_writel(qts, base + HAINTMSK, 1);
    g_assert_cmphex(cangyao_dwc2_irq_inputs(qts) & 1, ==, 1);
    cangyao_aplic_assert_pending(qts, source);
    qtest_quit(qts);
}

static void cangyao_virtio_pci_probe_common(QTestState *qts, uint64_t ecam,
                                             uint64_t bar_base);

static void test_p2_rk3588_count_parity(void)
{
    static const uint64_t ahci_bases[] = {
        CANGYAO_AHCI_BASE, CANGYAO_AHCI1_BASE, CANGYAO_AHCI2_BASE,
    };
    QTestState *qts;
    char *qtree;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < G_N_ELEMENTS(ahci_bases); index++) {
        g_assert_cmphex(qtest_readl(qts, ahci_bases[index] + AHCI_PI), ==, 1);
    }

    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 11 * 0x8000), ==,
                    0x10501af4);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 12 * 0x8000), ==,
                    0x10591af4);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 13 * 0x8000), ==,
                    0x00101b36);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 14 * 0x8000), ==,
                    0x10031af4);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 15 * 0x8000), ==,
                    0xff001760);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 8 * 0x8000), ==,
                    0x10051af4);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 21 * 0x8000), ==,
                    0x10521af4);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 22 * 0x8000), ==,
                    0x00141b36);
    qtest_writel(qts,
                 CANGYAO_PCIE_ECAM + 22 * 0x8000 + PCI_BASE_ADDRESS_0,
                 CANGYAO_PCIE_MMIO32 + 0x09000000);
    qtest_writel(qts,
                 CANGYAO_PCIE_ECAM + 22 * 0x8000 + PCI_BASE_ADDRESS_0 + 4, 0);
    qtest_writew(qts, CANGYAO_PCIE_ECAM + 22 * 0x8000 + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readq(qts,
                                CANGYAO_PCIE_MMIO32 + 0x09000000) & 0xff,
                    ==, 0x10);
    cangyao_virtio_pci_probe_common(qts,
                                    CANGYAO_PCIE_ECAM + 11 * 0x8000,
                                    CANGYAO_PCIE_MMIO32 + 0x01000000);
    cangyao_virtio_pci_probe_common(qts,
                                    CANGYAO_PCIE_ECAM + 12 * 0x8000,
                                    CANGYAO_PCIE_MMIO32 + 0x02000000);
    cangyao_virtio_pci_probe_common(qts,
                                    CANGYAO_PCIE_ECAM + 14 * 0x8000,
                                    CANGYAO_PCIE_MMIO32 + 0x03000000);
    cangyao_virtio_pci_probe_common(qts,
                                    CANGYAO_PCIE_ECAM + 8 * 0x8000,
                                    CANGYAO_PCIE_MMIO32 + 0x07000000);
    cangyao_virtio_pci_probe_common(qts,
                                    CANGYAO_PCIE_ECAM + 21 * 0x8000,
                                    CANGYAO_PCIE_MMIO32 + 0x08000000);
    qtest_writel(qts,
                 CANGYAO_PCIE_ECAM + 15 * 0x8000 + PCI_BASE_ADDRESS_0,
                 CANGYAO_PCIE_MMIO32 + 0x04000000);
    qtest_writel(qts,
                 CANGYAO_PCIE_ECAM + 15 * 0x8000 + PCI_BASE_ADDRESS_0 + 4,
                 CANGYAO_PCIE_MMIO32 + 0x05000000);
    qtest_writew(qts, CANGYAO_PCIE_ECAM + 15 * 0x8000 + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readl(qts,
                                CANGYAO_PCIE_MMIO32 + 0x04000000), ==,
                    0xc0000002);
    g_assert_cmphex(qtest_readl(qts,
                                CANGYAO_PCIE_MMIO32 + 0x05000000), ==,
                    0x0202cafd);
    g_assert_cmphex(qtest_readl(qts,
                                CANGYAO_PCIE_MMIO32 + 0x05004000), ==,
                    0x0202cafd);
    for (index = 16; index < 21; index++) {
        g_assert_cmphex(qtest_readl(qts,
                                    CANGYAO_PCIE_ECAM + index * 0x8000), ==,
                        0x000c1b36);
    }
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 3 * 0x8000), ==,
                    0x00131b36);
    qtest_writel(qts,
                 CANGYAO_PCIE_ECAM + 3 * 0x8000 + PCI_BASE_ADDRESS_0,
                 CANGYAO_PCIE_MMIO32 + 0x06000000);
    qtest_writew(qts, CANGYAO_PCIE_ECAM + 3 * 0x8000 + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readl(qts,
                                CANGYAO_PCIE_MMIO32 + 0x06000000 + 0x08), ==,
                    0x00000400);

    qtree = qtest_hmp(qts, "info qtree");
    g_assert_nonnull(strstr(qtree, "virtio-gpu-device"));
    g_assert_nonnull(strstr(qtree, "max_outputs = 7 (0x7)"));
    g_assert_nonnull(strstr(qtree, "virtio-sound-device"));
    g_assert_nonnull(strstr(qtree, "cangyao-nvme"));
    g_assert_nonnull(strstr(qtree, "cangyao-vserial"));
    g_assert_nonnull(strstr(qtree, "virtio-serial-device"));
    g_assert_nonnull(strstr(qtree, "bus: cangyao-vserial.0"));
    g_assert_nonnull(strstr(qtree, "cangyao-ctucan"));
    g_assert_nonnull(strstr(qtree, "ctucan_pci"));
    g_assert_nonnull(strstr(qtree, "cangyao-ufs"));
    g_assert_nonnull(strstr(qtree, "bus: cangyao-ufs"));
    g_assert_nonnull(strstr(qtree, "cangyao-vrng"));
    g_assert_nonnull(strstr(qtree, "virtio-rng-device"));
    g_assert_nonnull(strstr(qtree, "cangyao-tablet"));
    g_assert_nonnull(strstr(qtree, "virtio-tablet-device"));
    g_assert_nonnull(strstr(qtree, "cangyao-iommu"));
    g_assert_nonnull(strstr(qtree, "riscv-iommu"));
    g_assert_nonnull(strstr(qtree, "at24c-eeprom"));
    g_assert_nonnull(strstr(qtree, "tmp105"));
    g_assert_nonnull(strstr(qtree, "w25q64"));
    g_assert_nonnull(strstr(qtree, "pca9552"));
    g_free(qtree);

    qtest_quit(qts);
}

static void test_p2_gem_loopback_dma(void)
{
    static const uint8_t packet[] = {
        0x02, 0x00, 0x00, 0x00, 0x00, 0x01,
        0x02, 0x00, 0x00, 0x00, 0x00, 0x02,
        0x08, 0x00, 0x43, 0x41, 0x4e, 0x47,
        0x59, 0x41, 0x4f, 0x2d, 0x47, 0x45,
        0x4d, 0x2d, 0x44, 0x4d, 0x41, 0x2d,
        0x4c, 0x4f, 0x4f, 0x50, 0x42, 0x41,
        0x43, 0x4b, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    const uint64_t rx_desc = CANGYAO_RAM_BASE + 0x3000;
    const uint64_t tx_desc = CANGYAO_RAM_BASE + 0x3100;
    const uint64_t rx_buffer = CANGYAO_RAM_BASE + 0x4000;
    const uint64_t tx_buffer = CANGYAO_RAM_BASE + 0x4100;
    QTestState *qts;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    for (index = 0; index < G_N_ELEMENTS(packet); index++) {
        qtest_writeb(qts, tx_buffer + index, packet[index]);
        qtest_writeb(qts, rx_buffer + index, 0);
    }
    qtest_writel(qts, rx_desc, rx_buffer | GEM_RX_DESC_WRAP);
    qtest_writel(qts, rx_desc + sizeof(uint32_t), 0);
    qtest_writel(qts, tx_desc, tx_buffer);
    qtest_writel(qts, tx_desc + sizeof(uint32_t),
                 GEM_TX_DESC_WRAP | GEM_TX_DESC_LAST |
                 G_N_ELEMENTS(packet));

    cangyao_aplic_configure_source(qts, 300);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_RXQBASE, rx_desc);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_TXQBASE, tx_desc);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_NWCFG, GEM_NWCFG_PROMISC);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_IER, 0x07ffffff);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_NWCTRL,
                 GEM_NWCTRL_LOOPBACK_LOCAL | GEM_NWCTRL_ENABLE_RECEIVE |
                 GEM_NWCTRL_ENABLE_TRANSMIT | GEM_NWCTRL_TRANSMIT_START);

    for (index = 0; index < G_N_ELEMENTS(packet); index++) {
        g_assert_cmphex(qtest_readb(qts, rx_buffer + index), ==,
                        packet[index]);
    }
    g_assert_cmphex(qtest_readl(qts, tx_desc + sizeof(uint32_t)) &
                    GEM_TX_DESC_USED, ==, GEM_TX_DESC_USED);
    g_assert_cmphex(qtest_readl(qts, rx_desc) & GEM_RX_DESC_OWNERSHIP, ==,
                    GEM_RX_DESC_OWNERSHIP);
    cangyao_aplic_assert_pending(qts, 300);
    (void)qtest_readl(qts, CANGYAO_GEM0_BASE + GEM_ISR);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, 300);

    qtest_quit(qts);
}

static void cangyao_gem_socket_send(int fd, const uint8_t *packet,
                                    size_t packet_size)
{
    uint32_t frame_size = cpu_to_be32(packet_size);
    struct iovec iov[] = {
        { .iov_base = &frame_size, .iov_len = sizeof(frame_size) },
        { .iov_base = (uint8_t *)packet, .iov_len = packet_size },
    };

    g_assert_cmpint(writev(fd, iov, G_N_ELEMENTS(iov)), ==,
                    sizeof(frame_size) + packet_size);
}

static void cangyao_gem_socket_receive(QTestState *qts, int fd,
                                       uint8_t *packet, size_t packet_size)
{
    struct pollfd pollfd = { .fd = fd, .events = POLLIN };
    uint32_t frame_size;
    unsigned int i;

    for (i = 0; i < 1000; i++) {
        if (poll(&pollfd, 1, 0) == 1) {
            break;
        }
        qtest_clock_step(qts, 1000);
        g_usleep(1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmpint(recv(fd, &frame_size, sizeof(frame_size), MSG_WAITALL),
                    ==, sizeof(frame_size));
    g_assert_cmpuint(be32_to_cpu(frame_size), ==, packet_size);
    g_assert_cmpint(recv(fd, packet, packet_size, MSG_WAITALL), ==,
                    packet_size);
}

static void test_p2_gem_external_backend(void)
{
    static const uint8_t rx_packet[] = {
        0x02, 0x00, 0x00, 0x00, 0x00, 0x31,
        0x02, 0x00, 0x00, 0x00, 0x00, 0x32,
        0x08, 0x00, 0x43, 0x41, 0x4e, 0x47,
        0x59, 0x41, 0x4f, 0x2d, 0x47, 0x45,
        0x4d, 0x2d, 0x53, 0x4f, 0x43, 0x4b,
        0x45, 0x54, 0x2d, 0x52, 0x58,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    static const uint8_t tx_packet[] = {
        0x02, 0x00, 0x00, 0x00, 0x00, 0x41,
        0x02, 0x00, 0x00, 0x00, 0x00, 0x42,
        0x08, 0x00, 0x43, 0x41, 0x4e, 0x47,
        0x59, 0x41, 0x4f, 0x2d, 0x47, 0x45,
        0x4d, 0x2d, 0x53, 0x4f, 0x43, 0x4b,
        0x45, 0x54, 0x2d, 0x54, 0x58,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    const uint64_t rx_desc = CANGYAO_RAM_BASE + 0xd000;
    const uint64_t tx_desc = CANGYAO_RAM_BASE + 0xd100;
    const uint64_t rx_buffer = CANGYAO_RAM_BASE + 0xe000;
    const uint64_t tx_buffer = CANGYAO_RAM_BASE + 0xe100;
    GError *error = NULL;
    g_autofree char *pcap_path = NULL;
    g_autofree char *pcap_contents = NULL;
    QTestState *qts;
    uint8_t received_packet[sizeof(tx_packet)];
    gsize pcap_size;
    int pcap_fd;
    int sockets[2];
    unsigned int i;

    g_assert_cmpint(socketpair(AF_UNIX, SOCK_STREAM, 0, sockets), ==, 0);
    pcap_fd = g_file_open_tmp("cangyao-gem-XXXXXX", &pcap_path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(pcap_fd, >=, 0);
    close(pcap_fd);

    qts = qtest_initf("-machine cangyao-rv64 -nographic "
                      "-nic socket,fd=%d,model=cadence_gem,id=gem0 "
                      "-object filter-dump,id=gem0dump,netdev=gem0,file=%s",
                      sockets[1], pcap_path);
    g_assert_nonnull(qts);

    cangyao_aplic_configure_source(qts, CANGYAO_GEM0_IRQ);
    qtest_memset(qts, rx_buffer, 0, sizeof(rx_packet));
    qtest_bufwrite(qts, tx_buffer, tx_packet, sizeof(tx_packet));
    qtest_writel(qts, rx_desc, rx_buffer | GEM_RX_DESC_WRAP);
    qtest_writel(qts, rx_desc + sizeof(uint32_t), 0);
    qtest_writel(qts, tx_desc, tx_buffer);
    qtest_writel(qts, tx_desc + sizeof(uint32_t),
                 GEM_TX_DESC_WRAP | GEM_TX_DESC_LAST |
                 G_N_ELEMENTS(tx_packet));
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_RXQBASE, rx_desc);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_TXQBASE, tx_desc);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_NWCFG, GEM_NWCFG_PROMISC);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_IER, 0x07ffffff);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_NWCTRL,
                 GEM_NWCTRL_ENABLE_RECEIVE | GEM_NWCTRL_ENABLE_TRANSMIT);

    cangyao_gem_socket_send(sockets[0], rx_packet, sizeof(rx_packet));
    for (i = 0; i < 1000; i++) {
        if (qtest_readl(qts, rx_desc) & GEM_RX_DESC_OWNERSHIP) {
            break;
        }
        qtest_clock_step(qts, 1000);
        g_usleep(1000);
    }
    g_assert_cmpuint(i, <, 1000);
    {
        uint8_t received_rx[sizeof(rx_packet)];

        qtest_bufread(qts, rx_buffer, received_rx, sizeof(received_rx));
        g_assert_cmpmem(received_rx, sizeof(received_rx), rx_packet,
                        sizeof(rx_packet));
    }
    cangyao_aplic_assert_pending(qts, CANGYAO_GEM0_IRQ);
    (void)qtest_readl(qts, CANGYAO_GEM0_BASE + GEM_ISR);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_GEM0_IRQ);

    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_NWCTRL,
                 GEM_NWCTRL_ENABLE_RECEIVE | GEM_NWCTRL_ENABLE_TRANSMIT |
                 GEM_NWCTRL_TRANSMIT_START);
    cangyao_gem_socket_receive(qts, sockets[0], received_packet,
                               sizeof(received_packet));
    g_assert_cmpmem(received_packet, sizeof(received_packet), tx_packet,
                    sizeof(tx_packet));
    g_assert_cmphex(qtest_readl(qts, tx_desc + sizeof(uint32_t)) &
                    GEM_TX_DESC_USED, ==, GEM_TX_DESC_USED);
    cangyao_aplic_assert_pending(qts, CANGYAO_GEM0_IRQ);

    qtest_quit(qts);
    close(sockets[0]);
    close(sockets[1]);
    g_assert_true(g_file_get_contents(pcap_path, &pcap_contents, &pcap_size,
                                      &error));
    g_assert_no_error(error);
    g_assert_cmpuint(pcap_size, >, 24);
    g_assert_nonnull(memmem(pcap_contents, pcap_size, tx_packet,
                            sizeof(tx_packet)));
    g_assert_cmpint(unlink(pcap_path), ==, 0);
}

static void cangyao_sdhci_initialize_card(QTestState *qts, uint64_t base)
{
    uint16_t rca;

    qtest_writeb(qts, base + SDHC_SWRST, SDHC_RESET_ALL);
    qtest_writew(qts, base + SDHC_CLKCON,
                 SDHC_CLOCK_SDCLK_EN | SDHC_CLOCK_INT_STABLE |
                 SDHC_CLOCK_INT_EN);
    sdhci_cmd_regs(qts, base, 0, 0, 0, 0, SDHC_APP_CMD);
    sdhci_cmd_regs(qts, base, 0, 0, 0x41200000, 0, 41 << 8);
    sdhci_cmd_regs(qts, base, 0, 0, 0, 0, SDHC_ALL_SEND_CID);
    sdhci_cmd_regs(qts, base, 0, 0, 0, 0,
                   SDHC_SEND_RELATIVE_ADDR | SDHC_CMD_RESPONSE);
    rca = qtest_readl(qts, base + SDHC_RSPREG0) >> 16;
    g_assert_cmpuint(rca, !=, 0);
    sdhci_cmd_regs(qts, base, 0, 0, rca << 16, 0,
                   SDHC_SELECT_DESELECT_CARD);
    qtest_writew(qts, base + SDHCI_INT_STATUS, 0xffff);
}

static void cangyao_emmc_initialize_card(QTestState *qts, uint64_t base)
{
    qtest_writeb(qts, base + SDHC_SWRST, SDHC_RESET_ALL);
    qtest_writew(qts, base + SDHC_CLKCON,
                 SDHC_CLOCK_SDCLK_EN | SDHC_CLOCK_INT_STABLE |
                 SDHC_CLOCK_INT_EN);
    /* CMD0 returns the card to idle and clears sticky command status. */
    sdhci_cmd_regs(qts, base, 0, 0, 0, 0, 0);
    sdhci_cmd_regs(qts, base, 0, 0, 0x40ff8080, 0, SDHC_SEND_OP_COND);
    sdhci_cmd_regs(qts, base, 0, 0, 0, 0, SDHC_ALL_SEND_CID);
    sdhci_cmd_regs(qts, base, 0, 0, 1 << 16, 0, SDHC_SET_RELATIVE_ADDR);
    sdhci_cmd_regs(qts, base, 0, 0, 1 << 16, 0,
                   SDHC_SELECT_DESELECT_CARD);
    qtest_writew(qts, base + SDHCI_INT_STATUS, 0xffff);
}

static int cangyao_sdhci_create_image(char **path, const char *contents)
{
    GError *error = NULL;
    int fd;
    ssize_t written;

    fd = g_file_open_tmp("cangyao-sdhci-XXXXXX", path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, SDHCI_IMAGE_SIZE), ==, 0);
    written = pwrite(fd, contents, strlen(contents), 0);
    g_assert_cmpint(written, ==, strlen(contents));

    return fd;
}

static void test_p2_sdhci_data_irq(void)
{
    static const uint64_t sdhci_bases[] = {
        CANGYAO_SDHCI0_BASE,
        CANGYAO_SDHCI1_BASE,
        CANGYAO_SDHCI2_BASE,
    };
    static const char *initial_contents[] = {
        "cangyao-sdhci0-initial", "cangyao-sdhci1-initial",
        "cangyao-sdhci2-initial",
    };
    static const char *written_contents[] = {
        "cangyao-sdhci0-written", "cangyao-sdhci1-written",
        "cangyao-sdhci2-written",
    };
    QTestState *qts;
    char *paths[G_N_ELEMENTS(sdhci_bases)] = { NULL };
    unsigned int index;

    for (index = 0; index < G_N_ELEMENTS(sdhci_bases); index++) {
        int fd = cangyao_sdhci_create_image(&paths[index],
                                             initial_contents[index]);
        close(fd);
    }

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,auto-read-only=off "
                      "-drive if=sd,index=1,file=%s,format=raw,auto-read-only=off "
                      "-drive if=sd,index=2,file=%s,format=raw,auto-read-only=off",
                      paths[0], paths[1], paths[2]);
    g_assert_nonnull(qts);

    for (index = 0; index < G_N_ELEMENTS(sdhci_bases); index++) {
        uint64_t base = sdhci_bases[index];
        uint32_t source = CANGYAO_SDHCI0_IRQ + index;
        size_t initial_size = strlen(initial_contents[index]);
        char initial_readback[SDHCI_BLOCK_SIZE] = { 0 };

        g_assert_cmphex(qtest_readl(qts, base + SDHCI_PRNSTS) &
                        SDHCI_CARD_PRESENT, ==, SDHCI_CARD_PRESENT);
        cangyao_sdhci_initialize_card(qts, base);
        g_assert_cmpint(sdhci_read_cmd(qts, base, initial_readback,
                                       initial_size), ==, initial_size);
        g_assert_cmpmem(initial_readback, initial_size,
                        initial_contents[index], initial_size);

        cangyao_aplic_configure_source(qts, source);
        qtest_writew(qts, base + SDHCI_INT_STATUS_ENABLE, 0xffff);
        qtest_writew(qts, base + SDHCI_INT_SIGNAL_ENABLE, 0xffff);
        sdhci_write_cmd(qts, base, written_contents[index],
                        strlen(written_contents[index]), SDHCI_BLOCK_SIZE);
        g_assert_cmphex(qtest_readw(qts, base + SDHCI_INT_STATUS) &
                        (SDHCI_INT_CMD_COMPLETE |
                         SDHCI_INT_TRANSFER_COMPLETE), ==,
                        SDHCI_INT_CMD_COMPLETE |
                        SDHCI_INT_TRANSFER_COMPLETE);
        cangyao_aplic_assert_pending(qts, source);
        qtest_writew(qts, base + SDHCI_INT_STATUS, 0xffff);
        qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);

        qtest_writeb(qts, base + SDHCI_SWRST, SDHCI_RESET_ALL);
        g_assert_cmphex(qtest_readw(qts, base + SDHCI_BLKSIZE), ==, 0);
        g_assert_cmphex(qtest_readl(qts, base + SDHCI_PRNSTS) &
                        SDHCI_CARD_PRESENT, ==, SDHCI_CARD_PRESENT);
    }

    qtest_quit(qts);

    for (index = 0; index < G_N_ELEMENTS(sdhci_bases); index++) {
        char readback[SDHCI_BLOCK_SIZE] = { 0 };
        size_t written_size = strlen(written_contents[index]);
        int fd = open(paths[index], O_RDONLY);
        ssize_t bytes_read;

        g_assert_cmpint(fd, >=, 0);
        bytes_read = pread(fd, readback, written_size, 0);
        close(fd);
        g_assert_cmpint(bytes_read, ==, written_size);
        g_assert_cmpmem(readback, written_size,
                        written_contents[index], written_size);
        g_assert_cmpint(unlink(paths[index]), ==, 0);
        g_free(paths[index]);
    }
}

static void test_p2_emmc_migration(void)
{
    const char *payload = "cangyao-emmc-migration";
    g_autofree char *image = NULL;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src;
    QTestState *dst;
    char readback[SDHCI_BLOCK_SIZE] = { 0 };
    int fd;

    fd = g_file_open_tmp("cangyao-emmc-migration-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, 11 * 1024 * 1024), ==, 0);
    close(fd);

    tmpdir = g_dir_make_tmp("cangyao-emmc-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                      "-accel tcg -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,"
                      "auto-read-only=off", image);
    dst = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                      "-accel tcg -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,"
                      "auto-read-only=off -incoming %s", image, uri);

    cangyao_emmc_initialize_card(src, CANGYAO_SDHCI0_BASE);
    sdhci_write_cmd(src, CANGYAO_SDHCI0_BASE, payload, strlen(payload),
                    SDHCI_BLOCK_SIZE);
    g_assert_cmpint(sdhci_read_cmd(src, CANGYAO_SDHCI0_BASE, readback,
                                   strlen(payload)), ==, strlen(payload));
    g_assert_cmpmem(readback, strlen(payload), payload, strlen(payload));

    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);

    memset(readback, 0, sizeof(readback));
    g_assert_cmpint(sdhci_read_cmd(dst, CANGYAO_SDHCI0_BASE, readback,
                                   strlen(payload)), ==, strlen(payload));
    g_assert_cmpmem(readback, strlen(payload), payload, strlen(payload));

    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
    g_assert_cmpint(g_unlink(image), ==, 0);
}

static void cangyao_emmc_start_block(QTestState *qts, unsigned cmd)
{
    uint64_t base = CANGYAO_SDHCI0_BASE;

    qtest_writew(qts, base + SDHCI_INT_STATUS_ENABLE, 0xffff);
    qtest_writew(qts, base + SDHCI_INT_STATUS, 0xffff);
    /* R1 is response type 2, not the R1b (busy) type 3. */
    sdhci_cmd_regs(qts, base, SDHCI_BLOCK_SIZE, 1, 0,
                   SDHC_TRNS_BLK_CNT_EN | (cmd == 17 ? SDHC_TRNS_READ : 0),
                   (cmd << 8) | 2 | SDHC_CMD_DATA_PRESENT);
}

static void cangyao_emmc_write_fifo(QTestState *qts, const uint8_t *data,
                                   unsigned start, unsigned end)
{
    for (unsigned i = start; i < end; i += 4) {
        qtest_writel(qts, CANGYAO_SDHCI0_BASE + SDHC_BDATA,
                     ldl_le_p(data + i));
    }
}

static void test_p2_emmc_cmd24_migration(gconstpointer opaque)
{
    unsigned boundary = GPOINTER_TO_UINT(opaque);
    g_autofree char *image = NULL;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    uint8_t payload[SDHCI_BLOCK_SIZE], readback[SDHCI_BLOCK_SIZE];
    QTestState *src, *dst;
    int fd;

    for (unsigned i = 0; i < sizeof(payload); i++) {
        payload[i] = (i * 37 + 0x5a) ^ (i >> 3);
    }
    fd = g_file_open_tmp("cangyao-emmc-cmd24-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, 11 * MiB), ==, 0);
    tmpdir = g_dir_make_tmp("cangyao-cmd24-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                      "-bios none -accel tcg -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,"
                      "auto-read-only=off", image);
    dst = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                      "-bios none -accel tcg -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,"
                      "auto-read-only=off -incoming %s", image, uri);
    cangyao_emmc_initialize_card(src, CANGYAO_SDHCI0_BASE);
    cangyao_emmc_start_block(src, 24);
    cangyao_emmc_write_fifo(src, payload, 0, boundary);
    g_assert_cmphex(qtest_readw(src, CANGYAO_SDHCI0_BASE + SDHCI_INT_STATUS) &
                    SDHCI_INT_TRANSFER_COMPLETE, ==,
                    boundary == sizeof(payload) ?
                    SDHCI_INT_TRANSFER_COMPLETE : 0);
    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    /* Activate the migrated block backend before sending the remaining data. */
    qtest_qmp_assert_success(dst, "{ 'execute': 'cont' }");
    qtest_qmp_assert_success(dst, "{ 'execute': 'stop' }");
    cangyao_emmc_write_fifo(dst, payload, boundary, sizeof(payload));
    g_assert_cmphex(qtest_readw(dst, CANGYAO_SDHCI0_BASE + SDHCI_INT_STATUS) &
                    SDHCI_INT_TRANSFER_COMPLETE, ==,
                    SDHCI_INT_TRANSFER_COMPLETE);
    qtest_quit(src);
    qtest_quit(dst);
    g_assert_cmpint(pread(fd, readback, sizeof(readback), 3 * MiB), ==,
                    sizeof(readback));
    close(fd);
    g_unlink(socket_path);
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
    g_assert_cmpint(g_unlink(image), ==, 0);
    g_test_message("CMD24 migration boundary=%u: compare all 512 disk bytes",
                   boundary);
    g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
}

static void test_p2_emmc_cmd24_legacy_migration(gconstpointer opaque)
{
    unsigned boundary = GPOINTER_TO_UINT(opaque);
    const char *legacy_binary = g_getenv("CANGYAO_LEGACY_QEMU_BINARY");
    g_autofree char *image = NULL;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    g_autofree char *source_args = NULL;
    GError *error = NULL;
    uint8_t payload[SDHCI_BLOCK_SIZE], readback[SDHCI_BLOCK_SIZE];
    QTestState *src, *dst;
    int fd;

    if (!legacy_binary || !*legacy_binary) {
        g_test_skip("CANGYAO_LEGACY_QEMU_BINARY is not set");
        return;
    }

    for (unsigned i = 0; i < sizeof(payload); i++) {
        payload[i] = (i * 37 + 0x5a) ^ (i >> 3);
    }
    fd = g_file_open_tmp("cangyao-emmc-legacy-cmd24-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, 11 * MiB), ==, 0);
    tmpdir = g_dir_make_tmp("cangyao-legacy-cmd24-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    source_args = g_strdup_printf(
        "-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
        "-bios none -accel tcg -S -nographic "
        "-drive if=sd,index=0,file=%s,format=raw,auto-read-only=off", image);
    src = qtest_init_ext("CANGYAO_LEGACY_QEMU_BINARY", source_args, NULL,
                         true);
    dst = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                      "-bios none -accel tcg -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,"
                      "auto-read-only=off -incoming %s", image, uri);

    cangyao_emmc_initialize_card(src, CANGYAO_SDHCI0_BASE);
    cangyao_emmc_start_block(src, 24);
    cangyao_emmc_write_fifo(src, payload, 0, boundary);
    g_assert_cmphex(qtest_readw(src, CANGYAO_SDHCI0_BASE + SDHCI_INT_STATUS) &
                    SDHCI_INT_TRANSFER_COMPLETE, ==, 0);
    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    qtest_qmp_assert_success(dst, "{ 'execute': 'cont' }");
    qtest_qmp_assert_success(dst, "{ 'execute': 'stop' }");
    cangyao_emmc_write_fifo(dst, payload, boundary, sizeof(payload));
    g_assert_cmphex(qtest_readw(dst, CANGYAO_SDHCI0_BASE + SDHCI_INT_STATUS) &
                    SDHCI_INT_TRANSFER_COMPLETE, ==,
                    SDHCI_INT_TRANSFER_COMPLETE);
    qtest_quit(src);
    qtest_quit(dst);
    g_assert_cmpint(pread(fd, readback, sizeof(readback), 3 * MiB), ==,
                    sizeof(readback));
    close(fd);
    g_unlink(socket_path);
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
    g_assert_cmpint(g_unlink(image), ==, 0);
    g_test_message("legacy v2 CMD24 migration boundary=%u: "
                   "compare all 512 disk bytes", boundary);
    g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
}

static void test_p2_emmc_idle_legacy_migration(gconstpointer opaque)
{
    bool legacy_source = GPOINTER_TO_UINT(opaque);
    const char *legacy_binary = g_getenv("CANGYAO_LEGACY_QEMU_BINARY");
    g_autofree char *image = NULL;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    g_autofree char *args = NULL;
    GError *error = NULL;
    uint8_t payload[SDHCI_BLOCK_SIZE] = { 0x42 };
    uint8_t readback[sizeof(payload)];
    QTestState *src, *dst;
    int fd;

    if (!legacy_binary || !*legacy_binary) {
        g_test_skip("CANGYAO_LEGACY_QEMU_BINARY is not set");
        return;
    }

    fd = g_file_open_tmp("cangyao-emmc-idle-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, 11 * MiB), ==, 0);
    tmpdir = g_dir_make_tmp("cangyao-emmc-idle-migrate-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    args = g_strdup_printf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                           "-bios none -accel tcg -S -nographic "
                           "-drive if=sd,index=0,file=%s,format=raw,"
                           "auto-read-only=off", image);
    if (legacy_source) {
        src = qtest_init_ext("CANGYAO_LEGACY_QEMU_BINARY", args, NULL, true);
        dst = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                          "-bios none -accel tcg -S -nographic "
                          "-drive if=sd,index=0,file=%s,format=raw,"
                          "auto-read-only=off -incoming %s", image, uri);
    } else {
        src = qtest_init(args);
        g_free(args);
        args = g_strdup_printf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                               "-bios none -accel tcg -S -nographic "
                               "-drive if=sd,index=0,file=%s,format=raw,"
                               "auto-read-only=off -incoming %s", image, uri);
        dst = qtest_init_ext("CANGYAO_LEGACY_QEMU_BINARY", args, NULL, true);
    }

    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    qtest_qmp_assert_success(dst, "{ 'execute': 'cont' }");
    qtest_qmp_assert_success(dst, "{ 'execute': 'stop' }");
    cangyao_emmc_initialize_card(dst, CANGYAO_SDHCI0_BASE);
    cangyao_emmc_start_block(dst, 24);
    cangyao_emmc_write_fifo(dst, payload, 0, sizeof(payload));
    qtest_quit(src);
    qtest_quit(dst);
    g_assert_cmpint(pread(fd, readback, sizeof(readback), 3 * MiB), ==,
                    sizeof(readback));
    close(fd);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
    g_assert_cmpint(g_unlink(image), ==, 0);
    g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
}

static void test_p2_emmc_legacy_multiblock_migration(gconstpointer opaque)
{
    unsigned cmd = GPOINTER_TO_UINT(opaque);
    const char *legacy_binary = g_getenv("CANGYAO_LEGACY_QEMU_BINARY");
    g_autofree char *image = NULL;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    g_autofree char *args = NULL;
    GError *error = NULL;
    uint8_t payload[2 * SDHCI_BLOCK_SIZE], readback[sizeof(payload)];
    QTestState *src, *dst;
    int fd;

    g_assert_true(cmd == 18 || cmd == 25);
    if (!legacy_binary || !*legacy_binary) {
        g_test_skip("CANGYAO_LEGACY_QEMU_BINARY is not set");
        return;
    }
    for (unsigned i = 0; i < sizeof(payload); i++) {
        payload[i] = (i * 29 + 0x63) ^ (i >> 2);
    }
    fd = g_file_open_tmp("cangyao-emmc-multiblock-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, 11 * MiB), ==, 0);
    if (cmd == 18) {
        g_assert_cmpint(pwrite(fd, payload, sizeof(payload), 3 * MiB), ==,
                        sizeof(payload));
    }
    tmpdir = g_dir_make_tmp("cangyao-emmc-multiblock-migrate-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    args = g_strdup_printf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                           "-bios none -accel tcg -S -nographic "
                           "-drive if=sd,index=0,file=%s,format=raw,"
                           "auto-read-only=off", image);
    src = qtest_init_ext("CANGYAO_LEGACY_QEMU_BINARY", args, NULL, true);
    dst = qtest_initf("-machine cangyao-rv64-1.2,emmc=on,migration-safe=on "
                      "-bios none -accel tcg -S -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw,"
                      "auto-read-only=off -incoming %s", image, uri);
    cangyao_emmc_initialize_card(src, CANGYAO_SDHCI0_BASE);
    sdhci_cmd_regs(src, CANGYAO_SDHCI0_BASE, SDHCI_BLOCK_SIZE, 2, 0,
                   SDHC_TRNS_MULTI | SDHC_TRNS_BLK_CNT_EN |
                   (cmd == 18 ? SDHC_TRNS_READ : 0),
                   (cmd << 8) | 2 | SDHC_CMD_DATA_PRESENT);
    if (cmd == 18) {
        for (unsigned i = 0; i < 256; i += 4) {
            stl_le_p(readback + i, qtest_readl(src,
                       CANGYAO_SDHCI0_BASE + SDHC_BDATA));
        }
        g_assert_cmpmem(readback, 256, payload, 256);
    } else {
        cangyao_emmc_write_fifo(src, payload, 0, 256);
    }

    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    qtest_qmp_assert_success(dst, "{ 'execute': 'cont' }");
    qtest_qmp_assert_success(dst, "{ 'execute': 'stop' }");
    if (cmd == 18) {
        for (unsigned i = 256; i < sizeof(readback); i += 4) {
            stl_le_p(readback + i, qtest_readl(dst,
                       CANGYAO_SDHCI0_BASE + SDHC_BDATA));
        }
        g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
    } else {
        cangyao_emmc_write_fifo(dst, payload, 256, sizeof(payload));
        sdhci_cmd_regs(dst, CANGYAO_SDHCI0_BASE, 0, 0, 0, 0,
                       (12 << 8) | 2);
    }
    qtest_quit(src);
    qtest_quit(dst);
    g_assert_cmpint(pread(fd, readback, sizeof(readback), 3 * MiB), ==,
                    sizeof(readback));
    close(fd);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
    g_assert_cmpint(g_unlink(image), ==, 0);
    if (cmd == 25) {
        g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
    }
}

static uint32_t cangyao_emmc_card_status(QTestState *qts, uint32_t rca)
{
    sdhci_cmd_regs(qts, CANGYAO_SDHCI0_BASE, 0, 0, rca, 0,
                   (13 << 8) | 2);
    return qtest_readl(qts, CANGYAO_SDHCI0_BASE + SDHC_RSPREG0);
}

static uint32_t cangyao_sd_written_blocks(QTestState *qts, uint32_t rca)
{
    uint64_t base = CANGYAO_SDHCI0_BASE;

    sdhci_cmd_regs(qts, base, 0, 0, rca, 0, SDHC_APP_CMD | 2);
    sdhci_cmd_regs(qts, base, 4, 1, 0,
                   SDHC_TRNS_READ | SDHC_TRNS_BLK_CNT_EN,
                   (22 << 8) | 2 | SDHC_CMD_DATA_PRESENT);
    return qtest_readl(qts, base + SDHC_BDATA);
}

static void test_p2_emmc_backend_error(gconstpointer opaque)
{
    unsigned mode = GPOINTER_TO_UINT(opaque);
    bool read_error = mode == 1;
    bool emmc = mode != 2;
    uint64_t offset = emmc ? 3 * MiB : 0;
    uint64_t base = CANGYAO_SDHCI0_BASE;
    uint32_t status, rca, count = 0;
    uint8_t payload[SDHCI_BLOCK_SIZE], readback[SDHCI_BLOCK_SIZE];
    uint8_t zeros[SDHCI_BLOCK_SIZE] = { 0 };
    GError *error = NULL;
    g_autofree char *image = NULL;
    g_autofree char *config = NULL;
    g_autofree char *config_data = g_strdup_printf(
        "[inject-error]\nevent = \"%s_aio\"\nerrno = \"5\"\n"
        "once = \"on\"\n", read_error ? "read" : "write");
    QTestState *qts;
    int fd, config_fd;

    for (unsigned i = 0; i < sizeof(payload); i++) {
        payload[i] = (i * 19 + 0x7b) ^ (i >> 2);
    }
    fd = g_file_open_tmp("cangyao-emmc-eio-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, emmc ? 11 * MiB : SDHCI_IMAGE_SIZE), ==, 0);
    if (read_error) {
        g_assert_cmpint(pwrite(fd, payload, sizeof(payload), offset), ==,
                        sizeof(payload));
    }
    config_fd = g_file_open_tmp("cangyao-emmc-blkdebug-XXXXXX", &config,
                                &error);
    g_assert_no_error(error);
    g_assert_cmpint(config_fd, >=, 0);
    close(config_fd);
    g_assert_true(g_file_set_contents(config, config_data, -1, &error));
    g_assert_no_error(error);
    qts = qtest_initf("-machine cangyao-rv64,emmc=%s -bios none -S -nographic "
                      "-drive if=sd,index=0,file=blkdebug:%s:%s,format=raw,"
                      "auto-read-only=off", emmc ? "on" : "off", config, image);
    if (emmc) {
        cangyao_emmc_initialize_card(qts, base);
    } else {
        cangyao_sdhci_initialize_card(qts, base);
    }
    rca = qtest_readl(qts, base + SDHC_ARGUMENT);
    cangyao_emmc_start_block(qts, read_error ? 17 : 24);
    if (read_error) {
        status = qtest_readl(qts, base + SDHC_RSPREG0);
        for (unsigned i = 0; i < sizeof(readback); i += 4) {
            stl_le_p(readback + i, qtest_readl(qts, base + SDHC_BDATA));
        }
        g_assert_cmpmem(readback, sizeof(readback), zeros, sizeof(zeros));
    } else {
        cangyao_emmc_write_fifo(qts, payload, 0, sizeof(payload));
        status = cangyao_emmc_card_status(qts, rca);
        g_assert_cmpint(pread(fd, readback, sizeof(readback), offset), ==,
                        sizeof(readback));
        g_assert_cmpmem(readback, sizeof(readback), zeros, sizeof(zeros));
        if (!emmc) {
            count = cangyao_sd_written_blocks(qts, rca);
        }
    }
    g_test_message("%s EIO: R1=0x%08x successful SD blocks=%u",
                   read_error ? "read" : "write", status, count);
    /* R1 ERROR reports a media failure, not an SDHCI wire/CRC failure. */
    g_assert_cmphex(status & (1 << 19), ==, 1 << 19);
    g_assert_cmpuint(count, ==, 0);
    g_assert_cmphex(cangyao_emmc_card_status(qts, rca) & (1 << 19), ==, 0);
    cangyao_emmc_start_block(qts, read_error ? 17 : 24);
    if (read_error) {
        for (unsigned i = 0; i < sizeof(readback); i += 4) {
            stl_le_p(readback + i, qtest_readl(qts, base + SDHC_BDATA));
        }
        g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
    } else {
        cangyao_emmc_write_fifo(qts, payload, 0, sizeof(payload));
        if (!emmc) {
            g_assert_cmpuint(cangyao_sd_written_blocks(qts, rca), ==, 1);
        }
    }
    g_assert_cmphex(cangyao_emmc_card_status(qts, rca) & (1 << 19), ==, 0);
    qtest_quit(qts);
    g_assert_cmpint(pread(fd, readback, sizeof(readback), offset), ==,
                    sizeof(readback));
    close(fd);
    g_assert_cmpint(g_unlink(image), ==, 0);
    g_assert_cmpint(g_unlink(config), ==, 0);
    g_assert_cmpmem(readback, sizeof(readback), payload, sizeof(payload));
}

static void test_p2_emmc_rejects_gp_partitions(void)
{
    static const char * const payloads[] = {
        "cangyao-emmc-user", "cangyao-emmc-boot0", "cangyao-emmc-boot1",
    };
    static const off_t offsets[] = { 3 * MiB, 0, MiB };
    static const unsigned accesses[] = { 3, 1 }; /* WRITE_BYTE, SET_BITS */
    const unsigned part_config = 179;
    const uint32_t switch_error = 1U << 7;
    const uint64_t base = CANGYAO_SDHCI0_BASE;
    g_autofree char *image = NULL;
    GError *error = NULL;
    QTestState *qts;
    int fd;

    fd = g_file_open_tmp("cangyao-emmc-gp-XXXXXX", &image, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, 11 * MiB), ==, 0);
    for (unsigned part = 0; part < G_N_ELEMENTS(payloads); part++) {
        size_t len = strlen(payloads[part]);

        g_assert_cmpint(pwrite(fd, payloads[part], len, offsets[part]), ==,
                        len);
    }
    close(fd);
    qts = qtest_initf("-machine cangyao-rv64,emmc=on -nographic "
                      "-drive if=sd,index=0,file=%s,format=raw", image);
    g_assert_cmpint(g_unlink(image), ==, 0);
    for (unsigned part = 0; part < G_N_ELEMENTS(payloads); part++) {
        for (unsigned a = 0; a < G_N_ELEMENTS(accesses); a++) {
            for (unsigned gp = 4; gp <= 7; gp++) {
                uint8_t ext_csd[SDHCI_BLOCK_SIZE];
                char readback[SDHCI_BLOCK_SIZE] = { 0 };
                size_t len = strlen(payloads[part]);
                uint8_t config = 8 | part;
                uint32_t status;

                cangyao_emmc_initialize_card(qts, base);
                /* CMD6 updates PARTITION_CONFIG, preserving boot enable. */
                sdhci_cmd_regs(qts, base, 0, 0,
                               (3U << 24) | (part_config << 16) |
                               (config << 8),
                               0, (6 << 8) | SDHC_CMD_RESPONSE);
                g_assert_cmphex(qtest_readl(qts, base + SDHC_RSPREG0) &
                                switch_error, ==, 0);

                g_test_message("active=%u access=%u gp=%u",
                               part, accesses[a], gp);
                sdhci_cmd_regs(qts, base, 0, 0,
                               (accesses[a] << 24) | (part_config << 16) |
                               ((8 | gp) << 8),
                               0, (6 << 8) | SDHC_CMD_RESPONSE);
                status = qtest_readl(qts, base + SDHC_RSPREG0);
                g_assert_cmpint(sdhci_read_cmd(qts, base, readback, len),
                                ==, len);
                g_assert_cmpmem(readback, len, payloads[part], len);
                g_assert_cmphex(status & switch_error, ==, switch_error);

                sdhci_cmd_regs(qts, base, SDHCI_BLOCK_SIZE, 1, 0,
                               SDHC_TRNS_READ | SDHC_TRNS_BLK_CNT_EN,
                               (8 << 8) | SDHC_CMD_DATA_PRESENT);
                for (unsigned i = 0; i < sizeof(ext_csd); i += 4) {
                    stl_le_p(ext_csd + i, qtest_readl(qts, base + SDHC_BDATA));
                }
                g_assert_cmphex(ext_csd[part_config], ==, config);
            }
        }
    }
    qtest_quit(qts);
}

static void test_p2_board_backends(void)
{
    static const uint64_t sdhci_bases[] = {
        CANGYAO_SDHCI0_BASE,
        CANGYAO_SDHCI1_BASE,
        CANGYAO_SDHCI2_BASE,
    };
    QTestState *qts;
    g_autofree char *qtree = NULL;
    unsigned int index;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=sd,index=0,file=null-co://,format=raw "
                      "-drive if=sd,index=1,file=null-co://,format=raw "
                      "-drive if=sd,index=2,file=null-co://,format=raw "
                      "-nic hubport,model=cadence_gem,id=gem0,hubid=0");
    g_assert_nonnull(qts);

    for (index = 0; index < G_N_ELEMENTS(sdhci_bases); index++) {
        g_assert_cmphex(qtest_readl(qts, sdhci_bases[index] + SDHCI_PRNSTS) &
                        SDHCI_CARD_PRESENT, ==, SDHCI_CARD_PRESENT);
    }

    qtree = qtest_hmp(qts, "info qtree");
    g_assert_nonnull(strstr(qtree, "dev: cadence_gem"));
    g_assert_nonnull(strstr(qtree, "netdev = \"gem0\""));
    g_assert_nonnull(strstr(qtree, "dev: sd-card"));

    qtest_quit(qts);
}

static void test_sdhci0_register(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writew(qts, CANGYAO_SDHCI0_BASE + SDHCI_BLKSIZE, 512);
    g_assert_cmphex(qtest_readw(qts, CANGYAO_SDHCI0_BASE + SDHCI_BLKSIZE),
                    ==, 512);
    qtest_writeb(qts, CANGYAO_SDHCI0_BASE + SDHCI_SWRST, SDHCI_RESET_ALL);
    g_assert_cmphex(qtest_readw(qts, CANGYAO_SDHCI0_BASE + SDHCI_BLKSIZE),
                    ==, 0);

    qtest_quit(qts);
}

static void test_ahci_register(void)
{
    QTestState *qts;
    uint32_t ports;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    ports = qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PI);
    g_assert_cmphex(ports, !=, 0);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_GHC, AHCI_GHC_HR);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_GHC) & AHCI_GHC_HR,
                    ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PI), ==, ports);

    qtest_quit(qts);
}

static void test_p2_ahci_disk(void)
{
    static const uint8_t initial[AHCI_SECTOR_SIZE] = "cangyao-ahci-read";
    static const uint8_t written[AHCI_SECTOR_SIZE] = "cangyao-ahci-written";
    const uint64_t clb = CANGYAO_RAM_BASE + 0x8000;
    const uint64_t fb = CANGYAO_RAM_BASE + 0x9000;
    const uint64_t write_table = CANGYAO_RAM_BASE + 0xa000;
    const uint64_t read_table = CANGYAO_RAM_BASE + 0xa100;
    const uint64_t write_buffer = CANGYAO_RAM_BASE + 0xb000;
    const uint64_t read_buffer = CANGYAO_RAM_BASE + 0xc000;
    CangyaoAHCICommandHeader header;
    CangyaoAHCIPRD prd;
    uint8_t fis[20] = { 0 };
    char *path = NULL;
    GError *error = NULL;
    QTestState *qts;
    int fd;
    unsigned int i;

    fd = g_file_open_tmp("cangyao-ahci-XXXXXX", &path, &error);
    g_assert_no_error(error);
    g_assert_cmpint(fd, >=, 0);
    g_assert_cmpint(ftruncate(fd, AHCI_IMAGE_SIZE), ==, 0);
    g_assert_cmpint(pwrite(fd, initial, sizeof(initial), 0),
                    ==, sizeof(initial));
    close(fd);

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=none,id=satadisk,file=%s,format=raw,"
                      "auto-read-only=off "
                      "-device ide-hd,bus=ide.0,drive=satadisk,id=sata0",
                      path);
    g_assert_nonnull(qts);

    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PI), ==, 1);
    cangyao_aplic_configure_source(qts, CANGYAO_AHCI_IRQ);
    qtest_memset(qts, clb, 0, 1024);
    qtest_memset(qts, fb, 0, 256);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_GHC,
                 AHCI_GHC_AE);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0, clb);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + 0x04, clb >> 32);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + 0x08, fb);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + 0x0c, fb >> 32);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_SERR,
                 UINT32_MAX);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_IS,
                 UINT32_MAX);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_IS, 1);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_IE,
                 UINT32_MAX);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_CMD,
                 AHCI_PX_CMD_FRE | AHCI_PX_CMD_ST);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 +
                                AHCI_PX_CMD) &
                    (AHCI_PX_CMD_CR | AHCI_PX_CMD_FR), ==,
                    AHCI_PX_CMD_CR | AHCI_PX_CMD_FR);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 +
                                AHCI_PX_SSTS) & 0xf, ==,
                    AHCI_SSTS_DET_ESTABLISHED);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_IS,
                 UINT32_MAX);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_IS, 1);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_AHCI_IRQ);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_GHC,
                 AHCI_GHC_AE | AHCI_GHC_IE);

    qtest_bufwrite(qts, write_buffer, written, sizeof(written));
    qtest_memset(qts, write_table, 0, 0x100);
    memset(&header, 0, sizeof(header));
    header.flags = cpu_to_le16(AHCI_CMDH_CFL | AHCI_CMDH_WRITE);
    header.prdtl = cpu_to_le16(1);
    header.ctba = cpu_to_le64(write_table);
    qtest_memwrite(qts, clb, &header, sizeof(header));
    fis[0] = AHCI_REG_H2D_FIS;
    fis[1] = AHCI_REG_H2D_FIS_CMD;
    fis[2] = AHCI_CMD_WRITE_DMA_EXT;
    fis[7] = AHCI_ATA_DEVICE_LBA;
    fis[12] = 1;
    qtest_memwrite(qts, write_table, fis, sizeof(fis));
    prd.dba = cpu_to_le64(write_buffer);
    prd.reserved = 0;
    prd.dbc = cpu_to_le32((AHCI_SECTOR_SIZE - 1) | 0x80000000);
    qtest_memwrite(qts, write_table + 0x80, &prd, sizeof(prd));
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_CI, 1);

    for (i = 0; i < 1000; i++) {
        if (!(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_CI) &
              1)) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 +
                                AHCI_PX_TFD) &
                    (AHCI_PX_TFD_BSY | AHCI_PX_TFD_DRQ), ==, 0);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 +
                                AHCI_PX_IS) & AHCI_PX_IS_DHRS, ==,
                    AHCI_PX_IS_DHRS);
    qtest_memread(qts, clb, &header, sizeof(header));
    g_assert_cmpuint(le32_to_cpu(header.prdbc), ==, AHCI_SECTOR_SIZE);
    cangyao_aplic_assert_pending(qts, CANGYAO_AHCI_IRQ);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_IS,
                 UINT32_MAX);
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_IS, 1);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_AHCI_IRQ);

    qtest_memset(qts, read_buffer, 0, AHCI_SECTOR_SIZE);
    qtest_memset(qts, read_table, 0, 0x100);
    memset(&header, 0, sizeof(header));
    header.flags = cpu_to_le16(AHCI_CMDH_CFL);
    header.prdtl = cpu_to_le16(1);
    header.ctba = cpu_to_le64(read_table);
    qtest_memwrite(qts, clb, &header, sizeof(header));
    fis[2] = AHCI_CMD_READ_DMA_EXT;
    qtest_memwrite(qts, read_table, fis, sizeof(fis));
    prd.dba = cpu_to_le64(read_buffer);
    qtest_memwrite(qts, read_table + 0x80, &prd, sizeof(prd));
    qtest_writel(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_CI, 1);

    for (i = 0; i < 1000; i++) {
        if (!(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 + AHCI_PX_CI) &
              1)) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_AHCI_BASE + AHCI_PORT0 +
                                AHCI_PX_IS) & AHCI_PX_IS_DHRS, ==,
                    AHCI_PX_IS_DHRS);
    qtest_memread(qts, clb, &header, sizeof(header));
    g_assert_cmpuint(le32_to_cpu(header.prdbc), ==, AHCI_SECTOR_SIZE);
    cangyao_aplic_assert_pending(qts, CANGYAO_AHCI_IRQ);
    {
        uint8_t readback[AHCI_SECTOR_SIZE];

        qtest_bufread(qts, read_buffer, readback, sizeof(readback));
        g_assert_cmpmem(readback, sizeof(readback), written, sizeof(written));
    }

    qtest_quit(qts);
    fd = open(path, O_RDONLY);
    g_assert_cmpint(fd, >=, 0);
    {
        uint8_t host_readback[AHCI_SECTOR_SIZE];

        g_assert_cmpint(pread(fd, host_readback, sizeof(host_readback), 0),
                        ==, sizeof(host_readback));
        g_assert_cmpmem(host_readback, sizeof(host_readback), written,
                        sizeof(written));
    }
    close(fd);
    g_assert_cmpint(unlink(path), ==, 0);
    g_free(path);
}

static void test_gem0_register(void)
{
    QTestState *qts;
    uint32_t phy_id1;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_NWCTRL,
                 GEM_NWCTRL_MAN_PORT_EN);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_GEM0_BASE + GEM_NWCTRL), ==,
                    GEM_NWCTRL_MAN_PORT_EN);
    qtest_writel(qts, CANGYAO_GEM0_BASE + GEM_PHYMNTNC,
                 GEM_PHYMNTNC_OP_READ | GEM_PHYMNTNC_PHY_ADDR(0) |
                 GEM_PHYMNTNC_REG_ADDR(GEM_PHY_ID1));
    phy_id1 = qtest_readl(qts, CANGYAO_GEM0_BASE + GEM_PHYMNTNC) & 0xffff;
    g_assert_cmphex(phy_id1, ==, 0x0141);

    qtest_quit(qts);
}

static uint8_t cangyao_pci_find_capability(QTestState *qts, uint64_t ecam,
                                           uint8_t cap_id)
{
    uint8_t capability = qtest_readb(qts, ecam + PCI_CAPABILITY_LIST);
    unsigned int count = 0;

    while (capability && count++ < 48) {
        if (qtest_readb(qts, ecam + capability + PCI_CAP_LIST_ID) == cap_id) {
            return capability;
        }
        capability = qtest_readb(qts, ecam + capability + PCI_CAP_LIST_NEXT);
    }

    return 0;
}

static uint16_t cangyao_pci_find_ext_capability(QTestState *qts,
                                                uint64_t ecam,
                                                uint16_t cap_id)
{
    uint16_t capability = 0x100;
    unsigned int count = 0;

    while (capability && count++ < 256) {
        uint32_t header = qtest_readl(qts, ecam + capability);

        if (CANGYAO_PCI_EXT_CAP_ID(header) == cap_id) {
            return capability;
        }
        capability = CANGYAO_PCI_EXT_CAP_NEXT(header);
    }

    return 0;
}

static unsigned int cangyao_string_count(const char *text,
                                         const char *needle)
{
    const char *match;
    unsigned int count = 0;

    for (match = text; (match = strstr(match, needle)); match++) {
        count++;
    }

    return count;
}

static uint8_t cangyao_virtio_pci_find_capability(QTestState *qts,
                                                  uint64_t ecam,
                                                  uint8_t cfg_type)
{
    uint8_t capability = qtest_readb(qts, ecam + PCI_CAPABILITY_LIST);
    unsigned int count = 0;

    while (capability && count++ < 48) {
        if (qtest_readb(qts, ecam + capability + VIRTIO_PCI_CAP_VNDR) ==
                PCI_CAP_ID_VNDR &&
            qtest_readb(qts, ecam + capability + VIRTIO_PCI_CAP_CFG_TYPE) ==
                cfg_type) {
            return capability;
        }
        capability = qtest_readb(qts, ecam + capability + PCI_CAP_LIST_NEXT);
    }

    return 0;
}

static void cangyao_virtio_pci_probe_common(QTestState *qts, uint64_t ecam,
                                             uint64_t bar_base)
{
    uint8_t capability = cangyao_virtio_pci_find_capability(
        qts, ecam, VIRTIO_PCI_CAP_COMMON_CFG);
    uint8_t bar;
    uint64_t common;
    uint32_t features;
    uint8_t status;

    g_assert_cmpuint(capability, !=, 0);
    bar = qtest_readb(qts, ecam + capability + VIRTIO_PCI_CAP_BAR);
    g_assert_cmpuint(bar, <, 5);
    qtest_writel(qts, ecam + PCI_BASE_ADDRESS_0 + 4 * (bar + 1),
                 bar_base >> 32);
    qtest_writel(qts, ecam + PCI_BASE_ADDRESS_0 + 4 * bar,
                 bar_base & 0xffffffff);
    qtest_writew(qts, ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);

    common = bar_base + qtest_readl(qts, ecam + capability +
                                     VIRTIO_PCI_CAP_OFFSET);
    qtest_writel(qts, common + VIRTIO_PCI_COMMON_DFSELECT, 0);
    features = qtest_readl(qts, common + VIRTIO_PCI_COMMON_DF);
    g_assert_cmphex(features, !=, 0xffffffff);
    g_assert_cmpuint(qtest_readw(qts, common + VIRTIO_PCI_COMMON_NUMQ), >=, 1);

    qtest_writeb(qts, common + VIRTIO_PCI_COMMON_STATUS,
                 VIRTIO_CONFIG_S_ACKNOWLEDGE | VIRTIO_CONFIG_S_DRIVER);
    status = qtest_readb(qts, common + VIRTIO_PCI_COMMON_STATUS);
    g_assert_cmphex(status, ==,
                    VIRTIO_CONFIG_S_ACKNOWLEDGE | VIRTIO_CONFIG_S_DRIVER);
    qtest_writeb(qts, common + VIRTIO_PCI_COMMON_STATUS, 0);
    g_assert_cmphex(qtest_readb(qts, common + VIRTIO_PCI_COMMON_STATUS), ==, 0);
}

typedef struct CangyaoVirtioCryptoPCI {
    uint64_t common;
    uint64_t notify;
    uint64_t device;
    uint64_t isr;
    uint32_t notify_multiplier;
} CangyaoVirtioCryptoPCI;

static void cangyao_virtio_crypto_map(QTestState *qts, uint64_t ecam,
                                      uint64_t bar_base,
                                      CangyaoVirtioCryptoPCI *crypto)
{
    uint8_t common_cap;
    uint8_t notify_cap;
    uint8_t isr_cap;
    uint8_t device_cap;
    uint8_t bar;

    common_cap = cangyao_virtio_pci_find_capability(
        qts, ecam, VIRTIO_PCI_CAP_COMMON_CFG);
    notify_cap = cangyao_virtio_pci_find_capability(
        qts, ecam, VIRTIO_PCI_CAP_NOTIFY_CFG);
    isr_cap = cangyao_virtio_pci_find_capability(qts, ecam,
                                                  VIRTIO_PCI_CAP_ISR_CFG);
    device_cap = cangyao_virtio_pci_find_capability(
        qts, ecam, VIRTIO_PCI_CAP_DEVICE_CFG);
    g_assert_cmpuint(common_cap, !=, 0);
    g_assert_cmpuint(notify_cap, !=, 0);
    g_assert_cmpuint(isr_cap, !=, 0);
    g_assert_cmpuint(device_cap, !=, 0);

    bar = qtest_readb(qts, ecam + common_cap + VIRTIO_PCI_CAP_BAR);
    g_assert_cmpuint(qtest_readb(qts, ecam + notify_cap +
                                 VIRTIO_PCI_CAP_BAR), ==, bar);
    g_assert_cmpuint(qtest_readb(qts, ecam + isr_cap +
                                 VIRTIO_PCI_CAP_BAR), ==, bar);
    g_assert_cmpuint(qtest_readb(qts, ecam + device_cap +
                                 VIRTIO_PCI_CAP_BAR), ==, bar);
    g_assert_cmpuint(bar, <, 5);

    qtest_writel(qts, ecam + PCI_BASE_ADDRESS_0 + 4 * (bar + 1),
                 bar_base >> 32);
    qtest_writel(qts, ecam + PCI_BASE_ADDRESS_0 + 4 * bar,
                 bar_base & 0xffffffff);
    qtest_writew(qts, ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex((uint64_t)qtest_readl(qts,
                                          ecam + PCI_BASE_ADDRESS_0 +
                                          4 * (bar + 1)) << 32 |
                    (qtest_readl(qts, ecam + PCI_BASE_ADDRESS_0 + 4 * bar) &
                     ~0xfULL), ==, bar_base);

    crypto->common = bar_base + qtest_readl(
        qts, ecam + common_cap + VIRTIO_PCI_CAP_OFFSET);
    crypto->notify = bar_base + qtest_readl(
        qts, ecam + notify_cap + VIRTIO_PCI_CAP_OFFSET);
    crypto->device = bar_base + qtest_readl(
        qts, ecam + device_cap + VIRTIO_PCI_CAP_OFFSET);
    crypto->isr = bar_base + qtest_readl(
        qts, ecam + isr_cap + VIRTIO_PCI_CAP_OFFSET);
    crypto->notify_multiplier = qtest_readl(
        qts, ecam + notify_cap + VIRTIO_PCI_NOTIFY_CAP_MULT);
}

static void cangyao_virtio_crypto_set_desc(QTestState *qts, uint64_t desc,
                                            unsigned int index,
                                            uint64_t addr, uint32_t len,
                                            uint16_t flags, uint16_t next)
{
    uint64_t entry = desc + index * sizeof(struct vring_desc);

    qtest_writeq(qts, entry, addr);
    qtest_writel(qts, entry + 8, len);
    qtest_writew(qts, entry + 12, flags);
    qtest_writew(qts, entry + 14, next);
}

static uint64_t cangyao_virtio_crypto_create_session(
    QTestState *qts, const CangyaoVirtioCryptoPCI *crypto)
{
    static const uint8_t key[16] = { 0 };
    const uint64_t desc = CANGYAO_RAM_BASE + 0x50000;
    const uint64_t avail = CANGYAO_RAM_BASE + 0x51000;
    const uint64_t used = CANGYAO_RAM_BASE + 0x52000;
    const uint64_t request = CANGYAO_RAM_BASE + 0x53000;
    const uint64_t key_addr = CANGYAO_RAM_BASE + 0x54000;
    const uint64_t response = CANGYAO_RAM_BASE + 0x55000;
    struct virtio_crypto_op_ctrl_req ctrl = { 0 };
    struct virtio_crypto_session_input input;
    uint16_t queue_size;
    uint16_t notify_off;
    uint8_t status;
    unsigned int i;

    qtest_writel(qts, crypto->common + VIRTIO_PCI_COMMON_DFSELECT, 1);
    g_assert_cmphex(qtest_readl(qts, crypto->common + VIRTIO_PCI_COMMON_DF) &
                    1, ==, 1);
    qtest_writel(qts, crypto->common + VIRTIO_PCI_COMMON_GFSELECT, 1);
    qtest_writel(qts, crypto->common + VIRTIO_PCI_COMMON_GF, 1);
    qtest_writeb(qts, crypto->common + VIRTIO_PCI_COMMON_STATUS,
                 VIRTIO_CONFIG_S_ACKNOWLEDGE | VIRTIO_CONFIG_S_DRIVER);
    qtest_writeb(qts, crypto->common + VIRTIO_PCI_COMMON_STATUS,
                 VIRTIO_CONFIG_S_ACKNOWLEDGE | VIRTIO_CONFIG_S_DRIVER |
                 VIRTIO_CONFIG_S_FEATURES_OK);
    status = qtest_readb(qts, crypto->common + VIRTIO_PCI_COMMON_STATUS);
    g_assert_cmphex(status & VIRTIO_CONFIG_S_FEATURES_OK, ==,
                    VIRTIO_CONFIG_S_FEATURES_OK);

    qtest_writew(qts, crypto->common + VIRTIO_PCI_COMMON_Q_SELECT, 1);
    queue_size = qtest_readw(qts, crypto->common + VIRTIO_PCI_COMMON_Q_SIZE);
    g_assert_cmpuint(queue_size, >=, 8);
    qtest_writew(qts, crypto->common + VIRTIO_PCI_COMMON_Q_SIZE, 8);
    qtest_writeq(qts, crypto->common + VIRTIO_PCI_COMMON_Q_DESCLO, desc);
    qtest_writeq(qts, crypto->common + VIRTIO_PCI_COMMON_Q_AVAILLO, avail);
    qtest_writeq(qts, crypto->common + VIRTIO_PCI_COMMON_Q_USEDLO, used);
    qtest_writew(qts, crypto->common + VIRTIO_PCI_COMMON_Q_ENABLE, 1);
    notify_off = qtest_readw(qts, crypto->common + VIRTIO_PCI_COMMON_Q_NOFF);

    qtest_memset(qts, desc, 0, 0x1000);
    qtest_memset(qts, avail, 0, 0x1000);
    qtest_memset(qts, used, 0, 0x1000);
    ctrl.header.opcode = cpu_to_le32(VIRTIO_CRYPTO_CIPHER_CREATE_SESSION);
    ctrl.header.queue_id = cpu_to_le32(0);
    ctrl.u.sym_create_session.u.cipher.para.algo =
        cpu_to_le32(VIRTIO_CRYPTO_CIPHER_AES_CBC);
    ctrl.u.sym_create_session.u.cipher.para.keylen = cpu_to_le32(sizeof(key));
    ctrl.u.sym_create_session.u.cipher.para.op =
        cpu_to_le32(VIRTIO_CRYPTO_OP_ENCRYPT);
    ctrl.u.sym_create_session.op_type =
        cpu_to_le32(VIRTIO_CRYPTO_SYM_OP_CIPHER);
    qtest_bufwrite(qts, request, &ctrl, sizeof(ctrl));
    qtest_bufwrite(qts, key_addr, key, sizeof(key));
    qtest_memset(qts, response, 0, sizeof(input));
    cangyao_virtio_crypto_set_desc(qts, desc, 0, request, sizeof(ctrl),
                                   VRING_DESC_F_NEXT, 1);
    cangyao_virtio_crypto_set_desc(qts, desc, 1, key_addr, sizeof(key),
                                   VRING_DESC_F_NEXT, 2);
    cangyao_virtio_crypto_set_desc(qts, desc, 2, response, sizeof(input),
                                   VRING_DESC_F_WRITE, 0);
    qtest_writew(qts, avail + 4, 0);
    qtest_writew(qts, avail + 2, 1);

    cangyao_aplic_configure_source(qts, CANGYAO_PCIE_IRQ);
    qtest_writeb(qts, crypto->common + VIRTIO_PCI_COMMON_STATUS,
                 VIRTIO_CONFIG_S_ACKNOWLEDGE | VIRTIO_CONFIG_S_DRIVER |
                 VIRTIO_CONFIG_S_FEATURES_OK | VIRTIO_CONFIG_S_DRIVER_OK);
    qtest_writew(qts, crypto->notify +
                 notify_off * crypto->notify_multiplier, 1);
    for (i = 0; i < 1000; i++) {
        if (qtest_readw(qts, used + 2) == 1) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmpuint(qtest_readl(qts, used + 8), ==, sizeof(input));
    qtest_bufread(qts, response, &input, sizeof(input));
    g_assert_cmpuint(le32_to_cpu(input.status), ==, VIRTIO_CRYPTO_OK);
    cangyao_aplic_assert_pending(qts, CANGYAO_PCIE_IRQ);
    return le64_to_cpu(input.session_id);
}

static void cangyao_virtio_crypto_encrypt(QTestState *qts,
                                        const CangyaoVirtioCryptoPCI *crypto,
                                        uint64_t session)
{
    static const uint8_t expected[16] = {
        0x66, 0xe9, 0x4b, 0xd4, 0xef, 0x8a, 0x2c, 0x3b,
        0x88, 0x4c, 0xfa, 0x59, 0xca, 0x34, 0x2b, 0x2e,
    };
    const uint64_t desc = CANGYAO_RAM_BASE + 0x60000;
    const uint64_t avail = desc + 0x1000;
    const uint64_t used = desc + 0x2000;
    const uint64_t request = desc + 0x3000;
    const uint64_t payload = desc + 0x4000;
    const uint64_t response = desc + 0x5000;
    struct virtio_crypto_op_data_req op = { 0 };
    uint8_t result[16];
    uint16_t notify_off;
    unsigned int i;

    g_assert_cmphex(qtest_readb(qts, crypto->isr) & 1, ==, 1);
    qtest_writew(qts, crypto->common + VIRTIO_PCI_COMMON_Q_SELECT, 0);
    g_assert_cmpuint(qtest_readw(qts, crypto->common +
                                VIRTIO_PCI_COMMON_Q_SIZE), >=, 8);
    qtest_memset(qts, desc, 0, 0x6000);
    qtest_writew(qts, crypto->common + VIRTIO_PCI_COMMON_Q_SIZE, 8);
    qtest_writeq(qts, crypto->common + VIRTIO_PCI_COMMON_Q_DESCLO, desc);
    qtest_writeq(qts, crypto->common + VIRTIO_PCI_COMMON_Q_AVAILLO, avail);
    qtest_writeq(qts, crypto->common + VIRTIO_PCI_COMMON_Q_USEDLO, used);
    qtest_writew(qts, crypto->common + VIRTIO_PCI_COMMON_Q_ENABLE, 1);
    notify_off = qtest_readw(qts, crypto->common + VIRTIO_PCI_COMMON_Q_NOFF);

    op.header.opcode = cpu_to_le32(VIRTIO_CRYPTO_CIPHER_ENCRYPT);
    op.header.algo = cpu_to_le32(VIRTIO_CRYPTO_CIPHER_AES_CBC);
    op.header.session_id = cpu_to_le64(session);
    op.u.sym_req.op_type = cpu_to_le32(VIRTIO_CRYPTO_SYM_OP_CIPHER);
    op.u.sym_req.u.cipher.para.iv_len = cpu_to_le32(16);
    op.u.sym_req.u.cipher.para.src_data_len = cpu_to_le32(16);
    op.u.sym_req.u.cipher.para.dst_data_len = cpu_to_le32(16);
    qtest_bufwrite(qts, request, &op, sizeof(op));
    qtest_memset(qts, response, 0xa5, sizeof(result) + 1);
    cangyao_virtio_crypto_set_desc(qts, desc, 0, request, sizeof(op),
                                  VRING_DESC_F_NEXT, 1);
    cangyao_virtio_crypto_set_desc(qts, desc, 1, payload, 32,
                                  VRING_DESC_F_NEXT, 2);
    cangyao_virtio_crypto_set_desc(qts, desc, 2, response, sizeof(result) + 1,
                                  VRING_DESC_F_WRITE, 0);
    qtest_writew(qts, avail + 4, 0);
    qtest_writew(qts, avail + 2, 1);
    qtest_qmp_assert_success(qts, "{ 'execute': 'cont' }");
    qtest_writew(qts, crypto->notify +
                 notify_off * crypto->notify_multiplier, 0);
    for (i = 0; i < 1000; i++) {
        if (qtest_readw(qts, used + 2) == 1) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmpuint(qtest_readl(qts, used + 4), ==, 0);
    g_assert_cmpuint(qtest_readl(qts, used + 8), ==, sizeof(result) + 1);
    g_assert_cmpuint(qtest_readb(qts, response + sizeof(result)), ==,
                     VIRTIO_CRYPTO_OK);
    qtest_bufread(qts, response, result, sizeof(result));
    g_assert_cmpmem(result, sizeof(result), expected, sizeof(expected));
    cangyao_aplic_assert_pending(qts, CANGYAO_PCIE_IRQ);
    g_assert_cmphex(qtest_readb(qts, crypto->isr) & 1, ==, 1);

    op.header.session_id = cpu_to_le64(UINT64_MAX);
    qtest_bufwrite(qts, request, &op, sizeof(op));
    qtest_writeb(qts, response + sizeof(result), 0xa5);
    qtest_writew(qts, avail + 6, 0);
    qtest_writew(qts, avail + 2, 2);
    qtest_writew(qts, crypto->notify +
                 notify_off * crypto->notify_multiplier, 0);
    for (i = 0; i < 1000; i++) {
        if (qtest_readw(qts, used + 2) == 2) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmpuint(qtest_readb(qts, response + sizeof(result)), ==,
                     VIRTIO_CRYPTO_INVSESS);
    g_assert_cmphex(qtest_readb(qts, crypto->isr) & 1, ==, 1);

    op.header.session_id = cpu_to_le64(session);
    qtest_bufwrite(qts, request, &op, sizeof(op));
    qtest_memset(qts, response, 0xa5, sizeof(result) + 1);
    qtest_writew(qts, avail + 8, 0);
    qtest_writew(qts, avail + 2, 3);
    qtest_writew(qts, crypto->notify +
                 notify_off * crypto->notify_multiplier, 0);
    for (i = 0; i < 1000; i++) {
        if (qtest_readw(qts, used + 2) == 3) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    g_assert_cmpuint(i, <, 1000);
    g_assert_cmpuint(qtest_readb(qts, response + sizeof(result)), ==,
                     VIRTIO_CRYPTO_OK);
    qtest_bufread(qts, response, result, sizeof(result));
    g_assert_cmpmem(result, sizeof(result), expected, sizeof(expected));
}

static void test_p2_virtio_crypto(void)
{
    QTestState *qts;
    const uint64_t crypto0_ecam = CANGYAO_PCIE_ECAM + 0x20000;
    const uint64_t crypto1_ecam = CANGYAO_PCIE_ECAM + 0x28000;
    CangyaoVirtioCryptoPCI crypto0;
    CangyaoVirtioCryptoPCI crypto1;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic");
    g_assert_cmphex(qtest_readl(qts, crypto0_ecam), ==, 0x10541af4);
    g_assert_cmphex(qtest_readl(qts, crypto1_ecam), ==, 0x10541af4);
    cangyao_virtio_crypto_map(qts, crypto0_ecam, 0x0b10000000ULL,
                              &crypto0);
    cangyao_virtio_crypto_map(qts, crypto1_ecam, 0x0b10100000ULL,
                              &crypto1);
    g_assert_cmphex(qtest_readl(qts, crypto0.device) &
                    VIRTIO_CRYPTO_S_HW_READY, ==, VIRTIO_CRYPTO_S_HW_READY);
    g_assert_cmphex(qtest_readl(qts, crypto1.device) &
                    VIRTIO_CRYPTO_S_HW_READY, ==, VIRTIO_CRYPTO_S_HW_READY);
    cangyao_virtio_crypto_encrypt(qts, &crypto0,
        cangyao_virtio_crypto_create_session(qts, &crypto0));
    qtest_quit(qts);
}

static void test_p2_pcie_topology(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic");
    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    g_assert_nonnull(strstr(topology, "Bus  0, device   0, function 0:"));
    g_assert_nonnull(strstr(topology, "Host bridge: PCI device 1b36:0008"));
    g_assert_nonnull(strstr(topology, "Bus  0, device   1, function 0:"));
    g_assert_nonnull(strstr(topology, "Bus  0, device   2, function 0:"));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "USB controller: PCI device 1b36:000d"),
                     ==, 2);
    g_assert_cmpuint(cangyao_string_count(
                         topology, "BAR0: 64 bit memory (not mapped)"),
                     ==, 4);
    g_assert_nonnull(strstr(topology, "Bus  0, device   4, function 0:"));
    g_assert_nonnull(strstr(topology, "Bus  0, device   5, function 0:"));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Class 0255: PCI device 1af4:1054"),
                     ==, 2);
    g_assert_cmpuint(cangyao_string_count(
                         topology, "BAR1: 32 bit memory (not mapped)"),
                     ==, 8);
    g_assert_cmpuint(cangyao_string_count(
                         topology,
                         "BAR4: 64 bit prefetchable memory (not mapped)"),
                     ==, 7);
    g_assert_nonnull(strstr(topology, "Bus  0, device   8, function 0:"));
    g_assert_nonnull(strstr(topology, "id \"cangyao-vrng\""));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Display controller: PCI device 1af4:1050"),
                     ==, 1);
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Audio controller: PCI device 1af4:1059"),
                     ==, 1);
    g_assert_nonnull(strstr(topology, "Bus  0, device  13, function 0:"));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Class 0264: PCI device 1b36:0010"),
                     ==, 1);
    g_assert_nonnull(strstr(topology, "Bus  0, device  14, function 0:"));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Class 1920: PCI device 1af4:1003"),
                     ==, 1);
    g_assert_nonnull(strstr(topology, "Bus  0, device  15, function 0:"));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Class 3081: PCI device 1760:ff00"),
                     ==, 1);
    g_assert_nonnull(strstr(topology, "Bus  0, device   3, function 0:"));
    g_assert_cmpuint(cangyao_string_count(
                         topology, "Class 0265: PCI device 1b36:0013"),
                     ==, 1);
    g_assert_cmpuint(cangyao_string_count(
                         topology, "PCI bridge: PCI device 1b36:000c"),
                     ==, 5);
    g_assert_nonnull(strstr(topology, "Bus  0, device  21, function 0:"));
    g_assert_nonnull(strstr(topology, "id \"cangyao-tablet\""));
    g_assert_nonnull(strstr(topology, "Bus  0, device  22, function 0:"));
    g_assert_nonnull(strstr(topology, "Class 2054: PCI device 1b36:0014"));
    g_assert_nonnull(strstr(topology, "id \"cangyao-iommu\""));
    /* The reference IOMMU is MSI-X-only and therefore adds no INTx pin. */
    g_assert_cmpuint(cangyao_string_count(topology, "IRQ 0, pin A"), ==, 17);

    qobject_unref(response);
    qtest_quit(qts);
}

static void test_p2_pcie_iommu_off(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;

    qts = qtest_init("-machine cangyao-rv64,iommu=off -S -nographic");
    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    g_assert_null(strstr(topology, "PCI device 1b36:0014"));
    g_assert_null(strstr(topology, "id \"cangyao-iommu\""));
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + (22 << 15)), ==,
                    0xffffffff);

    qobject_unref(response);
    qtest_quit(qts);
}

/* ── P3: PCIe bridge/switch verification ──────────────────────────── */

/*
 * Verify pcie-root-port attaches to GPEX root bus and enumerates in ECAM.
 * A root port creates a downstream PCIe bus and supports AER/hotplug.
 */
/*
 * Verify pcie-root-port attaches to GPEX root bus and enumerates in ECAM.
 * Machine has fixed devices at BDF 01,02,04,05 so we use addr=0x6.
 */
static void test_p3_pcie_root_port(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + 0x30000; /* BDF 06.0 */

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pcie-root-port,bus=pcie.0,chassis=100,slot=100,"
                      "id=rp0,addr=0x6");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* Verify root port appears as a PCI bridge */
    g_assert_nonnull(strstr(topology, "PCI bridge"));
    g_assert_nonnull(strstr(topology, "rp0"));

    /* Verify ECAM config space: Red Hat vendor for generic root port */
    uint16_t vendor = qtest_readw(qts, rp_ecam + PCI_VENDOR_ID);
    g_assert_cmphex(vendor, ==, PCI_VENDOR_ID_REDHAT);

    /* header type = PCI_HEADER_TYPE_BRIDGE */
    uint8_t hdr = qtest_readb(qts, rp_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    /* Verify PCIe capability exists */
    uint8_t pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                   PCI_CAP_ID_EXP);
    g_assert_cmpuint(pcie_cap, !=, 0);

    /* Verify class code: PCI bridge (0x0604xx) */
    uint16_t class_code = qtest_readw(qts, rp_ecam + PCI_CLASS_DEVICE);
    g_assert_cmphex(class_code, ==, PCI_CLASS_DEVICE_BRIDGE);

    qobject_unref(response);
    qtest_quit(qts);
}

/* The fixed root ports are part of the machine's QMP management ABI. */
static void test_p3_pcie_root_port_hotplug_bus(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic");
    qtest_qmp_device_add(qts, "virtio-rng-pci", "cangyao-hotplug-rng",
                         "{'bus': 'cangyao-rp0', 'addr': '0x0'}");

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info qtree' } }");
    topology = qdict_get_str(response, "return");
    g_assert_nonnull(strstr(topology, "cangyao-hotplug-rng"));
    qobject_unref(response);

    /* A stopped guest acknowledges native slot removal during reset. */
    qtest_qmp_device_del_send(qts, "cangyao-hotplug-rng");
    qtest_system_reset_nowait(qts);
    qtest_qmp_eventwait(qts, "DEVICE_DELETED");

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info qtree' } }");
    topology = qdict_get_str(response, "return");
    g_assert_null(strstr(topology, "cangyao-hotplug-rng"));
    qobject_unref(response);

    qtest_qmp_device_add(qts, "virtio-rng-pci", "cangyao-hotplug-rng",
                         "{'bus': 'cangyao-rp0', 'addr': '0x0'}");
    qtest_quit(qts);
}

/* The fixed root port must record and propagate a correctable AER event. */
static void test_p3_pcie_root_port_aer_injection(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    const uint32_t aer_cap = 0x100;
    QTestState *qts;
    g_autofree char *response = NULL;
    uint8_t endpoint_pcie_cap;
    uint8_t root_pcie_cap;
    uint16_t devctl;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic "
                     "-device virtio-rng-pci,aer=on,"
                     "id=cangyao-aer-endpoint,bus=cangyao-rp0,addr=0x0");
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x1af4);

    endpoint_pcie_cap = cangyao_pci_find_capability(qts, endpoint_ecam,
                                                    PCI_CAP_ID_EXP);
    g_assert_cmpuint(endpoint_pcie_cap, !=, 0);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                PCI_CAP_ID_EXP);
    g_assert_cmpuint(root_pcie_cap, !=, 0);
    g_assert_cmphex(CANGYAO_PCI_EXT_CAP_ID(qtest_readl(qts,
                                                endpoint_ecam + aer_cap)),
                    ==, CANGYAO_PCI_EXT_CAP_ID_ERR);

    devctl = qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, endpoint_ecam + endpoint_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_CERE);
    devctl = qtest_readw(qts, rp_ecam + root_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_CERE);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                               CANGYAO_PCI_EXP_DEVCTL) &
                    CANGYAO_PCI_EXP_DEVCTL_CERE,
                    ==, CANGYAO_PCI_EXP_DEVCTL_CERE);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_DEVCTL) &
                    CANGYAO_PCI_EXP_DEVCTL_CERE,
                    ==, CANGYAO_PCI_EXP_DEVCTL_CERE);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL) &
                    CANGYAO_PCI_BRIDGE_CTL_SERR,
                    ==, CANGYAO_PCI_BRIDGE_CTL_SERR);
    qtest_writel(qts, rp_ecam + aer_cap + CANGYAO_PCI_ERR_ROOT_COMMAND,
                 CANGYAO_PCI_ERR_ROOT_CMD_COR_EN);

    response = qtest_hmp(qts,
                         "pcie_aer_inject_error cangyao-aer-endpoint BAD_TLP");
    g_assert_nonnull(strstr(response, "OK id: cangyao-aer-endpoint"));
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + aer_cap +
                               CANGYAO_PCI_ERR_COR_STATUS) &
                    CANGYAO_PCI_ERR_COR_BAD_TLP,
                    ==, CANGYAO_PCI_ERR_COR_BAD_TLP);
    g_assert_cmphex(qtest_readl(qts, rp_ecam + aer_cap +
                               CANGYAO_PCI_ERR_ROOT_STATUS) &
                    CANGYAO_PCI_ERR_ROOT_COR_RCV,
                    ==, CANGYAO_PCI_ERR_ROOT_COR_RCV);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + aer_cap +
                               CANGYAO_PCI_ERR_ROOT_ERR_SRC),
                    ==, 1 << 8);

    qtest_quit(qts);
}

/* e1000e must expose a usable AER reporting path, not only an AER header. */
static void test_p3_pcie_e1000e_nonfatal_aer_injection(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    const uint32_t aer_cap = 0x100;
    QTestState *qts;
    g_autofree char *response = NULL;
    uint8_t endpoint_pcie_cap;
    uint8_t root_pcie_cap;
    uint16_t devctl;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic "
                     "-device e1000e,id=cangyao-aer-e1000e,bus=cangyao-rp0,"
                     "addr=0x0");
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);

    endpoint_pcie_cap = cangyao_pci_find_capability(qts, endpoint_ecam,
                                                    PCI_CAP_ID_EXP);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                PCI_CAP_ID_EXP);
    g_assert_cmpuint(endpoint_pcie_cap, !=, 0);
    g_assert_cmpuint(root_pcie_cap, !=, 0);
    g_assert_cmphex(CANGYAO_PCI_EXT_CAP_ID(qtest_readl(qts,
                                                endpoint_ecam + aer_cap)),
                    ==, CANGYAO_PCI_EXT_CAP_ID_ERR);

    devctl = qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, endpoint_ecam + endpoint_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_NFERE |
                 CANGYAO_PCI_EXP_DEVCTL_URRE);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                               CANGYAO_PCI_EXP_DEVCTL) &
                    (CANGYAO_PCI_EXP_DEVCTL_NFERE |
                     CANGYAO_PCI_EXP_DEVCTL_URRE),
                    ==, CANGYAO_PCI_EXP_DEVCTL_NFERE |
                        CANGYAO_PCI_EXP_DEVCTL_URRE);

    devctl = qtest_readw(qts, rp_ecam + root_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_NFERE);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_DEVCTL) &
                    CANGYAO_PCI_EXP_DEVCTL_NFERE,
                    ==, CANGYAO_PCI_EXP_DEVCTL_NFERE);
    qtest_writel(qts, rp_ecam + aer_cap + CANGYAO_PCI_ERR_ROOT_COMMAND,
                 CANGYAO_PCI_ERR_ROOT_CMD_NONFATAL_EN);

    response = qtest_hmp(qts,
                         "pcie_aer_inject_error cangyao-aer-e1000e UNSUP");
    g_assert_nonnull(strstr(response, "OK id: cangyao-aer-e1000e"));
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + aer_cap +
                               CANGYAO_PCI_ERR_UNCOR_STATUS) &
                    CANGYAO_PCI_ERR_UNCOR_UNSUP,
                    ==, CANGYAO_PCI_ERR_UNCOR_UNSUP);
    g_assert_cmphex(qtest_readl(qts, rp_ecam + aer_cap +
                               CANGYAO_PCI_ERR_ROOT_STATUS) &
                    (CANGYAO_PCI_ERR_ROOT_UNCOR_RCV |
                     CANGYAO_PCI_ERR_ROOT_NONFATAL_RCV),
                    ==, CANGYAO_PCI_ERR_ROOT_UNCOR_RCV |
                        CANGYAO_PCI_ERR_ROOT_NONFATAL_RCV);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + aer_cap +
                               CANGYAO_PCI_ERR_ROOT_ERR_SRC + 2),
                    ==, 1 << 8);

    qtest_system_reset(qts);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                               CANGYAO_PCI_EXP_DEVCTL) &
                    (CANGYAO_PCI_EXP_DEVCTL_NFERE |
                     CANGYAO_PCI_EXP_DEVCTL_URRE),
                    ==, 0);

    qtest_quit(qts);
}

/* A fatal endpoint error must retain fatal severity through the root port. */
static void test_p3_pcie_e1000e_fatal_aer_injection(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    const uint32_t aer_cap = 0x100;
    QTestState *qts;
    g_autofree char *response = NULL;
    uint8_t endpoint_pcie_cap;
    uint8_t root_pcie_cap;
    uint16_t devctl;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic "
                     "-device e1000e,id=cangyao-aer-e1000e-fatal,"
                     "bus=cangyao-rp0,addr=0x0");
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);

    endpoint_pcie_cap = cangyao_pci_find_capability(qts, endpoint_ecam,
                                                    PCI_CAP_ID_EXP);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                PCI_CAP_ID_EXP);
    g_assert_cmpuint(endpoint_pcie_cap, !=, 0);
    g_assert_cmpuint(root_pcie_cap, !=, 0);
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + aer_cap +
                               CANGYAO_PCI_ERR_UNCOR_SEVER) &
                    CANGYAO_PCI_ERR_UNCOR_DLP,
                    ==, CANGYAO_PCI_ERR_UNCOR_DLP);

    devctl = qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, endpoint_ecam + endpoint_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    devctl = qtest_readw(qts, rp_ecam + root_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writel(qts, rp_ecam + aer_cap + CANGYAO_PCI_ERR_ROOT_COMMAND,
                 CANGYAO_PCI_ERR_ROOT_CMD_FATAL_EN);

    response = qtest_hmp(qts,
                         "pcie_aer_inject_error "
                         "cangyao-aer-e1000e-fatal DLP");
    g_assert_nonnull(strstr(response,
                           "OK id: cangyao-aer-e1000e-fatal"));
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + aer_cap +
                               CANGYAO_PCI_ERR_UNCOR_STATUS) &
                    CANGYAO_PCI_ERR_UNCOR_DLP,
                    ==, CANGYAO_PCI_ERR_UNCOR_DLP);
    g_assert_cmphex(qtest_readl(qts, rp_ecam + aer_cap +
                               CANGYAO_PCI_ERR_ROOT_STATUS) &
                    (CANGYAO_PCI_ERR_ROOT_UNCOR_RCV |
                     CANGYAO_PCI_ERR_ROOT_FIRST_FATAL |
                     CANGYAO_PCI_ERR_ROOT_FATAL_RCV),
                    ==, CANGYAO_PCI_ERR_ROOT_UNCOR_RCV |
                        CANGYAO_PCI_ERR_ROOT_FIRST_FATAL |
                        CANGYAO_PCI_ERR_ROOT_FATAL_RCV);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + aer_cap +
                               CANGYAO_PCI_ERR_ROOT_ERR_SRC + 2),
                    ==, 1 << 8);

    qtest_quit(qts);
}

/* DPC must contain a fatal downstream error until software clears Trigger. */
static void test_p3_pcie_root_port_dpc_fatal_containment(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    const uint64_t endpoint_bar = CANGYAO_PCIE_MMIO32;
    const uint32_t aer_cap = 0x100;
    QTestState *qts;
    g_autofree char *response = NULL;
    uint16_t dpc_cap;
    uint8_t endpoint_pcie_cap;
    uint8_t root_pcie_cap;
    uint16_t devctl;
    uint16_t dpc_status;
    uint32_t pending_offset = APLIC_SETIP_BASE +
                              (CANGYAO_PCIE_IRQ / 32) * sizeof(uint32_t);
    uint32_t pending_mask = 1u << (CANGYAO_PCIE_IRQ % 32);

    qts = qtest_init("-machine cangyao-rv64 -S -nographic "
                     "-device e1000e,id=cangyao-dpc-endpoint,"
                     "bus=cangyao-rp0,addr=0x0");
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(qts, rp_ecam + PCI_MEMORY_BASE,
                 endpoint_bar >> 16);
    qtest_writew(qts, rp_ecam + PCI_MEMORY_LIMIT,
                 endpoint_bar >> 16);
    qtest_writew(qts, rp_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    qtest_writel(qts, endpoint_ecam + PCI_BASE_ADDRESS_0, endpoint_bar);
    qtest_writew(qts, endpoint_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);

    dpc_cap = cangyao_pci_find_ext_capability(qts, rp_ecam,
                                               CANGYAO_PCI_EXT_CAP_ID_DPC);
    g_assert_cmpuint(dpc_cap, !=, 0);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_CAP) &
                    (CANGYAO_PCI_EXP_DPC_CAP_RP_EXT |
                     CANGYAO_PCI_EXP_DPC_CAP_PIO_LOG_SIZE),
                    ==, 0);

    endpoint_pcie_cap = cangyao_pci_find_capability(qts, endpoint_ecam,
                                                    PCI_CAP_ID_EXP);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                PCI_CAP_ID_EXP);
    g_assert_cmpuint(endpoint_pcie_cap, !=, 0);
    g_assert_cmpuint(root_pcie_cap, !=, 0);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_LNKSTA) &
                    CANGYAO_PCI_EXP_LNKSTA_DLLLA,
                    ==, CANGYAO_PCI_EXP_LNKSTA_DLLLA);
    g_assert_cmphex(qtest_readl(qts, endpoint_bar + 0x8), !=, 0xffffffff);

    devctl = qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, endpoint_ecam + endpoint_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    devctl = qtest_readw(qts, rp_ecam + root_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writel(qts, rp_ecam + aer_cap + CANGYAO_PCI_ERR_ROOT_COMMAND,
                 CANGYAO_PCI_ERR_ROOT_CMD_FATAL_EN);
    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL |
                 CANGYAO_PCI_EXP_DPC_CTL_INT_EN);
    cangyao_aplic_configure_source(qts, CANGYAO_PCIE_IRQ);

    response = qtest_hmp(qts,
                         "pcie_aer_inject_error cangyao-dpc-endpoint DLP");
    g_assert_nonnull(strstr(response, "OK id: cangyao-dpc-endpoint"));
    dpc_status = qtest_readw(qts, rp_ecam + dpc_cap +
                             CANGYAO_PCI_EXP_DPC_STATUS);
    g_assert_cmphex(dpc_status &
                    (CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                     CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER_RSN_FE |
                     CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT),
                    ==, CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                        CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER_RSN_FE |
                        CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_SOURCE_ID),
                    ==, 1 << 8);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_LNKSTA) &
                    CANGYAO_PCI_EXP_LNKSTA_DLLLA,
                    ==, 0);
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0xffffffff);
    g_assert_cmphex(qtest_readl(qts, endpoint_bar + 0x8), ==, 0xffffffff);
    cangyao_aplic_assert_pending(qts, CANGYAO_PCIE_IRQ);

    /*
     * Given a pending DPC service interrupt, when software writes an
     * unrelated Root Port register, then the shared INTx line must remain
     * asserted until DPC Interrupt Status is cleared.
     */
    qtest_writew(qts, rp_ecam + PCI_MEMORY_LIMIT, endpoint_bar >> 16);
    g_assert_cmphex(qtest_readl(qts, endpoint_bar + 0x8), ==, 0xffffffff);
    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_PCIE_IRQ);
    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL |
                 CANGYAO_PCI_EXP_DPC_CTL_INT_EN);
    cangyao_aplic_assert_pending(qts, CANGYAO_PCIE_IRQ);

    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_STATUS,
                 CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                 CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS) &
                    (CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                     CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT),
                    ==, 0);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM,
                 CANGYAO_PCIE_IRQ);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + pending_offset) &
                    pending_mask, ==, 0);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_LNKSTA) &
                    CANGYAO_PCI_EXP_LNKSTA_DLLLA,
                    ==, CANGYAO_PCI_EXP_LNKSTA_DLLLA);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);
    g_assert_cmphex(qtest_readl(qts, endpoint_bar + 0x8), !=, 0xffffffff);

    /* Given active containment, when reset occurs, then access must recover. */
    g_clear_pointer(&response, g_free);
    response = qtest_hmp(qts,
                         "pcie_aer_inject_error cangyao-dpc-endpoint DLP");
    g_assert_nonnull(strstr(response, "OK id: cangyao-dpc-endpoint"));
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS) &
                    CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER,
                    ==, CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER);
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0xffffffff);

    qtest_system_reset(qts);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_CTL), ==, 0);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS), ==, 0);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_SOURCE_ID), ==, 0);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_LNKSTA) &
                    CANGYAO_PCI_EXP_LNKSTA_DLLLA,
                    ==, CANGYAO_PCI_EXP_LNKSTA_DLLLA);

    qtest_quit(qts);
}

static void test_p3_pcie_root_port_dpc_dma_irq_containment(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t error_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    const uint64_t edu_ecam = error_ecam + (1ULL << 15);
    const uint64_t error_bar = CANGYAO_PCIE_MMIO32;
    const uint64_t edu_bar = CANGYAO_PCIE_MMIO32 + 0x200000;
    const uint64_t dma_source = CANGYAO_RAM_BASE + 0x10000;
    const uint64_t dma_destination = CANGYAO_RAM_BASE + 0x11000;
    const uint32_t edu_irq = CANGYAO_PCIE_IRQ + 1;
    const uint32_t pending_offset = APLIC_SETIP_BASE +
                                    (edu_irq / 32) * sizeof(uint32_t);
    const uint32_t pending_mask = 1u << (edu_irq % 32);
    const uint8_t payload[] = { 0x43, 0x41, 0x4e, 0x47,
                                0x59, 0x41, 0x4f, 0x21 };
    const uint8_t sentinel[] = { 0xa5, 0xa5, 0xa5, 0xa5,
                                 0xa5, 0xa5, 0xa5, 0xa5 };
    uint8_t observed[sizeof(payload)];
    QTestState *qts;
    g_autofree char *response = NULL;
    uint16_t dpc_cap;
    uint8_t error_pcie_cap;
    uint8_t root_pcie_cap;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic "
                     "-device e1000e,id=cangyao-dpc-dma-trigger,"
                     "bus=cangyao-rp0,addr=0x0 "
                     "-device edu,id=cangyao-dpc-dma-endpoint,"
                     "bus=cangyao-rp0,addr=0x1,dma_mask=0xffffffff");
    qtest_qmp_assert_success(qts, "{ 'execute': 'cont' }");
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(qts, rp_ecam + PCI_MEMORY_BASE, error_bar >> 16);
    qtest_writew(qts, rp_ecam + PCI_MEMORY_LIMIT,
                 (edu_bar + 0xfffff) >> 16);
    qtest_writew(qts, rp_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    qtest_writel(qts, error_ecam + PCI_BASE_ADDRESS_0, error_bar);
    qtest_writew(qts, error_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    qtest_writel(qts, edu_ecam + PCI_BASE_ADDRESS_0, edu_bar);
    qtest_writew(qts, edu_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readl(qts, edu_bar), ==, 0x010000ed);

    dpc_cap = cangyao_pci_find_ext_capability(qts, rp_ecam,
                                               CANGYAO_PCI_EXT_CAP_ID_DPC);
    error_pcie_cap = cangyao_pci_find_capability(qts, error_ecam,
                                                  PCI_CAP_ID_EXP);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                 PCI_CAP_ID_EXP);
    g_assert_cmpuint(dpc_cap, !=, 0);
    g_assert_cmpuint(error_pcie_cap, !=, 0);
    g_assert_cmpuint(root_pcie_cap, !=, 0);
    qtest_writew(qts, error_ecam + error_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL, CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL);
    cangyao_aplic_configure_source(qts, edu_irq);

    qtest_memwrite(qts, dma_source, payload, sizeof(payload));
    qtest_memwrite(qts, dma_destination, sentinel, sizeof(sentinel));
    qtest_writeq(qts, edu_bar + EDU_DMA_SRC, dma_source);
    qtest_writeq(qts, edu_bar + EDU_DMA_DST, EDU_DMA_START);
    qtest_writeq(qts, edu_bar + EDU_DMA_COUNT, sizeof(payload));
    qtest_writel(qts, edu_bar + EDU_DMA_CMD, EDU_DMA_RUN);
    qtest_clock_step(qts, 101 * 1000 * 1000);
    g_assert_cmphex(qtest_readl(qts, edu_bar + EDU_DMA_CMD) & EDU_DMA_RUN,
                    ==, 0);

    qtest_writeq(qts, edu_bar + EDU_DMA_SRC, EDU_DMA_START);
    qtest_writeq(qts, edu_bar + EDU_DMA_DST, dma_destination);
    qtest_writeq(qts, edu_bar + EDU_DMA_COUNT, sizeof(payload));
    qtest_writel(qts, edu_bar + EDU_DMA_CMD,
                 EDU_DMA_RUN | EDU_DMA_TO_PCI | EDU_DMA_IRQ);
    response = qtest_hmp(qts,
                         "pcie_aer_inject_error cangyao-dpc-dma-trigger DLP");
    g_assert_nonnull(strstr(response, "OK id: cangyao-dpc-dma-trigger"));
    qtest_clock_step(qts, 101 * 1000 * 1000);
    qtest_memread(qts, dma_destination, observed, sizeof(observed));
    g_assert_cmpmem(observed, sizeof(observed), sentinel, sizeof(sentinel));
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + pending_offset) &
                    pending_mask, ==, 0);

    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_STATUS,
                 CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER);
    cangyao_aplic_assert_pending(qts, edu_irq);
    qtest_writel(qts, edu_bar + EDU_IRQ_LOWER, 0x100);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, edu_irq);
    qtest_writeq(qts, edu_bar + EDU_DMA_SRC, EDU_DMA_START);
    qtest_writeq(qts, edu_bar + EDU_DMA_DST, dma_destination);
    qtest_writeq(qts, edu_bar + EDU_DMA_COUNT, sizeof(payload));
    qtest_writel(qts, edu_bar + EDU_DMA_CMD,
                 EDU_DMA_RUN | EDU_DMA_TO_PCI);
    qtest_clock_step(qts, 101 * 1000 * 1000);
    qtest_memread(qts, dma_destination, observed, sizeof(observed));
    g_assert_cmpmem(observed, sizeof(observed), payload, sizeof(payload));

    qtest_quit(qts);
}

/* Surprise Down must be logged and contained without impersonating unplug. */
static void test_p3_pcie_root_port_surprise_down(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    QTestState *qts;
    g_autofree char *response = NULL;
    uint16_t dpc_cap;
    uint8_t endpoint_pcie_cap;
    uint8_t root_pcie_cap;

    qts = qtest_init("-machine cangyao-rv64 -S -nographic "
                     "-device e1000e,id=cangyao-dpc-link-endpoint,"
                     "bus=cangyao-rp0,addr=0x0");
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);

    dpc_cap = cangyao_pci_find_ext_capability(qts, rp_ecam,
                                               CANGYAO_PCI_EXT_CAP_ID_DPC);
    endpoint_pcie_cap = cangyao_pci_find_capability(qts, endpoint_ecam,
                                                    PCI_CAP_ID_EXP);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                PCI_CAP_ID_EXP);
    g_assert_cmpuint(dpc_cap, !=, 0);
    g_assert_cmpuint(endpoint_pcie_cap, !=, 0);
    g_assert_cmpuint(root_pcie_cap, !=, 0);

    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writew(qts, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL);

    response = qtest_hmp(qts,
                         "pcie_aer_inject_error cangyao-rp0 SDN");
    g_assert_nonnull(strstr(response, "OK id: cangyao-rp0"));
    g_assert_cmphex(qtest_readl(qts, rp_ecam + 0x100 +
                               CANGYAO_PCI_ERR_UNCOR_STATUS) &
                    CANGYAO_PCI_ERR_UNCOR_SDN,
                    ==, CANGYAO_PCI_ERR_UNCOR_SDN);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS) &
                    CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER,
                    ==, CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_SLTSTA) &
                    CANGYAO_PCI_EXP_SLTSTA_DLLSC,
                    ==, 0);
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0xffffffff);

    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_STATUS,
                 CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_SLTSTA) &
                    CANGYAO_PCI_EXP_SLTSTA_DLLSC,
                    ==, 0);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);

    qtest_quit(qts);
}

static void cangyao_wait_incoming_migration(QTestState *qts)
{
    int attempt;

    for (attempt = 0; attempt < 10000; attempt++) {
        QDict *rsp = qtest_qmp(qts, "{ 'execute': 'query-migrate' }");
        const QDict *result = qdict_get_qdict(rsp, "return");
        const char *status = result ? qdict_get_try_str(result, "status") :
                                     NULL;

        if (g_strcmp0(status, "completed") == 0) {
            qobject_unref(rsp);
            return;
        }
        g_assert_false(g_strcmp0(status, "failed") == 0);
        qobject_unref(rsp);
        g_usleep(1000);
    }
    g_error("incoming migration did not complete");
}

static void test_aia_imsic_pending_migration(void)
{
    const uint64_t handshake = 0x90100000;
    const char *firmware = g_getenv("CANGYAO_AIA_FIRMWARE");
    g_autofree char *quoted_firmware = NULL;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src, *dst;

    if (!firmware) {
        g_test_skip("Run check-cangyao-aia.sh to build migration firmware");
        return;
    }
    quoted_firmware = g_shell_quote(firmware);
    tmpdir = g_dir_make_tmp("cangyao-imsic-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_initf("-machine cangyao-rv64,migration-safe=on "
                      "-accel tcg -m 1G -S -bios %s -nographic",
                      quoted_firmware);
    dst = qtest_initf("-machine cangyao-rv64-1.3,migration-safe=on "
                      "-accel tcg -m 1G -S -bios %s -nographic -incoming %s",
                      quoted_firmware, uri);
    qtest_qmp_assert_success(src, "{ 'execute': 'cont' }");
    cangyao_mgmt_wait_for(src, handshake + 16, UINT32_MAX, 1);
    qtest_qmp_assert_success(src, "{ 'execute': 'stop' }");
    g_assert_cmphex(qtest_readl(src, handshake + 12), ==, 0);
    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    g_assert_cmphex(qtest_readl(dst, handshake + 16), ==, 1);
    g_assert_cmphex(qtest_readl(dst, handshake + 12), ==, 0);
    g_assert_cmphex(qtest_readl(dst, handshake + 20), ==, 0);
    qtest_writel(dst, handshake + 24, 1);
    qtest_qmp_assert_success(dst, "{ 'execute': 'cont' }");
    cangyao_mgmt_wait_for(dst, handshake + 20, UINT32_MAX, 1);
    g_assert_cmphex(qtest_readl(dst, handshake + 12), ==, 1);
    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

static void test_p1_aplic_pending_migration(void)
{
    const uint32_t source = CANGYAO_UART0_IRQ;
    const uint32_t cfg = APLIC_SOURCECFG_BASE + (source - 1) * 4;
    const uint32_t word = (source / 32) * 4;
    const uint32_t mask = 1u << (source % 32);
    const uint32_t target = 0x3004 + (source - 1) * 4;
    const uint32_t route = (1u << 18) | 7;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src, *dst;

    tmpdir = g_dir_make_tmp("cangyao-aplic-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_init("-machine cangyao-rv64,migration-safe=on "
                     "-accel tcg -S -bios none -nographic");
    dst = qtest_initf("-machine cangyao-rv64-1.3,migration-safe=on "
                      "-accel tcg -S -bios none -nographic -incoming %s", uri);
    cangyao_aplic_configure_source(src, source);
    qtest_writel(src, CANGYAO_APLIC_S_BASE + target, route);
    qtest_writeb(src, CANGYAO_UART0_BASE + UART_IER, 2);
    cangyao_aplic_assert_pending(src, source);
    qtest_qmp_assert_success(src, "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);

    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_M_BASE + cfg), ==,
                    APLIC_SOURCECFG_DELEGATE_CHILD0);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE + cfg), ==,
                    APLIC_SOURCECFG_SM_LEVEL_HIGH);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE + target), ==, route);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIE_BASE + word) & mask, ==, mask);
    cangyao_aplic_assert_pending(dst, source);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_M_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);
    qtest_writel(dst, CANGYAO_APLIC_S_BASE + APLIC_CLRIENUM, source);
    cangyao_aplic_assert_pending(dst, source);
    qtest_writeb(dst, CANGYAO_UART0_BASE + UART_IER, 0);
    qtest_writel(dst, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, source);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_APLIC_S_BASE +
                                APLIC_SETIP_BASE + word) & mask, ==, 0);
    qtest_writel(dst, CANGYAO_APLIC_S_BASE + APLIC_SETIENUM, source);
    qtest_writeb(dst, CANGYAO_UART0_BASE + UART_IER, 2);
    cangyao_aplic_assert_pending(dst, source);
    qtest_writeb(dst, CANGYAO_UART0_BASE + UART_IER, 0);
    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

static void test_p5_management_migration_recovery(void)
{
    const uint32_t firmware[] = { RV_JAL_ZERO };
    const uint32_t fault_status = CANGYAO_MGMT_STATUS_RESET_HELD |
                                  CANGYAO_MGMT_STATUS_FW_LOADED |
                                  CANGYAO_MGMT_STATUS_FAULT;
    g_autofree char *firmware_path = cangyao_mgmt_create_firmware(
        firmware, ARRAY_SIZE(firmware));
    g_autofree char *quoted_firmware = g_shell_quote(firmware_path);
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    GError *error = NULL;
    QTestState *src;
    QTestState *dst;

    tmpdir = g_dir_make_tmp("cangyao-mgmt-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);
    src = qtest_initf("-machine cangyao-rv64,migration-safe=on,"
                      "pmu-firmware=%s -accel tcg -S -bios none -nographic",
                      quoted_firmware);
    dst = qtest_initf("-machine cangyao-rv64-1.3,migration-safe=on,"
                      "pmu-firmware=%s -accel tcg -S -bios none -nographic "
                      "-incoming %s", quoted_firmware, uri);

    qtest_writel(src, CANGYAO_MGMT_PMU_CTRL_BASE +
                 CANGYAO_MGMT_REG_FAULT, 0x55);
    g_assert_cmphex(qtest_readl(src, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==, fault_status);
    qtest_qmp_assert_success(src,
                            "{ 'execute': 'migrate', "
                            "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);

    g_assert_cmphex(qtest_readl(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_STATUS), ==, fault_status);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_FAULT), ==, 0x55);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_FAULT);
    qtest_writel(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                 CANGYAO_MGMT_REG_CONTROL, CANGYAO_MGMT_CONTROL_RECOVER);
    cangyao_mgmt_wait_for(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                          CANGYAO_MGMT_REG_STATUS, UINT32_MAX,
                          CANGYAO_MGMT_STATUS_RUNNING |
                          CANGYAO_MGMT_STATUS_FW_LOADED);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RECOVERY_COUNT), ==, 1);
    g_assert_cmphex(qtest_readl(dst, CANGYAO_MGMT_PMU_CTRL_BASE +
                                CANGYAO_MGMT_REG_RESET_CAUSE), ==,
                    CANGYAO_MGMT_RESET_RECOVERY);

    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
    unlink(firmware_path);
}

/* Live migration must preserve an active DPC containment episode. */
static void test_p3_pcie_root_port_dpc_migration(void)
{
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + (16ULL << 15);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    QTestState *src;
    QTestState *dst;
    QTestState *qts;
    g_autofree char *tmpdir = NULL;
    g_autofree char *socket_path = NULL;
    g_autofree char *uri = NULL;
    g_autofree char *response = NULL;
    uint16_t dpc_cap;
    uint8_t endpoint_pcie_cap;
    uint8_t root_pcie_cap;
    uint16_t devctl;
    GError *error = NULL;

    tmpdir = g_dir_make_tmp("cangyao-dpc-migration-XXXXXX", &error);
    g_assert_no_error(error);
    socket_path = g_build_filename(tmpdir, "migration.sock", NULL);
    uri = g_strdup_printf("unix:%s", socket_path);

    src = qtest_init("-machine cangyao-rv64,migration-safe=on "
                     "-S -nographic "
                     "-device e1000e,id=cangyao-dpc-migrate-endpoint,"
                     "bus=cangyao-rp0,addr=0x0");
    dst = qtest_initf("-machine cangyao-rv64-1.3,migration-safe=on "
                      "-S -nographic "
                      "-device e1000e,id=cangyao-dpc-migrate-endpoint,"
                      "bus=cangyao-rp0,addr=0x0 -incoming %s", uri);
    qtest_writeb(src, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(src, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writeb(dst, rp_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(dst, rp_ecam + PCI_SECONDARY_BUS + 1, 1);
    qtest_writew(src, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    qtest_writew(dst, rp_ecam + CANGYAO_PCI_BRIDGE_CONTROL,
                 CANGYAO_PCI_BRIDGE_CTL_SERR);
    qts = src;
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);
    dpc_cap = cangyao_pci_find_ext_capability(qts, rp_ecam,
                                               CANGYAO_PCI_EXT_CAP_ID_DPC);
    endpoint_pcie_cap = cangyao_pci_find_capability(qts, endpoint_ecam,
                                                    PCI_CAP_ID_EXP);
    root_pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                PCI_CAP_ID_EXP);
    g_assert_cmpuint(dpc_cap, !=, 0);
    g_assert_cmpuint(endpoint_pcie_cap, !=, 0);
    g_assert_cmpuint(root_pcie_cap, !=, 0);

    devctl = qtest_readw(qts, endpoint_ecam + endpoint_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, endpoint_ecam + endpoint_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    devctl = qtest_readw(qts, rp_ecam + root_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(qts, rp_ecam + root_pcie_cap + CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL |
                 CANGYAO_PCI_EXP_DPC_CTL_INT_EN);
    devctl = qtest_readw(dst, endpoint_ecam + endpoint_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(dst, endpoint_ecam + endpoint_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    devctl = qtest_readw(dst, rp_ecam + root_pcie_cap +
                         CANGYAO_PCI_EXP_DEVCTL);
    qtest_writew(dst, rp_ecam + root_pcie_cap +
                 CANGYAO_PCI_EXP_DEVCTL,
                 devctl | CANGYAO_PCI_EXP_DEVCTL_FERE);
    qtest_writew(dst, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_CTL,
                 CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL);
    g_clear_pointer(&response, g_free);
    response = qtest_hmp(dst,
                         "pcie_aer_inject_error "
                         "cangyao-dpc-migrate-endpoint DLP");
    g_assert_nonnull(strstr(response,
                            "OK id: cangyao-dpc-migrate-endpoint"));
    g_assert_cmphex(qtest_readw(dst, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS) &
                    CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT, ==, 0);
    g_clear_pointer(&response, g_free);
    response = qtest_hmp(qts,
                         "pcie_aer_inject_error "
                         "cangyao-dpc-migrate-endpoint DLP");
    g_assert_nonnull(strstr(response,
                            "OK id: cangyao-dpc-migrate-endpoint"));
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS) &
                    CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER, ==,
                    CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER);

    qtest_qmp_assert_success(src,
                             "{ 'execute': 'migrate', "
                             "'arguments': { 'uri': %s } }", uri);
    cangyao_wait_incoming_migration(src);
    cangyao_wait_incoming_migration(dst);
    qts = dst;
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_CTL), ==,
                    CANGYAO_PCI_EXP_DPC_CTL_EN_FATAL |
                    CANGYAO_PCI_EXP_DPC_CTL_INT_EN);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_STATUS) &
                    (CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                     CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER_RSN_FE |
                     CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT), ==,
                    CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                    CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER_RSN_FE |
                    CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + dpc_cap +
                               CANGYAO_PCI_EXP_DPC_SOURCE_ID), ==, 1 << 8);
    g_assert_cmphex(qtest_readw(qts, rp_ecam + root_pcie_cap +
                               CANGYAO_PCI_EXP_LNKSTA) &
                    CANGYAO_PCI_EXP_LNKSTA_DLLLA, ==, 0);
    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0xffffffff);

    qtest_writew(qts, rp_ecam + dpc_cap + CANGYAO_PCI_EXP_DPC_STATUS,
                 CANGYAO_PCI_EXP_DPC_STATUS_TRIGGER |
                 CANGYAO_PCI_EXP_DPC_STATUS_INTERRUPT);
    g_assert_cmphex(qtest_readw(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x8086);

    qtest_quit(src);
    qtest_quit(dst);
    if (g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_cmpint(g_unlink(socket_path), ==, 0);
    }
    g_assert_cmpint(g_rmdir(tmpdir), ==, 0);
}

/*
 * Verify ioh3420 (Intel IOH PCIe root port) attaches and enumerates.
 */
/*
 * Verify ioh3420 (Intel IOH PCIe root port) attaches and enumerates.
 * Uses addr=0x6 to avoid conflict with machine's fixed BDFs 01-05.
 */
static void test_p3_ioh3420(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ioh_ecam = CANGYAO_PCIE_ECAM + 0x30000; /* BDF 06.0 */

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device ioh3420,bus=pcie.0,chassis=100,slot=100,"
                      "id=ioh0,addr=0x6");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* ioh3420 has Intel vendor ID 0x8086, device 0x3420 */
    uint16_t vendor = qtest_readw(qts, ioh_ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ioh_ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x8086);
    g_assert_cmphex(device, ==, 0x3420);

    /* Verify bridge header type */
    uint8_t hdr = qtest_readb(qts, ioh_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    /* Verify PCIe capability */
    uint8_t pcie_cap = cangyao_pci_find_capability(qts, ioh_ecam,
                                                   PCI_CAP_ID_EXP);
    g_assert_cmpuint(pcie_cap, !=, 0);

    /*
     * Verify AER extended capability at offset 0x100.
     * AER is a PCIe extended capability (not in standard cap list).
     * Extended cap ID at 0x100: AER = 0x0001.
     */
    uint16_t ext_cap_id = qtest_readw(qts, ioh_ecam + 0x100);
    g_assert_cmphex(ext_cap_id, ==, 0x0001);

    /* Verify MSI capability (2 vectors) */
    uint8_t msi_cap = cangyao_pci_find_capability(qts, ioh_ecam,
                                                  PCI_CAP_ID_MSI);
    g_assert_cmpuint(msi_cap, !=, 0);

    /* Verify class code: PCI bridge */
    uint16_t class_code = qtest_readw(qts, ioh_ecam + PCI_CLASS_DEVICE);
    g_assert_cmphex(class_code, ==, PCI_CLASS_DEVICE_BRIDGE);

    g_assert_nonnull(strstr(topology, "ioh0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/*
 * Verify pci-bridge (conventional PCI-to-PCI bridge) attaches and enumerates.
 */
/*
 * Verify pci-bridge (conventional PCI-to-PCI bridge) attaches to GPEX.
 * Uses addr=0x6 to avoid conflict with machine's fixed BDFs.
 */
static void test_p3_pci_bridge(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t br_ecam = CANGYAO_PCIE_ECAM + 0x30000; /* BDF 06.0 */

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pci-bridge,bus=pcie.0,chassis_nr=1,"
                      "id=br0,addr=0x6");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* Verify bridge header type */
    uint8_t hdr = qtest_readb(qts, br_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    /* Verify class code: PCI bridge */
    uint16_t class_code = qtest_readw(qts, br_ecam + PCI_CLASS_DEVICE);
    g_assert_cmphex(class_code, ==, PCI_CLASS_DEVICE_BRIDGE);

    /* Verify it appears in topology */
    g_assert_nonnull(strstr(topology, "br0"));

    qobject_unref(response);
    qtest_quit(qts);
}

/* Verify pcie-pci-bridge attaches to GPEX and exposes PCI bridge configuration. */
static void test_p3_pcie_pci_bridge(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t br_ecam = CANGYAO_PCIE_ECAM + 0x30000; /* BDF 06.0 */

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pcie-pci-bridge,bus=pcie.0,addr=0x6,"
                      "id=p2p0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* Verify bridge header type */
    uint8_t hdr = qtest_readb(qts, br_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    /* Verify PCIe capability (upstream side is PCIe) */
    uint8_t pcie_cap = cangyao_pci_find_capability(qts, br_ecam,
                                                   PCI_CAP_ID_EXP);
    g_assert_cmpuint(pcie_cap, !=, 0);

    /* Verify class code: PCI bridge */
    uint16_t class_code = qtest_readw(qts, br_ecam + PCI_CLASS_DEVICE);
    g_assert_cmphex(class_code, ==, PCI_CLASS_DEVICE_BRIDGE);

    g_assert_nonnull(strstr(topology, "p2p0"));

    qobject_unref(response);
    qtest_quit(qts);
}

/*
 * Verify x3130-upstream + xio3130-downstream switch topology.
 * Upstream port attaches to root bus; downstream ports create sub-buses.
 */
/*
 * Verify x3130-upstream + xio3130-downstream switch topology.
 * Upstream port at BDF 06.0; downstream port on switch's secondary bus.
 * Uses addr=0x6 to avoid conflict with machine's fixed BDFs.
 */
static void test_p3_x3130_switch(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t up_ecam = CANGYAO_PCIE_ECAM + 0x30000;   /* BDF 06.0 */

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device x3130-upstream,bus=pcie.0,"
                      "id=sw0,addr=0x6 "
                      "-device xio3130-downstream,bus=sw0,"
                      "id=dn0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* Verify upstream port vendor/device: TI 0x104c, XIO3130U 0x8232 */
    uint16_t up_vendor = qtest_readw(qts, up_ecam + PCI_VENDOR_ID);
    uint16_t up_device = qtest_readw(qts, up_ecam + PCI_DEVICE_ID);
    g_assert_cmphex(up_vendor, ==, 0x104c);
    g_assert_cmphex(up_device, ==, 0x8232);

    /* Verify upstream is a bridge */
    uint8_t up_hdr = qtest_readb(qts, up_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(up_hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    /* Verify topology shows upstream port */
    g_assert_nonnull(strstr(topology, "sw0"));

    /* Downstream port (dn0) won't appear in info pci without firmware
     * PCI enumeration, but QEMU accepted it without error (we got here) */

    qobject_unref(response);
    qtest_quit(qts);
}

/* Verify the three explicitly constructed bridge types coexist on the root bus. */
static void test_p3_pcie_bridges_all(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pcie-root-port,bus=pcie.0,chassis=100,slot=100,"
                      "id=rp0,addr=0x6 "
                      "-device ioh3420,bus=pcie.0,chassis=101,slot=101,"
                      "id=ioh0,addr=0x7 "
                      "-device pci-bridge,bus=pcie.0,chassis_nr=102,"
                      "id=br0,addr=0x9");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* Root complex host bridge */
    g_assert_nonnull(strstr(topology, "Host bridge"));

    /* All three bridges should appear */
    g_assert_nonnull(strstr(topology, "rp0"));
    g_assert_nonnull(strstr(topology, "ioh0"));
    g_assert_nonnull(strstr(topology, "br0"));

    /* Verify all are PCI bridges */
    g_assert_cmpuint(cangyao_string_count(topology, "PCI bridge"), >=, 3);

    qobject_unref(response);
    qtest_quit(qts);
}

/*
 * Verify the QOM construction graph for a device requested below a PCIe root
 * port. This does not claim downstream enumeration, BAR assignment, or INTx
 * delivery; those require a programmed secondary bus and firmware routing.
 */
static void test_p3_pcie_bridge_downstream_device(void)
{
    QTestState *qts;
    QDict *response;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pcie-root-port,bus=pcie.0,chassis=100,slot=100,"
                      "id=rp0,addr=0x6 "
                      "-device edu,bus=rp0,id=edu0");
    g_assert_nonnull(qts);

    /* Verify root port bridge exists via info pci */
    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    const char *topology = qdict_get_str(response, "return");
    g_assert_nonnull(strstr(topology, "PCI bridge"));
    g_assert_nonnull(strstr(topology, "rp0"));

    /* Verify bridge has PCIe capability (via ECAM) */
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + 0x30000;
    uint8_t pcie_cap = cangyao_pci_find_capability(qts, rp_ecam,
                                                   PCI_CAP_ID_EXP);
    g_assert_cmpuint(pcie_cap, !=, 0);

    /* Verify bridge class code */
    uint16_t class_code = qtest_readw(qts, rp_ecam + PCI_CLASS_DEVICE);
    g_assert_cmphex(class_code, ==, PCI_CLASS_DEVICE_BRIDGE);

    /* Verify bridge header type */
    uint8_t hdr = qtest_readb(qts, rp_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    char *qtree = qtest_hmp(qts, "info qtree");
    g_assert_nonnull(qtree);
    g_assert_nonnull(strstr(qtree, "dev: edu"));
    g_free(qtree);

    qobject_unref(response);
    qtest_quit(qts);
}

static void test_p3_pcie_nested_bridge_graph(void)
{
    QTestState *qts;
    char *qtree;
    const char *root_port;
    const char *bridge;
    const char *endpoint;
    const uint64_t root_port_ecam = CANGYAO_PCIE_ECAM + (6ULL << 15);
    const uint64_t bridge_ecam = CANGYAO_PCIE_ECAM + (1ULL << 20);
    const uint64_t endpoint_ecam = CANGYAO_PCIE_ECAM + (2ULL << 20) +
                                   (1ULL << 15);
    const uint64_t endpoint_bar = CANGYAO_PCIE_MMIO32 + 0x200000;
    const uint32_t endpoint_irq = CANGYAO_PCIE_IRQ + 3;
    const uint32_t pending_offset = APLIC_SETIP_BASE +
                                    (endpoint_irq / 32) * sizeof(uint32_t);
    const uint32_t pending_mask = 1u << (endpoint_irq % 32);
    const uint32_t wrong_irq = endpoint_irq - 1;
    const uint32_t wrong_pending_offset = APLIC_SETIP_BASE +
                                          (wrong_irq / 32) * sizeof(uint32_t);
    const uint32_t wrong_pending_mask = 1u << (wrong_irq % 32);

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pcie-root-port,bus=pcie.0,chassis=100,slot=100,"
                      "id=rp0,addr=0x6 "
                      "-device pci-bridge,bus=rp0,chassis_nr=101,"
                      "id=br0,addr=0x0 "
                      "-device edu,bus=br0,id=edu0,addr=0x1");
    g_assert_nonnull(qts);

    qtree = qtest_hmp(qts, "info qtree");
    g_assert_nonnull(qtree);
    root_port = strstr(qtree, "dev: pcie-root-port, id \"rp0\"");
    bridge = root_port ? strstr(root_port, "dev: pci-bridge, id \"br0\"") : NULL;
    endpoint = bridge ? strstr(bridge, "dev: edu, id \"edu0\"") : NULL;
    g_assert_nonnull(root_port);
    g_assert_nonnull(bridge);
    g_assert_nonnull(endpoint);
    g_assert_true(root_port < bridge);
    g_assert_true(bridge < endpoint);

    qtest_writeb(qts, root_port_ecam + PCI_SECONDARY_BUS, 1);
    qtest_writeb(qts, root_port_ecam + PCI_SUBORDINATE_BUS, 2);
    qtest_writew(qts, root_port_ecam + PCI_MEMORY_BASE,
                 CANGYAO_PCIE_MMIO32 >> 16);
    qtest_writew(qts, root_port_ecam + PCI_MEMORY_LIMIT,
                 (endpoint_bar + 0xfffff) >> 16);
    qtest_writew(qts, root_port_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);

    g_assert_cmphex(qtest_readw(qts, bridge_ecam + PCI_VENDOR_ID), ==,
                    PCI_VENDOR_ID_REDHAT);
    g_assert_cmphex(qtest_readw(qts, bridge_ecam + PCI_DEVICE_ID), ==,
                    0x0001);
    qtest_writeb(qts, bridge_ecam + PCI_PRIMARY_BUS, 1);
    qtest_writeb(qts, bridge_ecam + PCI_SECONDARY_BUS, 2);
    qtest_writeb(qts, bridge_ecam + PCI_SUBORDINATE_BUS, 2);
    qtest_writew(qts, bridge_ecam + PCI_MEMORY_BASE,
                 CANGYAO_PCIE_MMIO32 >> 16);
    qtest_writew(qts, bridge_ecam + PCI_MEMORY_LIMIT,
                 (endpoint_bar + 0xfffff) >> 16);
    qtest_writew(qts, bridge_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmpuint(qtest_readb(qts, root_port_ecam + PCI_SECONDARY_BUS), ==, 1);
    g_assert_cmpuint(qtest_readb(qts, root_port_ecam + PCI_SUBORDINATE_BUS), ==, 2);
    g_assert_cmpuint(qtest_readb(qts, bridge_ecam + PCI_PRIMARY_BUS), ==, 1);
    g_assert_cmpuint(qtest_readb(qts, bridge_ecam + PCI_SECONDARY_BUS), ==, 2);
    g_assert_cmpuint(qtest_readb(qts, bridge_ecam + PCI_SUBORDINATE_BUS), ==, 2);

    g_assert_cmphex(qtest_readl(qts, endpoint_ecam + PCI_VENDOR_ID), ==,
                    0x11e81234);
    qtest_writel(qts, endpoint_ecam + PCI_BASE_ADDRESS_0, endpoint_bar);
    qtest_writew(qts, endpoint_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readl(qts, endpoint_bar), ==, 0x010000ed);
    g_assert_cmpuint(qtest_readb(qts, endpoint_ecam + PCI_INTERRUPT_PIN), ==, 1);
    g_assert_cmpuint(cangyao_pci_find_capability(qts, endpoint_ecam,
                                                  PCI_CAP_ID_MSI), !=, 0);

    cangyao_aplic_configure_source(qts, endpoint_irq);
    qtest_writel(qts, endpoint_bar + EDU_IRQ_RAISE, 1);
    cangyao_aplic_assert_pending(qts, endpoint_irq);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE +
                                wrong_pending_offset) & wrong_pending_mask,
                    ==, 0);
    qtest_writel(qts, endpoint_bar + EDU_IRQ_LOWER, 1);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, endpoint_irq);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_APLIC_S_BASE + pending_offset) &
                    pending_mask, ==, 0);

    g_free(qtree);
    qtest_quit(qts);
}

/* ── P3: USB controller verification ─────────────────────────────── */

/*
 * Verify NEC uPD720200 XHCI attaches as PCIe endpoint.
 * Representative USB 3.0 controller on GPEX root bus.
 */
static void test_p3_nec_xhci(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000; /* BDF 06.0 */

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device nec-usb-xhci,bus=pcie.0,addr=0x6,id=xhci1");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* NEC XHCI: vendor 0x1033, device 0x0194 */
    uint16_t vendor = qtest_readw(qts, ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x1033);
    g_assert_cmphex(device, ==, 0x0194);

    /* Verify BAR0 (64-bit MMIO) */
    uint32_t bar0 = qtest_readl(qts, ecam + PCI_BASE_ADDRESS_0);
    g_assert_cmphex(bar0 & PCI_BASE_ADDRESS_SPACE, ==,
                    PCI_BASE_ADDRESS_SPACE_MEMORY);

    /* Verify MSI-X capability */
    uint8_t msix_cap = cangyao_pci_find_capability(qts, ecam,
                                                   PCI_CAP_ID_MSIX);
    g_assert_cmpuint(msix_cap, !=, 0);

    g_assert_nonnull(strstr(topology, "xhci1"));
    qobject_unref(response);
    qtest_quit(qts);
}

/* ── P3: Network verification ────────────────────────────────────── */

/*
 * Verify e1000 attaches as PCIe endpoint with NIC backend.
 * Representative GbE controller.
 */
static void test_p3_e1000(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device e1000,bus=pcie.0,addr=0x6,id=nic0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* e1000: Intel vendor 0x8086, device 0x100e */
    uint16_t vendor = qtest_readw(qts, ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x8086);
    g_assert_cmphex(device, ==, 0x100e);

    /* e1000 uses INTx only (no MSI in default config) */
    uint8_t int_pin = qtest_readb(qts, ecam + PCI_INTERRUPT_PIN);
    g_assert_cmphex(int_pin, ==, 1); /* pin A */

    g_assert_nonnull(strstr(topology, "nic0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/* ── P3: Storage verification ────────────────────────────────────── */

/*
 * Verify NVMe controller attaches as PCIe endpoint.
 */
static void test_p3_nvme(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device nvme,bus=pcie.0,addr=0x6,id=nvme0,"
                      "serial=1234");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* NVMe: vendor 0x1b36 (Red Hat), device 0x0010 */
    uint16_t vendor = qtest_readw(qts, ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x1b36);
    g_assert_cmphex(device, ==, 0x0010);

    /* Verify class code: mass storage (0x0108xx) */
    uint8_t class_prog = qtest_readb(qts, ecam + 0x09);
    g_assert_cmphex(class_prog, ==, 0x02); /* NVMe class prog */

    g_assert_nonnull(strstr(topology, "nvme0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/*
 * Verify LSI 53c895a SCSI controller attaches as PCIe endpoint.
 */
static void test_p3_lsi_scsi(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device lsi53c895a,bus=pcie.0,addr=0x6,id=scsi0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* LSI: vendor 0x1000, device 0x0012 */
    uint16_t vendor = qtest_readw(qts, ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x1000);
    g_assert_cmphex(device, ==, 0x0012);

    g_assert_nonnull(strstr(topology, "scsi0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/* ── P3: virtio verification ─────────────────────────────────────── */

/*
 * Verify virtio-blk PCI transport attaches as PCIe endpoint.
 */
static void test_p3_virtio_blk_pci(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=none,id=drv0,file=null-co://,format=raw "
                      "-device virtio-blk-pci,bus=pcie.0,addr=0x6,"
                      "drive=drv0,id=vblk0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* virtio-blk: vendor 0x1af4, device 0x1001 (transitional) */
    uint16_t vendor = qtest_readw(qts, ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x1af4);
    g_assert_cmphex(device, ==, 0x1001);

    /* Verify virtio capabilities exist */
    uint8_t common_cap = cangyao_virtio_pci_find_capability(qts, ecam, 1);
    g_assert_cmpuint(common_cap, !=, 0);

    g_assert_nonnull(strstr(topology, "vblk0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/*
 * Verify virtio-net PCI transport attaches as PCIe endpoint.
 */
static void test_p3_virtio_net_pci(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device virtio-net-pci,bus=pcie.0,addr=0x6,"
                      "id=vnet0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* virtio-net: vendor 0x1af4, device 0x1000 (transitional) */
    uint16_t vendor = qtest_readw(qts, ecam + PCI_VENDOR_ID);
    uint16_t device = qtest_readw(qts, ecam + PCI_DEVICE_ID);
    g_assert_cmphex(vendor, ==, 0x1af4);
    g_assert_cmphex(device, ==, 0x1000);

    g_assert_nonnull(strstr(topology, "vnet0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/* ── P3: Display verification ────────────────────────────────────── */

/*
 * Verify VGA attaches as PCIe endpoint.
 */
static void test_p3_vga(void)
{
    QTestState *qts;
    QDict *response;
    const char *topology;
    const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device VGA,bus=pcie.0,addr=0x6,id=vga0");
    g_assert_nonnull(qts);

    response = qtest_qmp(qts,
        "{ 'execute': 'human-monitor-command',"
        "  'arguments': { 'command-line': 'info pci' } }");
    topology = qdict_get_str(response, "return");

    /* VGA: class 0x0300xx */
    uint8_t class_hi = qtest_readb(qts, ecam + PCI_CLASS_DEVICE + 1);
    g_assert_cmphex(class_hi, ==, 0x03);

    g_assert_nonnull(strstr(topology, "vga0"));
    qobject_unref(response);
    qtest_quit(qts);
}

/* ── P3: I2C slave verification ──────────────────────────────────── */

/*
 * Verify I2C DDC slave attaches to I2C bus.
 */
static void test_p3_i2c_ddc(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device i2c-ddc,bus=i2c-bus.0,id=ddc0");
    g_assert_nonnull(qts);

    /* If QEMU didn't reject the device, it attached successfully */
    qtest_quit(qts);
}

/* ── P3: SPI-NOR flash verification ──────────────────────────────── */

/*
 * Verify a representative SPI-NOR flash attaches to SSI bus.
 * Uses w25q64 as a common 64Mbit SPI-NOR part.
 */
static void test_p3_spi_nor(void)
{
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device w25q64,bus=ssi");
    g_assert_nonnull(qts);

    /* If QEMU didn't reject the device, it attached successfully */
    qtest_quit(qts);
}

/* ── P3: Deep functional verification ────────────────────────────── */

/*
 * Helper: program PCI BAR via ECAM config space write and enable MMIO.
 * Returns the MMIO base address assigned to BAR0.
 */
static uint64_t cangyao_pci_program_bar0(QTestState *qts, uint64_t ecam,
                                         uint64_t mmio_base)
{
    qtest_writel(qts, ecam + PCI_BASE_ADDRESS_0, (uint32_t)mmio_base);
    qtest_writew(qts, ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    return mmio_base;
}

/* SPI-NOR attachment and PL022 reset-idle-state validation. */
static void test_p3_spi_nor_attachment(void)
{
    QTestState *qts;
    const uint64_t spi0_base = CANGYAO_SPI0_BASE;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device w25q64,bus=ssi");
    g_assert_nonnull(qts);

    /* PL022 SSPCR0 (frame format) readable */
    (void)qtest_readl(qts, spi0_base + 0x000);
    /* PL022 SSPCR1 (control) readable */
    (void)qtest_readl(qts, spi0_base + 0x004);
    /* PL022 SSPSR: BSY=0 after reset */
    uint32_t sr = qtest_readl(qts, spi0_base + 0x00C);
    g_assert_cmphex(sr & 0x10, ==, 0);

    qtest_quit(qts);
}

/*
 * NVMe: program BAR, read CAP/VS/CSTS registers, verify controller.
 */
static void test_p3_nvme_deep(void)
{
    QTestState *qts;
    const uint64_t nvme_ecam = CANGYAO_PCIE_ECAM + 0x30000;
    const uint64_t nvme_bar = CANGYAO_PCIE_MMIO32;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device nvme,bus=pcie.0,addr=0x6,id=nvme0,"
                      "serial=1234");
    g_assert_nonnull(qts);

    cangyao_pci_program_bar0(qts, nvme_ecam, nvme_bar);

    /* NVMe CAP at 0x00: MQES (max queue entries - 1) */
    uint32_t cap_lo = qtest_readl(qts, nvme_bar + 0x00);
    uint32_t mqes = cap_lo & 0xFFFF;
    g_assert_cmpuint(mqes, >=, 3);

    /* NVMe VS at 0x08: major version */
    uint32_t vs = qtest_readl(qts, nvme_bar + 0x08);
    g_assert_cmphex(vs >> 16, ==, 1);

    /* NVMe CSTS at 0x1C: RDY=0 after reset */
    uint32_t csts = qtest_readl(qts, nvme_bar + 0x1C);
    g_assert_cmphex(csts & 0x1, ==, 0);

    /* NVMe CC (Controller Configuration) at 0x14: EN=0 after reset */
    uint32_t cc = qtest_readl(qts, nvme_bar + 0x14);
    g_assert_cmphex(cc & 0x1, ==, 0);

    qtest_quit(qts);
}

/*
 * virtio-blk: program BAR, read common config (features, status, queues).
 */
static void test_p3_virtio_blk_deep(void)
{
    QTestState *qts;
    const uint64_t vblk_ecam = CANGYAO_PCIE_ECAM + 0x30000;
    const uint64_t bar_base = CANGYAO_PCIE_MMIO32;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=none,id=drv0,file=null-co://,format=raw "
                      "-device virtio-blk-pci,bus=pcie.0,addr=0x6,"
                      "drive=drv0,id=vblk0");
    g_assert_nonnull(qts);

    /* Find common config capability */
    uint8_t common_cap = cangyao_virtio_pci_find_capability(
        qts, vblk_ecam, 1);
    g_assert_cmpuint(common_cap, !=, 0);
    uint8_t common_bar_num = qtest_readb(qts, vblk_ecam + common_cap + 4);
    uint32_t common_offset = qtest_readl(qts, vblk_ecam + common_cap + 8);

    /* Program the BAR that common config points to */
    if (common_bar_num == 4) {
        /* 64-bit BAR4: write BAR4 and BAR5 */
        qtest_writel(qts, vblk_ecam + PCI_BASE_ADDRESS_0 + 16,
                     (uint32_t)bar_base);
        qtest_writel(qts, vblk_ecam + PCI_BASE_ADDRESS_0 + 20, 0);
    } else {
        qtest_writel(qts, vblk_ecam + PCI_BASE_ADDRESS_0 + common_bar_num * 4,
                     (uint32_t)bar_base);
    }
    qtest_writew(qts, vblk_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    uint64_t cfg = bar_base + common_offset;

    qtest_writel(qts, cfg, 0);
    uint32_t dev_features = qtest_readl(qts, cfg + 4);
    /* virtio-blk has at least VIRTIO_BLK_F_SIZE_MAX or geometry */
    /* Just verify we can read and it's not all-ones (BAR not mapped) */
    g_assert_cmphex(dev_features, !=, 0xFFFFFFFF);

    /* virtio_pci_common_cfg layout:
     * +0  device_feature_select (4)
     * +4  device_feature (4)
     * +8  driver_feature_select (4)
     * +12 driver_feature (4)
     * +16 msix_config (2)
     * +18 num_queues (2)
     * +20 device_status (1)
     * +21 config_generation (1)
     * +22 queue_select (2)
     * +24 queue_size (2)
     */
    /* num_queues: should be >= 1 */
    uint16_t num_queues = qtest_readw(qts, cfg + 18);
    g_assert_cmpuint(num_queues, >=, 1);

    /* Select queue 0 and read its size */
    qtest_writew(qts, cfg + 22, 0); /* queue_select = 0 */
    uint16_t queue_size = qtest_readw(qts, cfg + 24);
    g_assert_cmpuint(queue_size, >=, 1);
    g_assert_cmpuint(queue_size, <=, 32768);

    /* Device status (offset 20): 0 after reset */
    uint8_t status = qtest_readb(qts, cfg + 20);
    g_assert_cmphex(status, ==, 0);

    /* ISR status capability */
    uint8_t isr_cap = cangyao_virtio_pci_find_capability(qts, vblk_ecam, 3);
    g_assert_cmpuint(isr_cap, !=, 0);
    (void)qtest_readb(qts, vblk_ecam + isr_cap + 4);
    uint32_t isr_offset = qtest_readl(qts, vblk_ecam + isr_cap + 8);
    uint32_t isr = qtest_readl(qts, bar_base + isr_offset);
    /* ISR should be 0 after reset (no pending interrupts) */
    g_assert_cmphex(isr, ==, 0);

    qtest_quit(qts);
}

/*
 * virtio-net: program BAR, read common config + device config (MAC).
 */
static void test_p3_virtio_net_deep(void)
{
    QTestState *qts;
    const uint64_t vnet_ecam = CANGYAO_PCIE_ECAM + 0x30000;
    const uint64_t bar_base = CANGYAO_PCIE_MMIO32;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device virtio-net-pci,bus=pcie.0,addr=0x6,"
                      "id=vnet0");
    g_assert_nonnull(qts);

    /* Find common and device config capabilities */
    uint8_t common_cap = cangyao_virtio_pci_find_capability(qts, vnet_ecam, 1);
    g_assert_cmpuint(common_cap, !=, 0);
    uint8_t common_bar_num = qtest_readb(qts, vnet_ecam + common_cap + 4);
    uint32_t common_offset = qtest_readl(qts, vnet_ecam + common_cap + 8);

    uint8_t dev_cap = cangyao_virtio_pci_find_capability(qts, vnet_ecam, 4);
    g_assert_cmpuint(dev_cap, !=, 0);
    uint32_t dev_offset = qtest_readl(qts, vnet_ecam + dev_cap + 8);

    /* Program the BAR that common config points to */
    if (common_bar_num == 4) {
        qtest_writel(qts, vnet_ecam + PCI_BASE_ADDRESS_0 + 16,
                     (uint32_t)bar_base);
        qtest_writel(qts, vnet_ecam + PCI_BASE_ADDRESS_0 + 20, 0);
    } else {
        qtest_writel(qts, vnet_ecam + PCI_BASE_ADDRESS_0 + common_bar_num * 4,
                     (uint32_t)bar_base);
    }
    qtest_writew(qts, vnet_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);

    qtest_writel(qts, bar_base + common_offset, 0);
    uint32_t features = qtest_readl(qts, bar_base + common_offset + 4);
    g_assert_cmphex(features, !=, 0xFFFFFFFF);

    /* Device status = 0 after reset */
    uint8_t status = qtest_readb(qts, bar_base + common_offset + 20);
    g_assert_cmphex(status, ==, 0);

    uint16_t num_queues = qtest_readw(qts, bar_base + common_offset + 18);
    g_assert_cmpuint(num_queues, >=, 1);
    qtest_writew(qts, bar_base + common_offset + 22, 0);
    g_assert_cmpuint(qtest_readw(qts, bar_base + common_offset + 24), >=, 1);

    /* Device config: virtio_net_config starts with mac[6] */
    uint8_t mac0 = qtest_readb(qts, bar_base + dev_offset);
    uint8_t mac1 = qtest_readb(qts, bar_base + dev_offset + 1);
    /* MAC set by QEMU backend; just verify BAR is mapped (not 0xFF) */
    g_assert_cmphex(mac0, !=, 0xFF);
    g_assert_cmphex(mac1, !=, 0xFF);

    /* MSI-X capability */
    uint8_t msix_cap = cangyao_pci_find_capability(qts, vnet_ecam,
                                                   PCI_CAP_ID_MSIX);
    g_assert_cmpuint(msix_cap, !=, 0);

    qtest_quit(qts);
}

/*
 * e1000: program BAR, read RAL/RAH for MAC, verify status register.
 */
static void test_p3_e1000_deep(void)
{
    QTestState *qts;
    const uint64_t e1000_ecam = CANGYAO_PCIE_ECAM + 0x30000;
    const uint64_t bar_base = CANGYAO_PCIE_MMIO32;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device e1000,bus=pcie.0,addr=0x6,id=nic0");
    g_assert_nonnull(qts);

    cangyao_pci_program_bar0(qts, e1000_ecam, bar_base);

    /* e1000 STATUS (0x0008): link status */
    uint32_t status = qtest_readl(qts, bar_base + 0x0008);
    /* Should be readable (not 0xFFFFFFFF = unmapped) */
    g_assert_cmphex(status, !=, 0xFFFFFFFF);

    /* e1000 RAL (0x5400) + RAH (0x5404): MAC address */
    (void)qtest_readl(qts, bar_base + 0x5400);
    uint32_t rah = qtest_readl(qts, bar_base + 0x5404);
    /* RAH bit 31 = AV (Address Valid) */
    g_assert_cmphex(rah & (1u << 31), !=, 0);

    /* e1000 ICR (0x00C0): Interrupt Cause Read - should be 0 or have bits */
    uint32_t icr = qtest_readl(qts, bar_base + 0x00C0);
    (void)icr;

    qtest_quit(qts);
}

static void test_p3_pcie_root_port_intx_metadata(void)
{
    QTestState *qts;
    const uint64_t rp_ecam = CANGYAO_PCIE_ECAM + 0x30000;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pcie-root-port,bus=pcie.0,chassis=100,slot=100,"
                      "id=rp0,addr=0x6 "
                      "-device edu,bus=rp0,id=edu0");
    g_assert_nonnull(qts);

    /* Root port is a bridge */
    uint8_t hdr = qtest_readb(qts, rp_ecam + PCI_HEADER_TYPE);
    g_assert_cmphex(hdr & PCI_HEADER_TYPE_BRIDGE, !=, 0);

    /* INTx pin A */
    uint8_t int_pin = qtest_readb(qts, rp_ecam + PCI_INTERRUPT_PIN);
    g_assert_cmphex(int_pin, ==, 1);

    qtest_quit(qts);
}

/*
 * NEC XHCI: program BAR, verify operational registers.
 */
static void test_p3_nec_xhci_deep(void)
{
    QTestState *qts;
    const uint64_t xhci_ecam = CANGYAO_PCIE_ECAM + 0x30000;
    const uint64_t bar_base = CANGYAO_PCIE_MMIO32;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device nec-usb-xhci,bus=pcie.0,addr=0x6,id=xhci1");
    g_assert_nonnull(qts);

    /* NEC XHCI BAR0 is 64-bit; program both BAR0 and BAR1 */
    qtest_writel(qts, xhci_ecam + PCI_BASE_ADDRESS_0, (uint32_t)bar_base);
    qtest_writel(qts, xhci_ecam + PCI_BASE_ADDRESS_0 + 4, 0);
    qtest_writew(qts, xhci_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);

    /* CAPLENGTH at offset 0 */
    uint8_t caplength = qtest_readb(qts, bar_base);
    g_assert_cmpuint(caplength, >=, 0x20);
    g_assert_cmpuint(caplength, <=, 0xFF);

    /* HCSPARAMS1 at offset 4 */
    uint32_t hcsparams1 = qtest_readl(qts, bar_base + 0x04);
    uint32_t max_slots = hcsparams1 & 0xFF;
    g_assert_cmpuint(max_slots, >=, 1);

    /* HCSPARAMS2 at offset 8 */
    uint32_t hcsparams2 = qtest_readl(qts, bar_base + 0x08);
    (void)hcsparams2;

    /* HCCPARAMS1 at offset 0x10 */
    (void)qtest_readl(qts, bar_base + 0x10);

    /* Operational registers at caplength offset */
    uint64_t op = bar_base + caplength;

    /* USBCMD at op+0x00: 0 after reset */
    uint32_t usbcmd = qtest_readl(qts, op + 0x00);
    g_assert_cmphex(usbcmd, ==, 0);

    /* USBSTS at op+0x04: HCH=1 (halted) after reset */
    uint32_t usbsts = qtest_readl(qts, op + 0x04);
    g_assert_cmphex(usbsts & 0x1, ==, 1);

    /* DNCTRL at op+0x14: device notification control */
    uint32_t dnctrl = qtest_readl(qts, op + 0x14);
    g_assert_cmphex(dnctrl, ==, 0);

    /* CRCR at op+0x18: command ring control = 0 after reset */
    uint32_t crcr = qtest_readl(qts, op + 0x18);
    g_assert_cmphex(crcr, ==, 0);

    qtest_quit(qts);
}

/* ── P3: Batch PCIe endpoint verification ────────────────────────── */

static void test_p3_pcie_endpoints(void)
{
    static const char *models[] = {
        "ich9-usb-ehci1", "ich9-usb-ehci2",
        "ich9-usb-uhci1", "ich9-usb-uhci2", "ich9-usb-uhci3",
        "ich9-usb-uhci4", "ich9-usb-uhci5", "ich9-usb-uhci6",
        "pci-ohci", "piix3-usb-uhci", "piix4-usb-uhci", "usb-ehci",
        "e1000", "e1000-82544gc", "e1000-82545em", "e1000e", "igb",
        "rtl8139", "pcnet", "ne2k_pci", "tulip", "vmxnet3",
        "i82550", "i82551", "i82557a", "i82557b", "i82557c",
        "i82558a", "i82558b", "i82559a", "i82559b", "i82559c", "i82559er", "i82562",
        "nvme,serial=1234", "ufs", "sdhci-pci",
        "lsi53c810", "lsi53c895a", "am53c974",
        "megasas", "megasas-gen2", "mptsas1068", "pvscsi", "dc390", "ich9-ahci",
        "VGA", "cirrus-vga", "bochs-display", "ati-vga", "secondary-vga",
        "AC97", "ES1370", "intel-hda", "ich9-intel-hda",
        "edu", "i6300esb", "pvpanic-pci", "pci-testdev",
        "pci-serial", "pci-serial-2x", "pci-serial-4x",
        "iommu-testdev", "rocker",
        "riscv-iommu-pci",
        "pcie-root-port", "ioh3420", "pcie-pci-bridge",
        "x3130-upstream", "i82801b11-bridge",
        "virtio-blk-pci,drive=drv0", "virtio-scsi-pci", "virtio-net-pci",
        "virtio-rng-pci", "virtio-balloon-pci", "virtio-serial-pci",
        "virtio-gpu-pci", "virtio-sound-pci",
        "virtio-blk-pci-non-transitional,drive=drv0",
        "virtio-net-pci-non-transitional", "virtio-scsi-pci-non-transitional",
        "virtio-blk-pci-transitional,drive=drv0",
        "virtio-net-pci-transitional",
    };

    int pass = 0;
    int total = sizeof(models) / sizeof(models[0]);

    for (int i = 0; i < total; i++) {
        bool is_igb = !strcmp(models[i], "igb");
        QTestState *qts = qtest_initf(
            "-machine cangyao-rv64%s -S -nographic "
            "-drive if=none,id=drv0,file=null-co://,format=raw "
            "-device %s,bus=pcie.0,addr=0x6",
            is_igb ? ",iommu=off" : "", models[i]);

        const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;
        uint32_t vd = qtest_readl(qts, ecam);
        if (vd == 0xFFFFFFFF || vd == 0) {
            g_test_message("FAIL: %s ECAM=0x%08x", models[i], vd);
        } else {
            pass++;
        }
        qtest_quit(qts);
    }

    /* Special PCI models - CAN bus, ACPI ERST, VFIO */
    /* Note: CAN bus models (kvaser_pci, ctucan_pci, mioe3680_pci, pcm3680_pci)
     * require can-bus object backend. Tested separately. */
    {
        QTestState *qts2 = qtest_initf(
            "-machine cangyao-rv64 -S -nographic "
            "-object memory-backend-ram,id=erstmem,size=8m "
            "-device acpi-erst,bus=pcie.0,addr=0x6,memdev=erstmem");
        if (qts2) { pass++; qtest_quit(qts2); }
        total++;
    }
    /* Note: vfio-pci-nohotplug requires host IOMMU device */

    g_test_message("PCIe endpoints: %d/%d passed", pass, total);
    g_assert_cmpint(pass, ==, total);
}

/* ── P3: SPI-NOR batch verification ──────────────────────────────── */

static void test_p3_spi_nor_batch(void)
{
    /* All 133 SPI-NOR models - validated to start on PL022 SSI bus */
    static const char *models[] = {
        "at25128a-nonjedec", "at25256a-nonjedec", "at25df041a", "at25df321a",
        "at25df641", "at25fs010", "at25fs040", "at26df081a", "at26df161a",
        "at26df321", "at26f004", "at45db081d",
        "en25f32", "en25p32", "en25p64", "en25q32b", "en25q64",
        "gd25q32", "gd25q64",
        "is25lp016d", "is25lp032", "is25lp064", "is25lp080d", "is25lp128",
        "is25lp256", "is25lq040b", "is25wp032", "is25wp064", "is25wp128", "is25wp256",
        "m25p05", "m25p10", "m25p128", "m25p16", "m25p20", "m25p32", "m25p40",
        "m25p64", "m25p80", "m25pe16", "m25pe20", "m25pe80",
        "m25px32", "m25px32-s0", "m25px32-s1", "m25px64",
        "m45pe10", "m45pe16", "m45pe80",
        "mt25ql01g", "mt25ql02g", "mt25ql512ab", "mt25qu01g", "mt25qu02g",
        "mt35xu01g", "mt35xu02gbba",
        "mx25l12805d", "mx25l12855e", "mx25l1606e", "mx25l2005a",
        "mx25l25635e", "mx25l25635f", "mx25l25655e", "mx25l3205d",
        "mx25l4005a", "mx25l6405d", "mx25l8005",
        "mx66l1g45g", "mx66l51235f", "mx66u1g45g", "mx66u51235f",
        "n25q00a", "n25q00", "n25q032a11", "n25q032a13", "n25q032",
        "n25q064a11", "n25q064a13", "n25q064", "n25q128a11", "n25q128a13", "n25q128",
        "n25q256a11", "n25q256a13", "n25q256a", "n25q512a11", "n25q512a13",
        "n25q512a", "n25q512ax3",
        "s25fl016k", "s25fl064k", "s25fl129p0", "s25fl129p1",
        "s25fl256s0", "s25fl256s1", "s25fl512s", "s25fs512s",
        "s25sl004a", "s25sl008a", "s25sl016a", "s25sl032a", "s25sl032p",
        "s25sl064a", "s25sl064p", "s25sl12800", "s25sl12801",
        "s70fl01gs", "s70fs01gs",
        "sst25vf016b", "sst25vf032b", "sst25vf040b", "sst25vf080b",
        "sst25wf010", "sst25wf020", "sst25wf040", "sst25wf080", "sst25wf512",
        "w25q01jvq", "w25q02jvm", "w25q256", "w25q32", "w25q32dw",
        "w25q512jv", "w25q64", "w25q80bl", "w25q80",
        "w25x10", "w25x16", "w25x20", "w25x32", "w25x40", "w25x64", "w25x80",
    };

    const uint64_t spi0_base = CANGYAO_SPI0_BASE;
    int pass = 0;
    int total = sizeof(models) / sizeof(models[0]);

    for (int i = 0; i < total; i++) {
        QTestState *qts = qtest_initf(
            "-machine cangyao-rv64 -S -nographic -device %s,bus=ssi", models[i]);

        /* Verify PL022 SR: BSY=0 */
        uint32_t sr = qtest_readl(qts, spi0_base + 0x00C);
        if (sr & 0x10) {
            g_test_message("FAIL: %s BSY=1", models[i]);
        } else {
            pass++;
        }
        qtest_quit(qts);
    }

    g_test_message("SPI-NOR: %d/%d passed", pass, total);
    g_assert_cmpint(pass, ==, total);
}

/* ── P3: SPI-NOR JEDEC readback proof ────────────────────────────── */

/*
 * Drive one full SPI command through the real PL022 <-> SSI <-> m25p80 path.
 *
 * The PL022 has no chip-select line, but m25p80 declares SSI_CS_LOW with the
 * SSI default cs=0, so the part is permanently selected and ssi_transfer()
 * reaches it.  Every byte written to SPIDR is exchanged for the byte the
 * peripheral shifts back, so the response for byte N is read after byte N is
 * pushed.  The opcode byte itself returns whatever the previous state produced
 * (zero from STATE_IDLE), hence the caller supplies rx[] sized for the payload
 * only and we discard the opcode's echo.
 *
 * Note the bus: an unqualified "-device ...,bus=ssi" binds to the first SSI bus
 * in qtree order, which on this machine is SPI5 (CANGYAO_SPI5_BASE), not SPI0.
 */
static void cangyao_spi_nor_xfer(QTestState *qts, uint64_t base,
                                 uint8_t opcode, uint8_t *rx, size_t rx_len)
{
    /* 8-bit frames, SPI mode 0; enable the port and a legal clock prescale. */
    qtest_writel(qts, base + SPICR0, 0x07);
    qtest_writel(qts, base + SPICPSR, 0x02);
    qtest_writel(qts, base + SPICR1, SPICR1_SSE);

    /* Opcode byte: its RX companion is the pre-command state and unused. */
    qtest_writel(qts, base + SPIDR, opcode);
    (void)qtest_readl(qts, base + SPIDR);

    for (size_t i = 0; i < rx_len; i++) {
        qtest_writel(qts, base + SPIDR, 0x00);
        rx[i] = qtest_readl(qts, base + SPIDR) & 0xff;
    }
}

/*
 * Prove every m25p80 part name in the generated JEDEC matrix really answers
 * RDID with its own identity over the Cangyao PL022.  This is strictly
 * stronger than P3 admission: admission only shows the device appears in the
 * qtree, whereas this exchanges bytes with the model and compares them against
 * the ids declared in hw/block/m25p80.c.
 *
 * Two parts (at25128a-nonjedec, at25256a-nonjedec) declare jedec_id 0, so
 * id_len is 0 and RDID legitimately returns all zeroes -- indistinguishable
 * from an empty bus.  Those are proven by a READ (0x03) of the erased array
 * instead, which returns 0xFF only when a part is actually attached.
 *
 * Each part that does have an id also emits a per-model evidence token, which
 * scripts/cangyao-runtime-transport.tsv redeems to promote that one model to
 * qemu_transport.  The token is printed only after all six id bytes matched,
 * so a mismatching part aborts the test before its token can ever exist: the
 * token cannot be produced by a run that did not prove the claim it carries.
 * The two zero-id parts deliberately emit nothing -- an all-zero reply is not
 * a model-specific answer, so they stay at qemu_identity.
 */
static void test_p3_spi_nor_jedec_readback(void)
{
    const char *matrix_path = g_getenv("CANGYAO_SPI_NOR_JEDEC_MATRIX");
    g_autofree char *matrix = NULL;
    g_auto(GStrv) rows = NULL;
    GError *error = NULL;
    unsigned int checked = 0;
    unsigned int zero_id_parts = 0;
    unsigned int tokens = 0;
    gsize length;

    g_assert_nonnull(matrix_path);
    g_assert_true(g_file_get_contents(matrix_path, &matrix, &length, &error));
    g_assert_no_error(error);
    rows = g_strsplit(matrix, "\n", -1);

    for (unsigned int row = 2; rows[row] != NULL; row++) {
        g_auto(GStrv) fields = NULL;
        g_auto(GStrv) want_bytes = NULL;
        uint8_t rx[SPI_NOR_MAX_ID_LEN];
        QTestState *qts;
        unsigned int id_len;

        if (rows[row][0] == '\0') {
            continue;
        }
        fields = g_strsplit(rows[row], "\t", 3);
        g_assert_cmpuint(g_strv_length(fields), ==, 3);
        id_len = (unsigned int)g_ascii_strtoull(fields[1], NULL, 10);
        want_bytes = g_strsplit(fields[2], ":", SPI_NOR_MAX_ID_LEN);
        g_assert_cmpuint(g_strv_length(want_bytes), ==, SPI_NOR_MAX_ID_LEN);

        g_test_message("spi-nor readback: %s (id_len=%u)", fields[0], id_len);
        qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                          "-device %s,bus=ssi", fields[0]);
        g_assert_nonnull(qts);

        cangyao_spi_nor_xfer(qts, CANGYAO_SSI_DEFAULT_BASE, SPI_NOR_CMD_RDID,
                             rx, SPI_NOR_MAX_ID_LEN);

        for (unsigned int i = 0; i < SPI_NOR_MAX_ID_LEN; i++) {
            unsigned int want = (unsigned int)g_ascii_strtoull(want_bytes[i],
                                                               NULL, 16);
            g_assert_cmphex(rx[i], ==, want);
        }

        if (id_len == 0) {
            /*
             * Zero-id EEPROM parts: RDID cannot distinguish them from an empty
             * bus, so require a byte from the erased storage array instead.
             */
            uint8_t data[4];

            zero_id_parts++;
            cangyao_spi_nor_xfer(qts, CANGYAO_SSI_DEFAULT_BASE, SPI_NOR_CMD_READ,
                                 data, sizeof(data));
            /* 3 address bytes are consumed, then the array streams back. */
            g_assert_cmphex(data[3], ==, 0xff);
        } else {
            /* A real id must not be all-zero, otherwise the proof is vacuous. */
            g_autofree char *label = g_ascii_strup(fields[0], -1);

            g_assert_cmpuint(rx[0] | rx[1] | rx[2], !=, 0);

            /*
             * Redeemable token.  The label is the part name upper-cased with
             * every non-alphanumeric byte folded to '_', which keeps it a
             * literal grep target; the value is what this model actually
             * shifted back, not what the matrix asked for.
             */
            for (char *c = label; *c != '\0'; c++) {
                if (!g_ascii_isalnum(*c)) {
                    *c = '_';
                }
            }
            g_test_message("CANGYAO_QTEST_SPIFLASH_%s_RDID="
                           "%02x%02x%02x%02x%02x%02x", label,
                           rx[0], rx[1], rx[2], rx[3], rx[4], rx[5]);
            tokens++;
        }

        qtest_quit(qts);
        checked++;
    }

    g_test_message("spi-nor JEDEC readback: %u parts (%u zero-id, %u tokens)",
                   checked, zero_id_parts, tokens);
    g_assert_cmpuint(checked, ==, 137);
    g_assert_cmpuint(zero_id_parts, ==, 2);
    g_assert_cmpuint(tokens, ==, 135);
}

/*
 * Negative control for the readback proof: with no part on the SSI bus the
 * PL022 must shift back all zeroes.  Without this, an RDID that silently
 * returned zeroes would still "pass" for every part.
 */
static void test_p3_spi_nor_jedec_absent(void)
{
    uint8_t rx[SPI_NOR_MAX_ID_LEN];
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    cangyao_spi_nor_xfer(qts, CANGYAO_SSI_DEFAULT_BASE, SPI_NOR_CMD_RDID,
                         rx, SPI_NOR_MAX_ID_LEN);
    for (unsigned int i = 0; i < SPI_NOR_MAX_ID_LEN; i++) {
        g_assert_cmphex(rx[i], ==, 0x00);
    }

    /* The erased-array probe used for zero-id parts must also stay silent. */
    cangyao_spi_nor_xfer(qts, CANGYAO_SSI_DEFAULT_BASE, SPI_NOR_CMD_READ,
                         rx, sizeof(rx));
    g_assert_cmphex(rx[3], ==, 0x00);

    qtest_quit(qts);
}

/* ── P3: virtio PCI transport batch verification ─────────────────── */

static void test_p3_virtio_batch(void)
{
    int pass = 0;
    int total = 0;

    /* virtio PCI transports (13) */
    static const char *pci_models[] = {
        "virtio-blk-pci,drive=drv0", "virtio-scsi-pci", "virtio-net-pci",
        "virtio-rng-pci", "virtio-balloon-pci", "virtio-serial-pci",
        "virtio-gpu-pci", "virtio-sound-pci",
        "virtio-blk-pci-non-transitional,drive=drv0",
        "virtio-net-pci-non-transitional",
        "virtio-scsi-pci-non-transitional",
        "virtio-blk-pci-transitional,drive=drv0",
        "virtio-net-pci-transitional",
    };
    for (int i = 0; i < sizeof(pci_models)/sizeof(pci_models[0]); i++) {
        QTestState *qts = qtest_initf(
            "-machine cangyao-rv64 -S -nographic "
            "-drive if=none,id=drv0,file=null-co://,format=raw "
            "-device %s,bus=pcie.0,addr=0x6", pci_models[i]);
        const uint64_t ecam = CANGYAO_PCIE_ECAM + 0x30000;
        uint8_t cap = cangyao_virtio_pci_find_capability(qts, ecam, 1);
        if (cap) { pass++; }
        qtest_quit(qts);
    }
    total += sizeof(pci_models)/sizeof(pci_models[0]);

    g_test_message("virtio: %d/%d passed (PCI transports)", pass, total);
    g_assert_cmpint(pass, ==, total);
}

/*
 * P3 admission is deliberately limited to construction: each matrix row starts
 * a fresh paused Cangyao machine and verifies that the requested QOM device is
 * present in its qtree.  It does not claim guest I/O, IRQ, or driver coverage.
 */
static QTestState *cangyao_runtime_admission_fixture(const char *model,
                                                      const char *fixture,
                                                      const char *mtp_root)
{
    const char *common = g_str_equal(model, "igb") ?
        "-machine cangyao-rv64,iommu=off -S -nographic " :
        "-machine cangyao-rv64 -S -nographic ";

    if (g_str_equal(fixture, "ssi")) {
        return qtest_initf("%s-device %s,bus=ssi", common, model);
    }
    if (g_str_equal(fixture, "pcie")) {
        if (g_str_equal(model, "ctucan_pci") ||
            g_str_equal(model, "mioe3680_pci") ||
            g_str_equal(model, "pcm3680_pci")) {
            return qtest_initf("%s-object can-bus,id=can0 -device %s,"
                              "bus=pcie.0,addr=0x6,canbus0=can0,canbus1=can0",
                              common, model);
        }
        if (g_str_equal(model, "kvaser_pci")) {
            return qtest_initf("%s-object can-bus,id=can0 -device kvaser_pci,"
                              "bus=pcie.0,addr=0x6,canbus=can0", common);
        }
        if (g_str_equal(model, "ivshmem-plain")) {
            return qtest_initf("%s-object memory-backend-ram,id=shmem,size=1M "
                              "-device %s,bus=pcie.0,addr=0x6,memdev=shmem",
                              common, model);
        }
        if (g_str_equal(model, "ivshmem-doorbell")) {
            return qtest_initf("%s-chardev socket,id=doorbell,path=%s/doorbell "
                              "-device %s,bus=pcie.0,addr=0x6,chardev=doorbell,"
                              "vectors=1", common, mtp_root, model);
        }
        if (g_str_equal(model, "nvme")) {
            return qtest_initf("%s-device nvme,bus=pcie.0,addr=0x6,serial=runtime",
                              common);
        }
        if (g_str_has_prefix(model, "virtio-blk-pci")) {
            return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                              "-device %s,bus=pcie.0,addr=0x6,drive=drv0",
                              common, model);
        }
        if (g_str_equal(model, "pcie-root-port") ||
            g_str_equal(model, "ioh3420")) {
            return qtest_initf("%s-device %s,bus=pcie.0,addr=0x6,id=parent,"
                              "chassis=100,slot=100", common, model);
        }
        if (g_str_equal(model, "x3130-upstream")) {
            return qtest_initf("%s-device x3130-upstream,bus=pcie.0,addr=0x6,"
                              "id=parent,port=1", common);
        }
        if (g_str_equal(model, "pci-bridge") ||
            g_str_equal(model, "pci-bridge-seat")) {
            return qtest_initf("%s-device %s,bus=pcie.0,addr=0x6,chassis_nr=1",
                              common, model);
        }
        if (g_str_equal(model, "xio3130-downstream")) {
            return qtest_initf("%s-device xio3130-downstream,bus=pcie.0,addr=0x6,"
                              "chassis=100,slot=100,port=100", common);
        }
        return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                          "-device %s,bus=pcie.0,addr=0x6", common, model);
    }
    if (g_str_equal(fixture, "usb")) {
        if (g_str_equal(model, "usb-mtp")) {
            return qtest_initf("%s-device usb-mtp,bus=usb-bus.0,rootdir=%s",
                              common, mtp_root);
        }
        if (g_str_equal(model, "usb-storage")) {
            return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                              "-device usb-storage,bus=usb-bus.0,drive=drv0", common);
        }
        if (g_str_equal(model, "usb-net")) {
            return qtest_initf("%s-netdev hubport,id=net0,hubid=0 -device usb-net,"
                              "bus=usb-bus.0,netdev=net0", common);
        }
        if (g_str_equal(model, "usb-audio")) {
            return qtest_initf("%s-audiodev driver=none,id=audio0 -device usb-audio,"
                              "bus=usb-bus.0,audiodev=audio0", common);
        }
        if (g_str_equal(model, "usb-braille")) {
            return qtest_initf("%s-chardev null,id=braille0 -device usb-braille,"
                              "bus=usb-bus.0,chardev=braille0", common);
        }
        if (g_str_equal(model, "usb-serial")) {
            return qtest_initf("%s-chardev null,id=runtime-usbserial -device usb-serial,"
                              "bus=usb-bus.0,chardev=runtime-usbserial", common);
        }
        if (g_str_equal(model, "usb-uas")) {
            return qtest_initf("%s-device usb-uas,bus=usb-bus.2", common);
        }
        return qtest_initf("%s-device %s,bus=usb-bus.0", common, model);
    }
    if (g_str_equal(fixture, "i2c")) {
        return qtest_initf("%s-device %s,bus=i2c-bus.0", common, model);
    }
    if (g_str_equal(fixture, "sd")) {
        return qtest_initf("%s-device %s,bus=sd-bus", common, model);
    }
    if (g_str_equal(fixture, "ide")) {
        return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                          "-device %s,bus=ide.0,drive=drv0", common, model);
    }
    if (g_str_equal(fixture, "hda")) {
        return qtest_initf("%s-audiodev driver=none,id=audio0 "
                          "-device intel-hda,bus=pcie.0,addr=0x6,id=hda "
                          "-device %s,bus=hda.0,audiodev=audio0", common, model);
    }
    if (g_str_equal(fixture, "virtio")) {
        g_autofree char *transport = g_strdup_printf("%.*s-pci",
                                                      (int)strlen(model) - 7,
                                                      model);

        if (g_str_equal(model, "virtio-blk-device")) {
            return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                              "-device %s,bus=pcie.0,addr=0x6,drive=drv0",
                              common, transport);
        }
        if (g_str_equal(model, "virtio-sound-device")) {
            return qtest_initf("%s-audiodev driver=none,id=audio0 -device %s,"
                              "bus=pcie.0,addr=0x6,audiodev=audio0", common, transport);
        }
        return qtest_initf("%s-device %s,bus=pcie.0,addr=0x6", common, transport);
    }
    if (g_str_equal(fixture, "virtio-serial")) {
        return qtest_initf("%s-device virtio-serial-pci,bus=pcie.0,addr=0x6,id=vs "
                          "-device %s,bus=vs.0", common, model);
    }
    if (g_str_equal(fixture, "scsi")) {
        return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                          "-device lsi53c895a,bus=pcie.0,addr=0x6,id=scsi0 "
                          "-device %s,bus=scsi0.0,drive=drv0", common, model);
    }
    if (g_str_equal(fixture, "ufs")) {
        return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                          "-device ufs,bus=pcie.0,addr=0x6,id=ufs0 "
                          "-device ufs-lu,bus=ufs0,drive=drv0", common);
    }
    if (g_str_equal(fixture, "nvme-subsys")) {
        return qtest_initf("%s-device nvme-subsys,id=subsys0", common);
    }
    if (g_str_equal(fixture, "nvme-ns")) {
        return qtest_initf("%s-drive if=none,id=drv0,file=null-co://,format=raw "
                          "-device nvme,id=nvme0,bus=pcie.0,addr=0x6,serial=runtime "
                          "-device nvme-ns,bus=nvme0,drive=drv0", common);
    }
    if (g_str_equal(fixture, "industrypack")) {
        return qtest_initf("%s-device tpci200,id=tpci0,bus=pcie.0,addr=0x6 "
                          "-device ipoctal232,bus=tpci0.0", common);
    }

    g_error("unknown Cangyao runtime admission fixture '%s' for %s", fixture, model);
}

typedef struct {
    GPid doorbell_server;
    char *mtp_root;
} CangyaoRuntimeAdmissionResources;

static bool cangyao_runtime_stop_doorbell_server(GPid pid)
{
    int status;
    pid_t wait_result;

    if (pid == 0) {
        return true;
    }
    if (kill(pid, SIGTERM) < 0 && errno != ESRCH) {
        return false;
    }
    wait_result = RETRY_ON_EINTR(waitpid(pid, &status, 0));
    if (wait_result != pid && !(wait_result < 0 && errno == ECHILD)) {
        return false;
    }
    g_spawn_close_pid(pid);
    return true;
}

static bool cangyao_runtime_admission_resources_cleanup(
    CangyaoRuntimeAdmissionResources *resources)
{
    bool success = true;

    if (!cangyao_runtime_stop_doorbell_server(resources->doorbell_server)) {
        g_test_message("failed to stop Cangyao ivshmem helper: %s",
                       g_strerror(errno));
        success = false;
    }
    resources->doorbell_server = 0;
    if (resources->mtp_root != NULL &&
        g_rmdir(resources->mtp_root) < 0 && errno != ENOENT) {
        g_test_message("failed to remove Cangyao ivshmem directory %s: %s",
                       resources->mtp_root, g_strerror(errno));
        success = false;
    }
    g_free(resources->mtp_root);
    resources->mtp_root = NULL;
    return success;
}

static void cangyao_runtime_admission_resources_destroy(gpointer opaque)
{
    CangyaoRuntimeAdmissionResources *resources = opaque;

    if (!cangyao_runtime_admission_resources_cleanup(resources)) {
        g_test_message("Cangyao runtime-admission resource cleanup failed");
        g_test_fail();
    }
    g_free(resources);
}

static GPid cangyao_runtime_start_doorbell_server(const char *mtp_root)
{
    const char *server = g_getenv("CANGYAO_IVSHMEM_SERVER");
    g_autofree char *socket_path = g_build_filename(mtp_root, "doorbell", NULL);
    const char *argv[] = {
        server, "-F", "-S", socket_path, "-m", mtp_root,
        "-M", "cangyao-doorbell", "-l", "1M", "-n", "1", NULL,
    };
    GPid pid;
    GError *error = NULL;
    unsigned int attempt;

    g_assert_nonnull(server);
    g_assert_true(g_spawn_async(NULL, (char **)argv, NULL,
                                G_SPAWN_DO_NOT_REAP_CHILD |
                                G_SPAWN_STDOUT_TO_DEV_NULL |
                                G_SPAWN_STDERR_TO_DEV_NULL,
                                NULL, NULL, &pid, &error));
    g_assert_no_error(error);
    for (attempt = 0; attempt < 100 && !g_file_test(socket_path, G_FILE_TEST_EXISTS);
         attempt++) {
        g_usleep(10000);
    }
    if (!g_file_test(socket_path, G_FILE_TEST_EXISTS)) {
        g_assert_true(cangyao_runtime_stop_doorbell_server(pid));
        return 0;
    }
    return pid;
}

static void test_p3_ivshmem_server_lifecycle(void)
{
    const char *server = g_getenv("CANGYAO_IVSHMEM_SERVER");
    g_autofree char *mtp_root = NULL;
    GError *error = NULL;
    GPid pid;
    pid_t wait_result;
    int status;
    unsigned int attempt;

    if (server == NULL) {
        g_test_skip("CANGYAO_IVSHMEM_SERVER is not configured");
        return;
    }

    mtp_root = g_dir_make_tmp("cangyao-ivshmem-lifecycle-XXXXXX", &error);
    g_assert_no_error(error);
    g_assert_nonnull(mtp_root);
    pid = cangyao_runtime_start_doorbell_server(mtp_root);
    if (pid == 0) {
        g_assert_cmpint(g_rmdir(mtp_root), ==, 0);
    }
    g_assert_cmpint(pid, !=, 0);
    g_assert_true(cangyao_runtime_stop_doorbell_server(pid));

    wait_result = 0;
    for (attempt = 0; attempt < 100 && wait_result == 0; attempt++) {
        wait_result = RETRY_ON_EINTR(waitpid(pid, &status, WNOHANG));
        if (wait_result == 0) {
            g_usleep(10000);
        }
    }
    if (wait_result == 0) {
        wait_result = RETRY_ON_EINTR(waitpid(pid, &status, 0));
    }
    g_assert_cmpint(g_rmdir(mtp_root), ==, 0);
    g_assert_cmpint(wait_result, ==, -1);
    g_assert_cmpint(errno, ==, ECHILD);
}

static void test_p3_runtime_admission_cleanup_reports_failure(void)
{
    bool cleanup_succeeded;
    CangyaoRuntimeAdmissionResources resources = { 0 };
    g_autofree char *root = NULL;
    g_autofree char *blocker = NULL;
    GError *error = NULL;

    if (!g_test_subprocess()) {
        g_test_trap_subprocess(NULL, 0, 0);
        g_test_trap_assert_failed();
        return;
    }

    root = g_dir_make_tmp("cangyao-runtime-cleanup-XXXXXX", &error);
    g_assert_no_error(error);
    g_assert_nonnull(root);
    blocker = g_build_filename(root, "blocker", NULL);
    g_assert_true(g_file_set_contents(blocker, "block", -1, &error));
    g_assert_no_error(error);
    resources.mtp_root = g_strdup(root);

    cleanup_succeeded = cangyao_runtime_admission_resources_cleanup(&resources);
    g_assert_cmpint(g_unlink(blocker), ==, 0);
    g_assert_cmpint(g_rmdir(root), ==, 0);
    g_assert_true(cleanup_succeeded);
}

static void test_p3_runtime_admission(void)
{
    const char *matrix_path = g_getenv("CANGYAO_RUNTIME_ADMISSION_MATRIX");
    g_autofree char *matrix = NULL;
    g_auto(GStrv) rows = NULL;
    CangyaoRuntimeAdmissionResources *resources;
    GError *error = NULL;
    gsize length;
    unsigned int admitted = 0;
    unsigned int expected = 0;

    g_assert_nonnull(matrix_path);
    g_assert_true(g_file_get_contents(matrix_path, &matrix, &length, &error));
    g_assert_no_error(error);
    resources = g_new0(CangyaoRuntimeAdmissionResources, 1);
    g_test_queue_destroy(cangyao_runtime_admission_resources_destroy, resources);
    resources->mtp_root = g_dir_make_tmp("cangyao-runtime-admission-XXXXXX", &error);
    g_assert_no_error(error);
    g_assert_nonnull(resources->mtp_root);
    rows = g_strsplit(matrix, "\n", -1);

    for (unsigned int row_index = 2; rows[row_index] != NULL; row_index++) {
        g_auto(GStrv) fields = NULL;
        QTestState *qts;
        QDict *response;
        const char *qtree;

        if (rows[row_index][0] == '\0') {
            continue;
        }
        expected++;
        fields = g_strsplit(rows[row_index], "\t", 4);
        g_assert_cmpuint(g_strv_length(fields), ==, 4);
        g_test_message("runtime admission: %s (%s)", fields[0], fields[1]);
        if (g_str_equal(fields[0], "ivshmem-doorbell")) {
            resources->doorbell_server =
                cangyao_runtime_start_doorbell_server(resources->mtp_root);
            if (resources->doorbell_server == 0) {
                g_assert_true(cangyao_runtime_admission_resources_cleanup(resources));
                g_error("Cangyao ivshmem helper did not create its doorbell socket");
            }
        }
        qts = cangyao_runtime_admission_fixture(fields[0], fields[1],
                                                resources->mtp_root);
        g_assert_nonnull(qts);
        response = qtest_qmp(qts,
            "{ 'execute': 'human-monitor-command', "
            "  'arguments': { 'command-line': 'info qtree' } }");
        g_assert(qdict_haskey(response, "return"));
        qtree = qdict_get_str(response, "return");
        if (strstr(qtree, fields[0]) == NULL) {
            QDict *qom_response = qtest_qmp(qts,
                "{ 'execute': 'human-monitor-command', "
                "  'arguments': { 'command-line': 'info qom-tree' } }");
            const char *qom_tree;

            g_assert(qdict_haskey(qom_response, "return"));
            qom_tree = qdict_get_str(qom_response, "return");
            g_assert_nonnull(strstr(qom_tree, fields[0]));
            qobject_unref(qom_response);
        }
        qobject_unref(response);
        qtest_quit(qts);
        if (resources->doorbell_server != 0) {
            g_assert_true(cangyao_runtime_stop_doorbell_server(
                              resources->doorbell_server));
            resources->doorbell_server = 0;
        }
        admitted++;
    }
    g_assert_cmpuint(admitted, ==, expected);
    g_assert_true(cangyao_runtime_admission_resources_cleanup(resources));
}

typedef struct CangyaoPvpanicEvents {
    unsigned int count;
    char names[8][32];
    char actions[8][16];
    bool shutdown_guest;
    char shutdown_reason[32];
} CangyaoPvpanicEvents;

static bool cangyao_pvpanic_event_cb(QTestState *qts, const char *name,
                                     QDict *event, void *opaque)
{
    CangyaoPvpanicEvents *events = opaque;

    (void)qts;
    if (!strcmp(name, "RESUME") || !strcmp(name, "STOP")) {
        return true;
    }

    if (events->count < ARRAY_SIZE(events->names)) {
        g_strlcpy(events->names[events->count], name,
                  sizeof(events->names[events->count]));
        if (qdict_haskey(event, "data")) {
            QDict *data = qdict_get_qdict(event, "data");

            if (qdict_haskey(data, "action")) {
                g_strlcpy(events->actions[events->count],
                          qdict_get_str(data, "action"),
                          sizeof(events->actions[events->count]));
            }
            if (!strcmp(name, "SHUTDOWN")) {
                events->shutdown_guest = qdict_get_bool(data, "guest");
                g_strlcpy(events->shutdown_reason,
                          qdict_get_str(data, "reason"),
                          sizeof(events->shutdown_reason));
            }
        }
    }
    events->count++;

    return false;
}

static void cangyao_pvpanic_status_barrier(QTestState *qts,
                                           const char *expected_status)
{
    QDict *response = qtest_qmp(qts,
        "{ 'execute': 'query-status' }");
    QDict *status;

    g_assert(qdict_haskey(response, "return"));
    status = qdict_get_qdict(response, "return");
    g_assert(qdict_haskey(status, "status"));
    if (expected_status) {
        g_assert_cmpstr(qdict_get_str(status, "status"), ==, expected_status);
    }
    qobject_unref(response);
}

static void cangyao_pvpanic_continue(QTestState *qts)
{
    QDict *response = qtest_qmp(qts, "{ 'execute': 'cont' }");

    g_assert(qdict_haskey(response, "return"));
    qobject_unref(response);
}

static QTestState *cangyao_pvpanic_init(uint8_t advertised_events,
                                         uint64_t *bar0,
                                         const char *panic_action)
{
    const uint64_t ecam = CANGYAO_PCIE_ECAM + (6ULL << 15);
    QTestState *qts;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-device pvpanic-pci,bus=pcie.0,addr=0x6,"
                      "events=0x%x -action panic=%s -action shutdown=pause",
                      advertised_events, panic_action);
    g_assert_nonnull(qts);

    g_assert_cmphex(qtest_readw(qts, ecam + PCI_VENDOR_ID), ==,
                    PCI_VENDOR_ID_REDHAT);
    g_assert_cmphex(qtest_readw(qts, ecam + PCI_DEVICE_ID), ==,
                    PCI_DEVICE_ID_REDHAT_PVPANIC);

    qtest_writel(qts, ecam + PCI_BASE_ADDRESS_0, CANGYAO_PCIE_MMIO32);
    qtest_writew(qts, ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readl(qts, ecam + PCI_BASE_ADDRESS_0), ==,
                    CANGYAO_PCIE_MMIO32);

    *bar0 = CANGYAO_PCIE_MMIO32;
    return qts;
}

static void cangyao_pvpanic_expect_event(QTestState *qts,
                                          const char *event_name,
                                          const char *expected_action)
{
    QDict *event = qtest_qmp_event_ref(qts, event_name);
    QDict *data;

    g_assert_nonnull(event);
    g_assert(qdict_haskey(event, "data"));
    data = qdict_get_qdict(event, "data");
    g_assert_cmpstr(qdict_get_str(data, "action"), ==, expected_action);
    qobject_unref(event);
}

static void test_p3_pvpanic_pci_guest_crash_notification(void)
{
    CangyaoPvpanicEvents events = {};
    QTestState *qts;
    uint64_t bar0;

    qts = cangyao_pvpanic_init(PVPANIC_EVENTS, &bar0, "none");
    qtest_qmp_set_event_callback(qts, cangyao_pvpanic_event_cb, &events);
    g_assert_cmphex(qtest_readb(qts, bar0), ==, PVPANIC_EVENTS);

    qtest_writeb(qts, bar0, 0);
    cangyao_pvpanic_status_barrier(qts, NULL);
    g_assert_cmpuint(events.count, ==, 0);

    qtest_writeb(qts, bar0, 0x80);
    cangyao_pvpanic_status_barrier(qts, NULL);
    g_assert_cmpuint(events.count, ==, 0);

    qtest_writeb(qts, bar0, PVPANIC_PANICKED);
    cangyao_pvpanic_status_barrier(qts, NULL);
    g_assert_cmpuint(events.count, ==, 1);
    g_assert_cmpstr(events.names[0], ==, "GUEST_PANICKED");
    g_assert_cmpstr(events.actions[0], ==, "run");
    cangyao_pvpanic_expect_event(qts, "GUEST_PANICKED", "run");
    memset(&events, 0, sizeof(events));

    qtest_writeb(qts, bar0, PVPANIC_CRASH_LOADED);
    cangyao_pvpanic_status_barrier(qts, NULL);
    g_assert_cmpuint(events.count, ==, 1);
    g_assert_cmpstr(events.names[0], ==, "GUEST_CRASHLOADED");
    g_assert_cmpstr(events.actions[0], ==, "run");
    cangyao_pvpanic_expect_event(qts, "GUEST_CRASHLOADED", "run");
    qtest_quit(qts);

    memset(&events, 0, sizeof(events));
    qts = cangyao_pvpanic_init(PVPANIC_EVENTS, &bar0, "pause");
    qtest_qmp_set_event_callback(qts, cangyao_pvpanic_event_cb, &events);
    cangyao_pvpanic_continue(qts);
    cangyao_pvpanic_status_barrier(qts, "running");
    memset(&events, 0, sizeof(events));
    qtest_writeb(qts, bar0, PVPANIC_PANICKED);
    cangyao_pvpanic_status_barrier(qts, "guest-panicked");
    g_assert_cmpuint(events.count, ==, 1);
    g_assert_cmpstr(events.names[0], ==, "GUEST_PANICKED");
    g_assert_cmpstr(events.actions[0], ==, "pause");
    cangyao_pvpanic_expect_event(qts, "GUEST_PANICKED", "pause");
    qtest_quit(qts);

    memset(&events, 0, sizeof(events));
    qts = cangyao_pvpanic_init(PVPANIC_PANICKED, &bar0, "none");
    qtest_qmp_set_event_callback(qts, cangyao_pvpanic_event_cb, &events);
    g_assert_cmphex(qtest_readb(qts, bar0), ==, PVPANIC_PANICKED);
    qtest_writeb(qts, bar0, PVPANIC_CRASH_LOADED);
    cangyao_pvpanic_status_barrier(qts, NULL);
    g_assert_cmpuint(events.count, ==, 1);
    g_assert_cmpstr(events.names[0], ==, "GUEST_CRASHLOADED");
    cangyao_pvpanic_expect_event(qts, "GUEST_CRASHLOADED", "run");
    qtest_quit(qts);

    memset(&events, 0, sizeof(events));
    qts = cangyao_pvpanic_init(PVPANIC_EVENTS, &bar0, "none");
    qtest_qmp_set_event_callback(qts, cangyao_pvpanic_event_cb, &events);
    qtest_writeb(qts, bar0, PVPANIC_SHUTDOWN);
    cangyao_pvpanic_status_barrier(qts, NULL);
    qtest_qmp_eventwait(qts, "GUEST_PVSHUTDOWN");
    qtest_qmp_eventwait(qts, "SHUTDOWN");
    g_assert_cmpuint(events.count, ==, 2);
    g_assert_cmpstr(events.names[0], ==, "GUEST_PVSHUTDOWN");
    g_assert_cmpstr(events.names[1], ==, "SHUTDOWN");
    g_assert_true(events.shutdown_guest);
    g_assert_cmpstr(events.shutdown_reason, ==, "guest-shutdown");
    qtest_quit(qts);
}

static void test_pcie_ecam(void)
{
    QTestState *qts;
    QDict *response;
    uint32_t val;
    const uint64_t edu_ecam = CANGYAO_PCIE_ECAM + 23 * 0x8000;
    const uint32_t edu_irq = 451;
    const uint32_t msi_id = 31;
    uint8_t msi_cap;
    uint16_t msi_flags;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                     "-device edu,bus=pcie.0,addr=0x17,id=edu0");
    g_assert_nonnull(qts);

    val = qtest_readl(qts, edu_ecam);
    g_assert_cmphex(val, ==, 0x11e81234);

    qtest_writel(qts, edu_ecam + PCI_BASE_ADDRESS_0, CANGYAO_PCIE_MMIO32);
    qtest_writew(qts, edu_ecam + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    g_assert_cmphex(qtest_readl(qts, edu_ecam + PCI_BASE_ADDRESS_0), ==,
                    CANGYAO_PCIE_MMIO32);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_MMIO32), ==, 0x010000ed);

    cangyao_aplic_configure_source(qts, edu_irq);
    qtest_writel(qts, CANGYAO_PCIE_MMIO32 + EDU_IRQ_RAISE, 1);
    cangyao_aplic_assert_pending(qts, edu_irq);
    qtest_writel(qts, CANGYAO_PCIE_MMIO32 + EDU_IRQ_LOWER, 1);
    qtest_writel(qts, CANGYAO_APLIC_S_BASE + APLIC_CLRIPNUM, edu_irq);

    msi_cap = cangyao_pci_find_capability(qts, edu_ecam, PCI_CAP_ID_MSI);
    g_assert_cmpuint(msi_cap, !=, 0);
    msi_flags = qtest_readw(qts, edu_ecam + msi_cap + PCI_MSI_FLAGS);
    g_assert_cmphex(msi_flags & PCI_MSI_FLAGS_64BIT, ==,
                    PCI_MSI_FLAGS_64BIT);
    qtest_writel(qts, edu_ecam + msi_cap + PCI_MSI_ADDRESS_LO,
                 CANGYAO_IMSIC_S_BASE);
    qtest_writel(qts, edu_ecam + msi_cap + PCI_MSI_ADDRESS_HI, 0);
    qtest_writew(qts, edu_ecam + msi_cap + PCI_MSI_DATA_64, msi_id);
    qtest_writew(qts, edu_ecam + msi_cap + PCI_MSI_FLAGS,
                 msi_flags | PCI_MSI_FLAGS_ENABLE);
    g_assert_cmphex(qtest_readw(qts, edu_ecam + msi_cap + PCI_MSI_FLAGS), ==,
                    msi_flags | PCI_MSI_FLAGS_ENABLE);
    g_assert_cmphex(qtest_readl(qts, edu_ecam + msi_cap + PCI_MSI_ADDRESS_LO),
                    ==, CANGYAO_IMSIC_S_BASE);
    g_assert_cmpuint(qtest_readw(qts, edu_ecam + msi_cap + PCI_MSI_DATA_64),
                     ==, msi_id);
    response = qtest_qmp(qts,
        "{ 'execute': 'trace-event-set-state',"
        "  'arguments': { 'name': 'memory_region_ops_write', 'enable': true } }");
    g_assert(qdict_haskey(response, "return"));
    qobject_unref(response);
    qtest_writel(qts, CANGYAO_PCIE_MMIO32 + EDU_IRQ_RAISE, 1);
    response = qtest_qmp(qts,
        "{ 'execute': 'trace-event-set-state',"
        "  'arguments': { 'name': 'memory_region_ops_write', 'enable': false } }");
    g_assert(qdict_haskey(response, "return"));
    qobject_unref(response);
    qtest_writel(qts, CANGYAO_PCIE_MMIO32 + EDU_IRQ_LOWER, 1);

    qtest_quit(qts);
}

static void test_p2_usb_xhci(void)
{
    QTestState *qts;
    g_autofree char *qtree = NULL;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=none,id=usbdisk,file=null-co://,format=raw "
                      "-device usb-storage,bus=usb-bus.2,drive=usbdisk,id=usb0");
    g_assert_nonnull(qts);

    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 0x8000), ==,
                    0x000d1b36);
    g_assert_cmphex(qtest_readl(qts, CANGYAO_PCIE_ECAM + 0x10000), ==,
                    0x000d1b36);

    qtree = qtest_hmp(qts, "info qtree");
    g_assert_nonnull(strstr(qtree, "dev: qemu-xhci"));
    g_assert_nonnull(strstr(qtree, "dev: usb-storage, id \"usb0\""));

    qtest_quit(qts);
}

static void test_otp_register(void)
{
    QTestState *qts;
    uint32_t val;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic");
    g_assert_nonnull(qts);

    /* Read OTP PDOUT register - should be accessible */
    val = qtest_readl(qts, CANGYAO_OTP_BASE + OTP_PDOUT);
    (void)val;

    qtest_quit(qts);
}

static void test_p2_usb_xhci_cmd_evt(void)
{
    QTestState *qts;
    QDict *response;
    uint64_t ecam0 = CANGYAO_PCIE_ECAM + 0x8000;
    uint64_t ecam1 = CANGYAO_PCIE_ECAM + 0x10000;
    uint64_t mmio0, mmio1;
    uint32_t val, bar0;
    uint16_t msix0_flags, msix1_flags;
    uint8_t msix0_cap, msix1_cap;

    const uint64_t dcbaa_pa   = 0x90000000ULL;
    const uint64_t cmdring_pa = 0x90010000ULL;
    const uint64_t erst_pa    = 0x90020000ULL;
    const uint64_t evtring_pa = 0x90030000ULL;
    const int EVTRING_SIZE = 64;

    qts = qtest_initf("-machine cangyao-rv64 -S -nographic "
                      "-drive if=none,id=usbdisk,file=null-co://,format=raw "
                      "-device usb-storage,bus=usb-bus.2,drive=usbdisk,id=usb0");
    g_assert_nonnull(qts);

    g_assert_cmphex(qtest_readl(qts, ecam0), ==, 0x000d1b36);
    g_assert_cmphex(qtest_readl(qts, ecam1), ==, 0x000d1b36);

    qtest_writel(qts, ecam0 + PCI_BASE_ADDRESS_0 + 4, 0x0000000b);
    qtest_writel(qts, ecam0 + PCI_BASE_ADDRESS_0, 0x00000000);
    qtest_writew(qts, ecam0 + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    bar0 = qtest_readl(qts, ecam0 + PCI_BASE_ADDRESS_0);
    mmio0 = ((uint64_t)qtest_readl(qts, ecam0 + PCI_BASE_ADDRESS_0 + 4) << 32)
            | (bar0 & ~0x0FULL);

    qtest_writel(qts, ecam1 + PCI_BASE_ADDRESS_0 + 4, 0x0000000b);
    qtest_writel(qts, ecam1 + PCI_BASE_ADDRESS_0, 0x00100000);
    qtest_writew(qts, ecam1 + PCI_COMMAND,
                 PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
    bar0 = qtest_readl(qts, ecam1 + PCI_BASE_ADDRESS_0);
    mmio1 = ((uint64_t)qtest_readl(qts, ecam1 + PCI_BASE_ADDRESS_0 + 4) << 32)
            | (bar0 & ~0x0FULL);

    val = qtest_readl(qts, mmio0 + XHCI_CAPLENGTH);
    g_assert_cmphex(val & 0xff, ==, 0x40);

    val = qtest_readl(qts, mmio0 + XHCI_HCSPARAMS1);
    g_assert_cmpuint(val & 0xff, ==, 64);
    g_assert_cmpuint((val >> 8) & 0xff, ==, 16);
    g_assert_cmpuint(val >> 24, >=, 1);

    val = qtest_readl(qts, mmio0 + XHCI_HCCPARAMS);
    g_assert_cmphex(val & 1, ==, 1);

    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_DBOFF), ==, 0x2000);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_RTSOFF), ==, 0x1000);

    val = qtest_readl(qts, mmio1 + XHCI_CAPLENGTH);
    g_assert_cmphex(val & 0xff, ==, 0x40);
    g_assert_cmphex(qtest_readl(qts, mmio1 + XHCI_DBOFF), ==, 0x2000);
    g_assert_cmphex(qtest_readl(qts, mmio1 + XHCI_RTSOFF), ==, 0x1000);

    msix0_cap = cangyao_pci_find_capability(qts, ecam0, PCI_CAP_ID_MSIX);
    g_assert_cmpuint(msix0_cap, !=, 0);
    msix0_flags = qtest_readw(qts, ecam0 + msix0_cap + PCI_MSIX_FLAGS);
    g_assert_cmphex(msix0_flags & PCI_MSIX_FLAGS_TABLE_SIZE_MASK, ==, 15);
    val = qtest_readl(qts, ecam0 + msix0_cap + PCI_MSIX_TABLE);
    g_assert_cmphex(val, ==, 0x3000);
    val = qtest_readl(qts, ecam0 + msix0_cap + PCI_MSIX_PBA);
    g_assert_cmphex(val, ==, 0x3800);

    msix1_cap = cangyao_pci_find_capability(qts, ecam1, PCI_CAP_ID_MSIX);
    g_assert_cmpuint(msix1_cap, !=, 0);
    msix1_flags = qtest_readw(qts, ecam1 + msix1_cap + PCI_MSIX_FLAGS);
    g_assert_cmphex(msix1_flags & PCI_MSIX_FLAGS_TABLE_SIZE_MASK, ==, 15);

    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_USBCMD) & XHCI_USBCMD_RS,
                    ==, 0);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_USBSTS) & XHCI_USBSTS_HCH,
                    ==, 1);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_PAGESIZE), ==, 1);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_IMAN(0)), ==, 0);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_ERSTSZ(0)), ==, 0);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_PORTSC(0)) & 1, ==, 0);

    qtest_memset(qts, dcbaa_pa, 0, 512);
    qtest_memset(qts, cmdring_pa, 0, 32);
    qtest_writel(qts, cmdring_pa + 12,
                 (XHCI_CR_ENABLE_SLOT << XHCI_TRB_TYPE_SHIFT) | XHCI_TRB_C);
    qtest_writel(qts, cmdring_pa + 16, cmdring_pa & 0xffffffff);
    qtest_writel(qts, cmdring_pa + 20, cmdring_pa >> 32);
    qtest_writel(qts, cmdring_pa + 28,
                 (XHCI_TR_LINK << XHCI_TRB_TYPE_SHIFT) | XHCI_TRB_LK_TC |
                 XHCI_TRB_C);
    qtest_memset(qts, evtring_pa, 0, EVTRING_SIZE * 16);

    qtest_writel(qts, erst_pa, evtring_pa & 0xffffffff);
    qtest_writel(qts, erst_pa + 4, evtring_pa >> 32);
    qtest_writel(qts, erst_pa + 8, EVTRING_SIZE);
    qtest_writel(qts, erst_pa + 12, 0);

    qtest_writel(qts, mmio0 + XHCI_DCBAAP_LO, dcbaa_pa & 0xFFFFFFFF);
    qtest_writel(qts, mmio0 + XHCI_DCBAAP_HI, dcbaa_pa >> 32);

    qtest_writel(qts, mmio0 + XHCI_ERSTSZ(0), 1);
    qtest_writel(qts, mmio0 + XHCI_ERSTBA_LO(0), erst_pa & 0xFFFFFFFF);
    qtest_writel(qts, mmio0 + XHCI_ERSTBA_HI(0), erst_pa >> 32);
    qtest_writel(qts, mmio0 + XHCI_ERDP_LO(0), evtring_pa & 0xFFFFFFFF);
    qtest_writel(qts, mmio0 + XHCI_ERDP_HI(0), evtring_pa >> 32);

    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_USBSTS) & (1 << 12), ==,
                    0);

    qtest_writel(qts, mmio0 + 0x3000 + PCI_MSIX_ENTRY_ADDR_LO,
                 CANGYAO_IMSIC_S_BASE);
    qtest_writel(qts, mmio0 + 0x3000 + PCI_MSIX_ENTRY_ADDR_HI, 0);
    qtest_writel(qts, mmio0 + 0x3000 + PCI_MSIX_ENTRY_DATA, 31);
    qtest_writel(qts, mmio0 + 0x3000 + PCI_MSIX_ENTRY_VECTOR_CTRL, 0);
    qtest_writew(qts, ecam0 + msix0_cap + PCI_MSIX_FLAGS,
                 msix0_flags | PCI_MSIX_FLAGS_ENABLE);
    g_assert_cmphex(qtest_readw(qts, ecam0 + msix0_cap + PCI_MSIX_FLAGS), ==,
                    msix0_flags | PCI_MSIX_FLAGS_ENABLE);

    qtest_writel(qts, mmio0 + XHCI_IMAN(0), XHCI_IMAN_IE);

    qtest_writel(qts, mmio0 + XHCI_CRCR_LO,
                 (cmdring_pa & 0xFFFFFFC0) | XHCI_CRCR_RCS);
    qtest_writel(qts, mmio0 + XHCI_CRCR_HI, cmdring_pa >> 32);

    qtest_writel(qts, mmio0 + XHCI_USBCMD,
                 qtest_readl(qts, mmio0 + XHCI_USBCMD)
                 | XHCI_USBCMD_RS | XHCI_USBCMD_INTE);

    for (int i = 0; i < 1000; i++) {
        val = qtest_readl(qts, mmio0 + XHCI_USBSTS);
        if (!(val & XHCI_USBSTS_HCH)) {
            break;
        }
        qtest_clock_step(qts, 1000);
    }
    val = qtest_readl(qts, mmio0 + XHCI_USBSTS);
    g_assert_cmphex(val & XHCI_USBSTS_HCH, ==, 0);

    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_CRCR_LO) & XHCI_CRCR_CRR,
                    ==, 0);

    response = qtest_qmp(qts,
        "{ 'execute': 'trace-event-set-state',"
        "  'arguments': { 'name': 'memory_region_ops_write', 'enable': true } }");
    g_assert(qdict_haskey(response, "return"));
    qobject_unref(response);
    qtest_writel(qts, mmio0 + XHCI_DOORBELL, 0);
    response = qtest_qmp(qts,
        "{ 'execute': 'trace-event-set-state',"
        "  'arguments': { 'name': 'memory_region_ops_write', 'enable': false } }");
    g_assert(qdict_haskey(response, "return"));
    qobject_unref(response);

    val = qtest_readl(qts, mmio0 + XHCI_USBSTS);
    g_assert_cmphex(val & XHCI_USBSTS_EINT, ==, XHCI_USBSTS_EINT);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_IMAN(0)) & XHCI_IMAN_IE,
                    ==, XHCI_IMAN_IE);
    g_assert_cmphex(qtest_readl(qts, mmio0 + XHCI_ERDP_LO(0)) & XHCI_ERDP_EHB,
                    ==, XHCI_ERDP_EHB);
    g_assert_cmphex(qtest_readl(qts, evtring_pa + 8) >> XHCI_EVENT_CC_SHIFT,
                    ==, 1);
    val = qtest_readl(qts, evtring_pa + 12);
    g_assert_cmphex((val >> XHCI_TRB_TYPE_SHIFT) & 0x3f, ==,
                    XHCI_ER_COMMAND_COMPLETE);
    g_assert_cmphex(val & XHCI_TRB_C, ==, XHCI_TRB_C);
    g_assert_cmphex(val >> 24, ==, 1);

    qtest_quit(qts);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);

    if (qtest_has_machine("cangyao-rv64")) {
        qtest_add_func("/machine/cangyao-rv64/create",
                       test_machine_create);
        qtest_add_func("/machine/cangyao-rv64/default_2g_ram_banks_and_padding",
                       test_machine_default_2g_ram_banks_and_padding);
        qtest_add_func("/machine/cangyao-rv64/rejects_usb_off",
                       test_machine_rejects_usb_off);
        qtest_add_func("/machine/cangyao-rv64/cpu_selection_contract",
                       test_machine_cpu_selection_contract);
        qtest_add_func("/machine/cangyao-rv64/dt_compatible_override",
                       test_machine_dt_compatible_override);
        qtest_add_func("/machine/cangyao-rv64/machine_version_contract",
                       test_machine_version_contract);
        qtest_add_func("/machine/cangyao-rv64/p0_topology",
                       test_p0_topology);
        qtest_add_func("/machine/cangyao-rv64/application_harts_reset_to_rom",
                       test_application_harts_reset_to_rom);
        qtest_add_func("/machine/cangyao-rv64/p5_management_topology_sram",
                       test_p5_management_topology_sram);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p5_management_firmware_size/0",
                            GUINT_TO_POINTER(0),
                            test_p5_management_firmware_size);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p5_management_firmware_size/1",
                            GUINT_TO_POINTER(1),
                            test_p5_management_firmware_size);
        qtest_add_data_func("/machine/cangyao-rv64/"
                           "p5_management_firmware_size/16384",
                           GUINT_TO_POINTER(16384),
                           test_p5_management_firmware_size);
        qtest_add_data_func("/machine/cangyao-rv64/"
                           "p5_management_firmware_size/16385",
                           GUINT_TO_POINTER(16385),
                           test_p5_management_firmware_size);
        qtest_add_func("/machine/cangyao-rv64/p5_management_pmu_boot_reset",
                       test_p5_management_pmu_boot_reset);
        qtest_add_func("/machine/cangyao-rv64/p5_management_nondefault_entry",
                       test_p5_management_nondefault_entry);
        qtest_add_func("/machine/cangyao-rv64/p5_management_reset_storm",
                       test_p5_management_reset_storm);
        qtest_add_func("/machine/cangyao-rv64/p5_management_migration_recovery",
                       test_p5_management_migration_recovery);
        qtest_add_func("/machine/cangyao-rv64/p5_management_ddr_mailbox",
                       test_p5_management_ddr_mailbox);
        qtest_add_func("/machine/cangyao-rv64/p5_management_npu_failure_recovery",
                       test_p5_management_npu_failure_recovery);
        qtest_add_func("/machine/cangyao-rv64/uart0_aplic_source",
                       test_uart0_aplic_source);
        qtest_add_func("/machine/cangyao-rv64/p1_aplic_delegation_mask",
                       test_p1_aplic_delegation_mask);
        qtest_add_func("/machine/cangyao-rv64/p1_aplic_pending_migration",
                       test_p1_aplic_pending_migration);
        qtest_add_func("/machine/cangyao-rv64/aia_imsic_pending_migration",
                       test_aia_imsic_pending_migration);
        qtest_add_func("/machine/cangyao-rv64/p1_instance_registers",
                       test_p1_instance_registers);
        qtest_add_func("/machine/cangyao-rv64/p1_uart_timer_aplic_sources",
                       test_p1_uart_timer_aplic_sources);
        qtest_add_func("/machine/cangyao-rv64/p1_spi_wdt_aplic_sources",
                       test_p1_spi_wdt_aplic_sources);
        qtest_add_func("/machine/cangyao-rv64/p1_gpio_aplic_sources",
                       test_p1_gpio_aplic_sources);
        qtest_add_func("/machine/cangyao-rv64/gpio_all_pin_irqs_reset",
                       test_gpio_all_pin_irqs_reset);
        qtest_add_data_func("/machine/cangyao-rv64/gpio_pin_zero_reset",
                           "cangyao-rv64", test_gpio_pin_zero_reset);
        qtest_add_data_func("/machine/cangyao-rv64/gpio_pin_zero_reset_legacy",
                           "cangyao-rv64-1.2", test_gpio_pin_zero_reset);
        qtest_add_func("/machine/cangyao-rv64/gpio_pending_migration",
                       test_gpio_pending_migration);
        qtest_add_func("/machine/cangyao-rv64/gpio_pending_migration_legacy",
                       test_gpio_pending_migration_legacy);
        qtest_add_func("/machine/cangyao-rv64/gpio_nonzero_pin_migration_legacy",
                       test_gpio_nonzero_pin_migration_legacy);
        qtest_add_func("/machine/cangyao-rv64/gpio_cleared_pending_migration",
                       test_gpio_cleared_pending_migration);
        qtest_add_func("/machine/cangyao-rv64/p1_controller_system_reset",
                       test_p1_controller_system_reset);
        qtest_add_func("/machine/cangyao-rv64/msip_mtip",
                       test_msip_mtip);
        qtest_add_func("/machine/cangyao-rv64/mmio_readable",
                       test_mmio_readable);
        qtest_add_func("/machine/cangyao-rv64/uart0_reg",
                       test_uart0_register);
        qtest_add_func("/machine/cangyao-rv64/bootrom_uart_byte_access",
                       test_bootrom_uart_byte_access);
        qtest_add_func("/machine/cangyao-rv64/bootrom_ddr_gate_reset",
                       test_bootrom_ddr_gate_reset);
        qtest_add_func("/machine/cangyao-rv64/bootrom_migration_blocked",
                       test_bootrom_migration_blocked);
        qtest_add_func("/machine/cangyao-rv64/uart1_reg",
                       test_uart1_register);
        qtest_add_func("/machine/cangyao-rv64/i2c0_reg",
                       test_i2c0_register);
        qtest_add_func("/machine/cangyao-rv64/i2c1_reg",
                       test_i2c1_register);
        qtest_add_func("/machine/cangyao-rv64/spi0_reg",
                       test_spi0_register);
        qtest_add_func("/machine/cangyao-rv64/spi5_reg",
                       test_spi5_register);
        qtest_add_func("/machine/cangyao-rv64/wdt0_reg",
                       test_wdt0_register);
        qtest_add_func("/machine/cangyao-rv64/gpio0_reg",
                       test_gpio0_register);
        qtest_add_func("/machine/cangyao-rv64/gpio0_rising_edge",
                       test_gpio0_rising_edge);
        qtest_add_func("/machine/cangyao-rv64/timer0_reg",
                       test_timer0_register);
        qtest_add_func("/machine/cangyao-rv64/pwm0_reg",
                       test_pwm0_register);
        qtest_add_func("/machine/cangyao-rv64/adc0_reg",
                       test_adc0_register);
        qtest_add_func("/machine/cangyao-rv64/tsadc_reg",
                       test_tsadc_register);
        qtest_add_func("/machine/cangyao-rv64/rtc_load_and_id",
                       test_rtc_load_and_id);
        qtest_add_func("/machine/cangyao-rv64/dma0_reg",
                       test_dma0_register);
        qtest_add_func("/machine/cangyao-rv64/dma0_event",
                       test_dma0_event);
        qtest_add_func("/machine/cangyao-rv64/p2_fabric_instances",
                       test_p2_fabric_instances);
        qtest_add_func("/machine/cangyao-rv64/p2_dma_transfer_and_abort",
                       test_p2_dma_transfer_and_abort);
        qtest_add_func("/machine/cangyao-rv64/p2_dwc2_instances",
                       test_p2_dwc2_instances);
        qtest_add_func("/machine/cangyao-rv64/p2_dwc2_irq_overlap",
                       test_p2_dwc2_irq_overlap);
        qtest_add_func("/machine/cangyao-rv64/p2_dwc2_global_irq_enable",
                       test_p2_dwc2_global_irq_enable);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_dwc2_host_irq_mask_enable",
                            GUINT_TO_POINTER(0),
                            test_p2_dwc2_host_irq_mask);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_dwc2_host_irq_mask_disable",
                            GUINT_TO_POINTER(1),
                            test_p2_dwc2_host_irq_mask);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p2_dwc2_host_irq_level_and_same_mask",
                       test_p2_dwc2_host_irq_level_and_same_mask);
        qtest_add_func("/machine/cangyao-rv64/p2_rk3588_count_parity",
                       test_p2_rk3588_count_parity);
        qtest_add_func("/machine/cangyao-rv64/p2_gem_loopback_dma",
                       test_p2_gem_loopback_dma);
        qtest_add_func("/machine/cangyao-rv64/p2_gem_external_backend",
                       test_p2_gem_external_backend);
        qtest_add_func("/machine/cangyao-rv64/p2_virtio_crypto",
                       test_p2_virtio_crypto);
        qtest_add_func("/machine/cangyao-rv64/p2_pcie_topology",
                       test_p2_pcie_topology);
        qtest_add_func("/machine/cangyao-rv64/p2_pcie_iommu_off",
                       test_p2_pcie_iommu_off);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_root_port",
                       test_p3_pcie_root_port);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_root_port_hotplug_bus",
                       test_p3_pcie_root_port_hotplug_bus);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_root_port_aer_injection",
                       test_p3_pcie_root_port_aer_injection);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pcie_e1000e_nonfatal_aer_injection",
                       test_p3_pcie_e1000e_nonfatal_aer_injection);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pcie_e1000e_fatal_aer_injection",
                       test_p3_pcie_e1000e_fatal_aer_injection);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pcie_root_port_dpc_fatal_containment",
                       test_p3_pcie_root_port_dpc_fatal_containment);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pcie_root_port_dpc_dma_irq_containment",
                       test_p3_pcie_root_port_dpc_dma_irq_containment);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pcie_root_port_surprise_down",
                       test_p3_pcie_root_port_surprise_down);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pcie_root_port_dpc_migration",
                       test_p3_pcie_root_port_dpc_migration);
        qtest_add_func("/machine/cangyao-rv64/p3_ioh3420",
                       test_p3_ioh3420);
        qtest_add_func("/machine/cangyao-rv64/p3_pci_bridge",
                       test_p3_pci_bridge);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_pci_bridge",
                       test_p3_pcie_pci_bridge);
        qtest_add_func("/machine/cangyao-rv64/p3_x3130_switch",
                       test_p3_x3130_switch);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_bridges_all",
                       test_p3_pcie_bridges_all);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_bridge_downstream_device",
                       test_p3_pcie_bridge_downstream_device);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_nested_bridge_graph",
                       test_p3_pcie_nested_bridge_graph);
        qtest_add_func("/machine/cangyao-rv64/p3_nec_xhci",
                       test_p3_nec_xhci);
        qtest_add_func("/machine/cangyao-rv64/p3_e1000",
                       test_p3_e1000);
        qtest_add_func("/machine/cangyao-rv64/p3_nvme",
                       test_p3_nvme);
        qtest_add_func("/machine/cangyao-rv64/p3_lsi_scsi",
                       test_p3_lsi_scsi);
        qtest_add_func("/machine/cangyao-rv64/p3_virtio_blk_pci",
                       test_p3_virtio_blk_pci);
        qtest_add_func("/machine/cangyao-rv64/p3_virtio_net_pci",
                       test_p3_virtio_net_pci);
        qtest_add_func("/machine/cangyao-rv64/p3_vga",
                       test_p3_vga);
        qtest_add_func("/machine/cangyao-rv64/p3_i2c_ddc",
                       test_p3_i2c_ddc);
        qtest_add_func("/machine/cangyao-rv64/p3_spi_nor",
                       test_p3_spi_nor);
        qtest_add_func("/machine/cangyao-rv64/p3_spi_nor_attachment",
                       test_p3_spi_nor_attachment);
        qtest_add_func("/machine/cangyao-rv64/p3_nvme_deep",
                       test_p3_nvme_deep);
        qtest_add_func("/machine/cangyao-rv64/p3_virtio_blk_deep",
                       test_p3_virtio_blk_deep);
        qtest_add_func("/machine/cangyao-rv64/p3_virtio_net_deep",
                       test_p3_virtio_net_deep);
        qtest_add_func("/machine/cangyao-rv64/p3_e1000_deep",
                       test_p3_e1000_deep);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_root_port_intx_metadata",
                       test_p3_pcie_root_port_intx_metadata);
        qtest_add_func("/machine/cangyao-rv64/p3_nec_xhci_deep",
                       test_p3_nec_xhci_deep);
        qtest_add_func("/machine/cangyao-rv64/p3_pcie_endpoints",
                       test_p3_pcie_endpoints);
        qtest_add_func("/machine/cangyao-rv64/p3_spi_nor_batch",
                       test_p3_spi_nor_batch);
        qtest_add_func("/machine/cangyao-rv64/p3_spi_nor_jedec_readback",
                       test_p3_spi_nor_jedec_readback);
        qtest_add_func("/machine/cangyao-rv64/p3_spi_nor_jedec_absent",
                       test_p3_spi_nor_jedec_absent);
        qtest_add_func("/machine/cangyao-rv64/p3_virtio_batch",
                       test_p3_virtio_batch);
        qtest_add_func("/machine/cangyao-rv64/p3_runtime_admission",
                       test_p3_runtime_admission);
        qtest_add_func("/machine/cangyao-rv64/p3_ivshmem_server_lifecycle",
                       test_p3_ivshmem_server_lifecycle);
        qtest_add_func("/machine/cangyao-rv64/p3_runtime_admission_cleanup_failure",
                       test_p3_runtime_admission_cleanup_reports_failure);
        qtest_add_func("/machine/cangyao-rv64/p2_board_backends",
                       test_p2_board_backends);
        qtest_add_func("/machine/cangyao-rv64/p2_sdhci_data_irq",
                       test_p2_sdhci_data_irq);
        qtest_add_func("/machine/cangyao-rv64/p2_emmc_migration",
                       test_p2_emmc_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd24_migration/issued",
                            GUINT_TO_POINTER(0),
                            test_p2_emmc_cmd24_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd24_migration/partial",
                            GUINT_TO_POINTER(256),
                            test_p2_emmc_cmd24_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd24_migration/complete",
                            GUINT_TO_POINTER(512),
                            test_p2_emmc_cmd24_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd24_legacy_migration/issued",
                            GUINT_TO_POINTER(0),
                            test_p2_emmc_cmd24_legacy_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd24_legacy_migration/partial",
                            GUINT_TO_POINTER(256),
                            test_p2_emmc_cmd24_legacy_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_idle_new_to_v2_migration",
                            GUINT_TO_POINTER(0),
                            test_p2_emmc_idle_legacy_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_idle_v2_to_new_migration",
                            GUINT_TO_POINTER(1),
                            test_p2_emmc_idle_legacy_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd18_v2_to_new_migration",
                            GUINT_TO_POINTER(18),
                            test_p2_emmc_legacy_multiblock_migration);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_cmd25_v2_to_new_migration",
                            GUINT_TO_POINTER(25),
                            test_p2_emmc_legacy_multiblock_migration);
        qtest_add_data_func("/machine/cangyao-rv64/p2_emmc_backend_error/write",
                            GUINT_TO_POINTER(0), test_p2_emmc_backend_error);
        qtest_add_data_func("/machine/cangyao-rv64/p2_emmc_backend_error/read",
                            GUINT_TO_POINTER(1), test_p2_emmc_backend_error);
        qtest_add_data_func("/machine/cangyao-rv64/"
                            "p2_emmc_backend_error/sd_count",
                            GUINT_TO_POINTER(2),
                            test_p2_emmc_backend_error);
        qtest_add_func("/machine/cangyao-rv64/p2_emmc_rejects_gp_partitions",
                       test_p2_emmc_rejects_gp_partitions);
        qtest_add_func("/machine/cangyao-rv64/sdhci0_reg",
                       test_sdhci0_register);
        qtest_add_func("/machine/cangyao-rv64/ahci_reg",
                       test_ahci_register);
        qtest_add_func("/machine/cangyao-rv64/p2_ahci_disk",
                       test_p2_ahci_disk);
        qtest_add_func("/machine/cangyao-rv64/gem0_reg",
                       test_gem0_register);
        qtest_add_func("/machine/cangyao-rv64/pcie_ecam",
                       test_pcie_ecam);
        qtest_add_func("/machine/cangyao-rv64/"
                       "p3_pvpanic_pci_guest_crash_notification",
                       test_p3_pvpanic_pci_guest_crash_notification);
        qtest_add_func("/machine/cangyao-rv64/p2_usb_xhci",
                       test_p2_usb_xhci);
        qtest_add_func("/machine/cangyao-rv64/p2_usb_xhci_cmd_evt",
                       test_p2_usb_xhci_cmd_evt);
        qtest_add_func("/machine/cangyao-rv64/otp_reg",
                       test_otp_register);
}

    return g_test_run();
}
