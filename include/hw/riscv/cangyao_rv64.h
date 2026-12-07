/* SPDX-License-Identifier: BSD-2-Clause */
/*
 * QEMU RISC-V SoC compatible with the Cangyao-RV64
 *
 * Copyright (c) 2025 Cangyao Project
 *
 */

#ifndef HW_CANGYAO_RV64_H
#define HW_CANGYAO_RV64_H

#include "hw/core/boards.h"
#include "hw/core/irq.h"
#include "hw/riscv/riscv_hart.h"
#include "qapi/error.h"

#define CANGYAO_RV64_NUM_CPUS 8
#define CANGYAO_RV64_CLUSTER0_HARTS 4
#define CANGYAO_RV64_CLUSTER1_HARTS 4

#define CANGYAO_RV64_NUM_UART 10
#define CANGYAO_RV64_NUM_I2C 9
#define CANGYAO_RV64_NUM_SPI 6
#define CANGYAO_RV64_NUM_WDT 5
#define CANGYAO_RV64_NUM_TIMERS 30
#define CANGYAO_RV64_NUM_GPIO 5
#define CANGYAO_RV64_NUM_PWM 16
#define CANGYAO_RV64_NUM_DMA 3
#define CANGYAO_RV64_NUM_GEM 2
#define CANGYAO_RV64_NUM_AHCI 3
#define CANGYAO_RV64_NUM_PCIE_ROOT_PORTS 5
#define CANGYAO_RV64_GPIO_PINS 32
#define CANGYAO_RV64_DMA_NUM_EVENTS 5
#define CANGYAO_RV64_DMA_IRQ_GROUP_SIZE \
    (CANGYAO_RV64_DMA_NUM_EVENTS + 1)

#define CANGYAO_RV64_RAM_LOW_SIZE 0x6b000000ULL
#define CANGYAO_RV64_RAM_HIGH_BASE 0x100000000ULL
#define CANGYAO_RV64_BOOTROM_SRAM_BASE 0x08000000ULL
#define CANGYAO_RV64_BOOTROM_SRAM_SIZE 0x00040000ULL
#define CANGYAO_RV64_DDR_GATE_BASE 0x08040000ULL
#define CANGYAO_RV64_DDR_GATE_SIZE 0x1000ULL
#define CANGYAO_RV64_DDR_GATE_ID 0x43414e47U
#define CANGYAO_RV64_DDR_GATE_INIT 0x434e5941U

typedef struct CangyaoGPIOIRQState {
    qemu_irq parent_irq;
    DeviceState *gpio;
    uint32_t pending;
} CangyaoGPIOIRQState;

typedef struct CangyaoRv64SoCState {
    DeviceState parent_obj;
    RISCVHartArrayState cluster0;
    RISCVHartArrayState cluster1;
    DeviceState *irqchip;
    DeviceState *irqchip_s;
    DeviceState *management;
    CangyaoGPIOIRQState gpio_irqs[CANGYAO_RV64_NUM_GPIO];
    bool gpio_per_pin;
    MemoryRegion rom;
    MemoryRegion boot_sram;
    bool iommu;
    bool migration_safe;
    bool emmc;
    bool bootrom_mode;
    bool pca9552;
    bool management_domain;
    const char *management_firmware[3];
    const char *audiodev;
} CangyaoRv64SoCState;

#define TYPE_CANGYAO_RV64_SOC "cangyao.rv64.soc"
DECLARE_INSTANCE_CHECKER(CangyaoRv64SoCState, CANGYAO_RV64_SOC,
                         TYPE_CANGYAO_RV64_SOC)

typedef struct CangyaoRv64State {
    MachineState parent_obj;
    CangyaoRv64SoCState soc;
    Notifier machine_done;
    int fdt_size;
    bool iommu;
    bool migration_safe;
    bool emmc;
    bool ddr_ready;
    char *bootrom_file;
    Error *bootrom_migration_blocker;
    MemoryRegion ddr_gate;
    MemoryRegion ram_low;
    MemoryRegion ram_high;
    char *management_firmware[3];
} CangyaoRv64State;

typedef struct CangyaoRv64MachineClass {
    MachineClass parent_class;
    bool gpio_per_pin;
    bool ram_banked;
    bool pca9552;
    bool management_domain;
} CangyaoRv64MachineClass;

#define TYPE_CANGYAO_RV64_MACHINE MACHINE_TYPE_NAME("cangyao-rv64")
#define TYPE_CANGYAO_RV64_MACHINE_V1_0 \
    MACHINE_VER_TYPE_NAME("cangyao-rv64", 1, 0)
#define TYPE_CANGYAO_RV64_MACHINE_V1_1 \
    MACHINE_VER_TYPE_NAME("cangyao-rv64", 1, 1)
#define TYPE_CANGYAO_RV64_MACHINE_V1_2 \
    MACHINE_VER_TYPE_NAME("cangyao-rv64", 1, 2)
#define TYPE_CANGYAO_RV64_MACHINE_V1_3 \
    MACHINE_VER_TYPE_NAME("cangyao-rv64", 1, 3)
OBJECT_DECLARE_TYPE(CangyaoRv64State, CangyaoRv64MachineClass,
                    CANGYAO_RV64_MACHINE)

