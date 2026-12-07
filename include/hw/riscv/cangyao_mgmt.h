/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * Cangyao RV32 management domain
 *
 * Copyright (c) 2026 Cangyao Project
 */

#ifndef HW_RISCV_CANGYAO_MGMT_H
#define HW_RISCV_CANGYAO_MGMT_H

#include <stdbool.h>
#include <stdint.h>

#include "hw/core/cpu.h"
#include "hw/core/sysbus.h"
#include "hw/core/irq.h"

#define TYPE_CANGYAO_MGMT "cangyao-mgmt"
OBJECT_DECLARE_SIMPLE_TYPE(CangyaoMgmtState, CANGYAO_MGMT)

#define CANGYAO_MGMT_NUM_DOMAINS 3
#define CANGYAO_MGMT_SRAM_SIZE 0x10000
#define CANGYAO_MGMT_FW_SLOT_SIZE 0x4000
#define CANGYAO_MGMT_CTRL_SIZE 0x10000
#define CANGYAO_MGMT_MAILBOX_SIZE 0x10000
#define CANGYAO_MGMT_MAILBOX_STRIDE 0x1000
#define CANGYAO_MGMT_HARTID_BASE 0x100
#define CANGYAO_MGMT_SRAM_BASE 0xff200000ULL
#define CANGYAO_MGMT_PMU_CTRL_BASE 0xff210000ULL
#define CANGYAO_MGMT_DDR_CTRL_BASE 0xff220000ULL
#define CANGYAO_MGMT_NPU_CTRL_BASE 0xff230000ULL
#define CANGYAO_MGMT_MAILBOX_BASE 0xff240000ULL

enum CangyaoMgmtDomain {
    CANGYAO_MGMT_PMU = 0,
    CANGYAO_MGMT_DDR,
    CANGYAO_MGMT_NPU,
};

enum CangyaoMgmtControlRegister {
    CANGYAO_MGMT_REG_DOMAIN_ID = 0x00,
    CANGYAO_MGMT_REG_CONTROL = 0x04,
    CANGYAO_MGMT_REG_STATUS = 0x08,
    CANGYAO_MGMT_REG_ENTRY = 0x0c,
    CANGYAO_MGMT_REG_FAULT = 0x10,
    CANGYAO_MGMT_REG_RECOVERY_COUNT = 0x14,
    CANGYAO_MGMT_REG_BOOT_STATUS = 0x18,
    CANGYAO_MGMT_REG_FW_SIZE = 0x1c,
    CANGYAO_MGMT_REG_RESET_CAUSE = 0x20,
};

#define CANGYAO_MGMT_CONTROL_START (1U << 0)
#define CANGYAO_MGMT_CONTROL_RESET (1U << 1)
#define CANGYAO_MGMT_CONTROL_RECOVER (1U << 2)

#define CANGYAO_MGMT_STATUS_RESET_HELD (1U << 0)
#define CANGYAO_MGMT_STATUS_RUNNING (1U << 1)
#define CANGYAO_MGMT_STATUS_FW_LOADED (1U << 2)
#define CANGYAO_MGMT_STATUS_FAULT (1U << 3)
#define CANGYAO_MGMT_STATUS_BOOTED (1U << 4)
#define CANGYAO_MGMT_STATUS_STARTING (1U << 5)

#define CANGYAO_MGMT_BOOT_OK 0xb0070001

enum CangyaoMgmtResetCause {
    CANGYAO_MGMT_RESET_POWER_ON = 1,
    CANGYAO_MGMT_RESET_SOFTWARE = 2,
    CANGYAO_MGMT_RESET_FAULT = 3,
    CANGYAO_MGMT_RESET_RECOVERY = 4,
};

enum CangyaoMgmtMailboxRegister {
    CANGYAO_MGMT_MBOX_REQUEST = 0x00,
    CANGYAO_MGMT_MBOX_ARG0 = 0x04,
    CANGYAO_MGMT_MBOX_ARG1 = 0x08,
    CANGYAO_MGMT_MBOX_DOORBELL = 0x0c,
    CANGYAO_MGMT_MBOX_RESPONSE = 0x10,
    CANGYAO_MGMT_MBOX_STATUS = 0x14,
    CANGYAO_MGMT_MBOX_ACK = 0x18,
};

#define CANGYAO_MGMT_MBOX_REQUEST_PENDING (1U << 0)
#define CANGYAO_MGMT_MBOX_RESPONSE_VALID (1U << 1)
#define CANGYAO_MGMT_MBOX_ACK_REQUEST (1U << 0)
#define CANGYAO_MGMT_MBOX_ACK_RESPONSE (1U << 1)

typedef struct CangyaoMgmtControlRegion {
    CangyaoMgmtState *owner;
    uint32_t domain;
} CangyaoMgmtControlRegion;

struct CangyaoMgmtState {
    SysBusDevice parent_obj;

    CPUState *cpus[CANGYAO_MGMT_NUM_DOMAINS];
    bool work_queued[CANGYAO_MGMT_NUM_DOMAINS];
    bool pending_valid[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t pending_kind[CANGYAO_MGMT_NUM_DOMAINS];
    qemu_irq cpu_software_irq[CANGYAO_MGMT_NUM_DOMAINS];
    qemu_irq application_irq[CANGYAO_MGMT_NUM_DOMAINS];
    MemoryRegion sram;
    MemoryRegion control[CANGYAO_MGMT_NUM_DOMAINS];
    MemoryRegion mailbox;
    CangyaoMgmtControlRegion control_region[CANGYAO_MGMT_NUM_DOMAINS];

    char *firmware[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t status[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t entry[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t fault[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t recovery_count[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t boot_status[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t firmware_size[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t reset_cause[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t request[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t argument0[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t argument1[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t response[CANGYAO_MGMT_NUM_DOMAINS];
    uint32_t mailbox_status[CANGYAO_MGMT_NUM_DOMAINS];
};

#endif