enum {
    CANGYAO_RV64_ROM = 0,
    CANGYAO_RV64_ACLINT,
    CANGYAO_RV64_IMSIC_M,
    CANGYAO_RV64_IMSIC_S,
    CANGYAO_RV64_APLIC_M,
    CANGYAO_RV64_APLIC_S,
    CANGYAO_RV64_UART0,
    CANGYAO_RV64_UART1_9,
    CANGYAO_RV64_I2C0,
    CANGYAO_RV64_I2C1_5,
    CANGYAO_RV64_I2C6_8,
    CANGYAO_RV64_SPI0_4,
    CANGYAO_RV64_SPI5,
    CANGYAO_RV64_WDT,
    CANGYAO_RV64_TIMER,
    CANGYAO_RV64_GPIO0,
    CANGYAO_RV64_GPIO1_4,
    CANGYAO_RV64_PWM0_3,
    CANGYAO_RV64_PWM4_15,
    CANGYAO_RV64_TSADC,
    CANGYAO_RV64_ADC,
    CANGYAO_RV64_RTC,
    CANGYAO_RV64_USB0,
    CANGYAO_RV64_USB1,
    CANGYAO_RV64_OTP,
    CANGYAO_RV64_DMA0,
    CANGYAO_RV64_DMA1,
    CANGYAO_RV64_DMA2,
    CANGYAO_RV64_SDHCI0,
    CANGYAO_RV64_SDHCI1,
    CANGYAO_RV64_SDHCI2,
    CANGYAO_RV64_AHCI0,
    CANGYAO_RV64_AHCI1,
    CANGYAO_RV64_AHCI2,
    CANGYAO_RV64_GEM0,
    CANGYAO_RV64_GEM1,
    CANGYAO_RV64_PCIE_ECAM,
    CANGYAO_RV64_PCIE_MMIO32,
    CANGYAO_RV64_PCIE_MMIO,
    CANGYAO_RV64_PCIE_PIO,
    CANGYAO_RV64_SIFIVE_TEST,
    CANGYAO_RV64_MGMT_SRAM,
    CANGYAO_RV64_MGMT_PMU_CTRL,
    CANGYAO_RV64_MGMT_DDR_CTRL,
    CANGYAO_RV64_MGMT_NPU_CTRL,
    CANGYAO_RV64_MGMT_MAILBOX,
    CANGYAO_RV64_RAM,
    CANGYAO_RV64_MEMMAP_MAX,
};

enum {
    CANGYAO_RV64_UART0_IRQ = 156,
    CANGYAO_RV64_I2C0_IRQ = 157,
    CANGYAO_RV64_PWM0_IRQ = 158,
    CANGYAO_RV64_TIMER0_IRQ = 338,
    CANGYAO_RV64_I2C1_IRQ = 333,
    CANGYAO_RV64_I2C2_IRQ = 334,
    CANGYAO_RV64_I2C3_IRQ = 335,
    CANGYAO_RV64_I2C4_IRQ = 336,
    CANGYAO_RV64_I2C5_IRQ = 337,
    CANGYAO_RV64_WDT_IRQ = 368,
    CANGYAO_RV64_I2C6_IRQ = 408,
    CANGYAO_RV64_I2C7_IRQ = 409,
    CANGYAO_RV64_I2C8_IRQ = 410,
    CANGYAO_RV64_SPI0_IRQ = 373,
    CANGYAO_RV64_SPI5_IRQ = 378,
    CANGYAO_RV64_UART1_IRQ = 379,
    CANGYAO_RV64_GPIO0_IRQ = 403,
    CANGYAO_RV64_GPIO1_IRQ = 404,
    CANGYAO_RV64_GPIO2_IRQ = 405,
    CANGYAO_RV64_GPIO3_IRQ = 406,
    CANGYAO_RV64_GPIO4_IRQ = 407,
    CANGYAO_RV64_GPIO_EXT_IRQ = 512,
    CANGYAO_RV64_ADC_IRQ = 401,
    CANGYAO_RV64_TSADC_IRQ = 402,
    CANGYAO_RV64_RTC_IRQ = 424,
    CANGYAO_RV64_MGMT_IRQ = 425,
    CANGYAO_RV64_USB0_IRQ = 96,
    CANGYAO_RV64_USB1_IRQ = 97,
    CANGYAO_RV64_OTP_IRQ = 411,
    CANGYAO_RV64_DMA0_ABORT_IRQ = 50,
    CANGYAO_RV64_DMA0_EVENT_IRQ = 51,
    CANGYAO_RV64_DMA1_ABORT_IRQ = 56,
    CANGYAO_RV64_DMA1_EVENT_IRQ = 57,
    CANGYAO_RV64_DMA2_ABORT_IRQ = 62,
    CANGYAO_RV64_DMA2_EVENT_IRQ = 63,
    CANGYAO_RV64_GEM0_IRQ = 300,
    CANGYAO_RV64_GEM1_IRQ = 301,
    CANGYAO_RV64_AHCI0_IRQ = 302,
    CANGYAO_RV64_AHCI1_IRQ = 303,
    CANGYAO_RV64_AHCI2_IRQ = 304,
    CANGYAO_RV64_SDHCI0_IRQ = 305,
    CANGYAO_RV64_SDHCI1_IRQ = 306,
    CANGYAO_RV64_SDHCI2_IRQ = 307,
    CANGYAO_RV64_PCIE_IRQ = 448,
};

#define CANGYAO_RV64_TIMEBASE_FREQ 10000000
#define CANGYAO_RV64_IMSIC_NUM_IDS 255
#define CANGYAO_RV64_IMSIC_GUEST_BITS 3
#define CANGYAO_RV64_APLIC_NUM_SOURCES 672

#endif
