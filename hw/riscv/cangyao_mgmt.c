/*
 * Cangyao RV32 management domain
 *
 * Copyright (c) 2026 Cangyao Project
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include "qemu/osdep.h"
#include "qapi/error.h"
#include "qemu/log.h"
#include "qemu/module.h"
#include "hw/core/qdev-properties.h"
#include "hw/core/loader.h"
#include "hw/riscv/cangyao_mgmt.h"
#include "migration/vmstate.h"
#include "system/cpus.h"
#include "system/reset.h"
#include "target/riscv/cpu.h"

typedef enum CangyaoMgmtCpuWorkKind {
    CANGYAO_MGMT_CPU_START,
    CANGYAO_MGMT_CPU_RESET,
    CANGYAO_MGMT_CPU_FAULT,
} CangyaoMgmtCpuWorkKind;

static const char * const cangyao_mgmt_domain_names[] = {
    "pmu",
    "ddr",
    "npu",
};

static uint32_t cangyao_mgmt_slot_base(unsigned int domain)
{
    return CANGYAO_MGMT_SRAM_BASE + domain * CANGYAO_MGMT_FW_SLOT_SIZE;
}

static void cangyao_mgmt_update_mailbox_irqs(CangyaoMgmtState *s,
                                              unsigned int domain)
{
    qemu_set_irq(s->cpu_software_irq[domain],
                 s->mailbox_status[domain] &
                 CANGYAO_MGMT_MBOX_REQUEST_PENDING);
    qemu_set_irq(s->application_irq[domain],
                 s->mailbox_status[domain] &
                 CANGYAO_MGMT_MBOX_RESPONSE_VALID);
}

static void cangyao_mgmt_clear_mailbox(CangyaoMgmtState *s,
                                        unsigned int domain)
{
    s->request[domain] = 0;
    s->argument0[domain] = 0;
    s->argument1[domain] = 0;
    s->response[domain] = 0;
    s->mailbox_status[domain] = 0;
    cangyao_mgmt_update_mailbox_irqs(s, domain);
}

static void cangyao_mgmt_schedule_cpu(CangyaoMgmtState *s,
                                       unsigned int domain,
                                       CangyaoMgmtCpuWorkKind kind);

static void cangyao_mgmt_cpu_work(CPUState *cs, run_on_cpu_data data)
{
    CangyaoMgmtControlRegion *region = data.host_ptr;
    CangyaoMgmtState *s = region->owner;
    unsigned int domain = region->domain;
    CangyaoMgmtCpuWorkKind kind;
    uint32_t loaded = s->status[domain] & CANGYAO_MGMT_STATUS_FW_LOADED;

    s->work_queued[domain] = false;
    if (!s->pending_valid[domain]) {
        return;
    }
    kind = s->pending_kind[domain];
    s->pending_valid[domain] = false;
    cpu_reset(cs);
    if (kind == CANGYAO_MGMT_CPU_START) {
        cpu_set_pc(cs, s->entry[domain]);
        cs->halted = 0;
        s->status[domain] = loaded | CANGYAO_MGMT_STATUS_RUNNING;
    } else {
        cs->halted = 1;
        s->status[domain] = loaded | CANGYAO_MGMT_STATUS_RESET_HELD;
        if (kind == CANGYAO_MGMT_CPU_FAULT) {
            s->status[domain] |= CANGYAO_MGMT_STATUS_FAULT;
        }
    }
}

static void cangyao_mgmt_schedule_cpu(CangyaoMgmtState *s,
                                       unsigned int domain,
                                       CangyaoMgmtCpuWorkKind kind)
{
    s->pending_kind[domain] = kind;
    s->pending_valid[domain] = true;
    if (s->work_queued[domain]) {
        return;
    }
    s->work_queued[domain] = true;
    async_run_on_cpu(s->cpus[domain], cangyao_mgmt_cpu_work,
                     RUN_ON_CPU_HOST_PTR(&s->control_region[domain]));
}

static void cangyao_mgmt_start(CangyaoMgmtState *s, unsigned int domain,
                                bool recovery)
{
    uint32_t loaded = s->status[domain] & CANGYAO_MGMT_STATUS_FW_LOADED;

    if (!loaded) {
        s->fault[domain] = 1;
        s->reset_cause[domain] = CANGYAO_MGMT_RESET_FAULT;
        s->status[domain] = CANGYAO_MGMT_STATUS_RESET_HELD |
                            CANGYAO_MGMT_STATUS_FAULT;
        return;
    }
    if (!(s->status[domain] & CANGYAO_MGMT_STATUS_RESET_HELD) &&
        !recovery) {
        return;
    }

    cangyao_mgmt_clear_mailbox(s, domain);
    s->fault[domain] = 0;
    s->boot_status[domain] = 0;
    if (recovery) {
        s->recovery_count[domain]++;
        s->reset_cause[domain] = CANGYAO_MGMT_RESET_RECOVERY;
    }
    s->status[domain] = loaded | CANGYAO_MGMT_STATUS_STARTING;
    cangyao_mgmt_schedule_cpu(s, domain, CANGYAO_MGMT_CPU_START);
}

static void cangyao_mgmt_reset_cpu(CangyaoMgmtState *s,
                                    unsigned int domain)
{
    uint32_t loaded = s->status[domain] & CANGYAO_MGMT_STATUS_FW_LOADED;

    cangyao_mgmt_clear_mailbox(s, domain);
    s->fault[domain] = 0;
    s->boot_status[domain] = 0;
    s->reset_cause[domain] = CANGYAO_MGMT_RESET_SOFTWARE;
    s->status[domain] = loaded | CANGYAO_MGMT_STATUS_RESET_HELD;
    cangyao_mgmt_schedule_cpu(s, domain, CANGYAO_MGMT_CPU_RESET);
}

static void cangyao_mgmt_inject_fault(CangyaoMgmtState *s,
                                       unsigned int domain,
                                       uint32_t fault)
{
    uint32_t loaded = s->status[domain] & CANGYAO_MGMT_STATUS_FW_LOADED;

    cangyao_mgmt_clear_mailbox(s, domain);
    s->fault[domain] = fault;
    s->boot_status[domain] = 0;
    s->reset_cause[domain] = CANGYAO_MGMT_RESET_FAULT;
    s->status[domain] = loaded | CANGYAO_MGMT_STATUS_RESET_HELD |
                        CANGYAO_MGMT_STATUS_FAULT;
    cangyao_mgmt_schedule_cpu(s, domain, CANGYAO_MGMT_CPU_FAULT);
}

static uint64_t cangyao_mgmt_control_read(void *opaque, hwaddr offset,
                                           unsigned int size)
{
    CangyaoMgmtControlRegion *region = opaque;
    CangyaoMgmtState *s = region->owner;
    unsigned int domain = region->domain;

    switch (offset) {
    case CANGYAO_MGMT_REG_DOMAIN_ID:
        return domain;
    case CANGYAO_MGMT_REG_CONTROL:
        return 0;
    case CANGYAO_MGMT_REG_STATUS:
        return s->status[domain];
    case CANGYAO_MGMT_REG_ENTRY:
        return s->entry[domain];
    case CANGYAO_MGMT_REG_FAULT:
        return s->fault[domain];
    case CANGYAO_MGMT_REG_RECOVERY_COUNT:
        return s->recovery_count[domain];
    case CANGYAO_MGMT_REG_BOOT_STATUS:
        return s->boot_status[domain];
    case CANGYAO_MGMT_REG_FW_SIZE:
        return s->firmware_size[domain];
    case CANGYAO_MGMT_REG_RESET_CAUSE:
        return s->reset_cause[domain];
    default:
        qemu_log_mask(LOG_GUEST_ERROR,
                      "%s: invalid control read at 0x%" HWADDR_PRIx "\n",
                      TYPE_CANGYAO_MGMT, offset);
        return 0;
    }
}

static void cangyao_mgmt_control_write(void *opaque, hwaddr offset,
                                        uint64_t value, unsigned int size)
{
    CangyaoMgmtControlRegion *region = opaque;
    CangyaoMgmtState *s = region->owner;
    unsigned int domain = region->domain;
    uint32_t control = value;
    uint32_t slot_base = cangyao_mgmt_slot_base(domain);

    switch (offset) {
    case CANGYAO_MGMT_REG_CONTROL:
        if (control & CANGYAO_MGMT_CONTROL_RESET) {
            cangyao_mgmt_reset_cpu(s, domain);
        } else if (control & CANGYAO_MGMT_CONTROL_RECOVER) {
            if (s->status[domain] & CANGYAO_MGMT_STATUS_FAULT) {
                cangyao_mgmt_start(s, domain, true);
            }
        } else if (control & CANGYAO_MGMT_CONTROL_START) {
            cangyao_mgmt_start(s, domain, false);
        }
        break;
    case CANGYAO_MGMT_REG_ENTRY:
        if (!(s->status[domain] & CANGYAO_MGMT_STATUS_RESET_HELD)) {
            break;
        }
        if ((value & 3) || value < slot_base ||
            value >= slot_base + CANGYAO_MGMT_FW_SLOT_SIZE) {
            qemu_log_mask(LOG_GUEST_ERROR,
                          "%s: invalid %s entry 0x%" PRIx64 "\n",
                          TYPE_CANGYAO_MGMT,
                          cangyao_mgmt_domain_names[domain], value);
            break;
        }
        s->entry[domain] = value;
        break;
    case CANGYAO_MGMT_REG_FAULT:
        if (value) {
            cangyao_mgmt_inject_fault(s, domain, value);
        }
        break;
    case CANGYAO_MGMT_REG_BOOT_STATUS:
        s->boot_status[domain] = value;
        if (value == CANGYAO_MGMT_BOOT_OK &&
            (s->status[domain] & CANGYAO_MGMT_STATUS_RUNNING)) {
            s->status[domain] |= CANGYAO_MGMT_STATUS_BOOTED;
        } else {
            s->status[domain] &= ~CANGYAO_MGMT_STATUS_BOOTED;
        }
        break;
    case CANGYAO_MGMT_REG_DOMAIN_ID:
    case CANGYAO_MGMT_REG_STATUS:
    case CANGYAO_MGMT_REG_RECOVERY_COUNT:
    case CANGYAO_MGMT_REG_FW_SIZE:
    case CANGYAO_MGMT_REG_RESET_CAUSE:
        break;
    default:
        qemu_log_mask(LOG_GUEST_ERROR,
                      "%s: invalid control write at 0x%" HWADDR_PRIx "\n",
                      TYPE_CANGYAO_MGMT, offset);
        break;
    }
}

static uint64_t cangyao_mgmt_mailbox_read(void *opaque, hwaddr offset,
                                           unsigned int size)
{
    CangyaoMgmtState *s = opaque;
    unsigned int domain = offset / CANGYAO_MGMT_MAILBOX_STRIDE;
    hwaddr reg = offset % CANGYAO_MGMT_MAILBOX_STRIDE;

    if (domain >= CANGYAO_MGMT_NUM_DOMAINS) {
        return 0;
    }
    switch (reg) {
    case CANGYAO_MGMT_MBOX_REQUEST:
        return s->request[domain];
    case CANGYAO_MGMT_MBOX_ARG0:
        return s->argument0[domain];
    case CANGYAO_MGMT_MBOX_ARG1:
        return s->argument1[domain];
    case CANGYAO_MGMT_MBOX_DOORBELL:
        return !!(s->mailbox_status[domain] &
                  CANGYAO_MGMT_MBOX_REQUEST_PENDING);
    case CANGYAO_MGMT_MBOX_RESPONSE:
        return s->response[domain];
    case CANGYAO_MGMT_MBOX_STATUS:
        return s->mailbox_status[domain];
    case CANGYAO_MGMT_MBOX_ACK:
        return 0;
    default:
        qemu_log_mask(LOG_GUEST_ERROR,
                      "%s: invalid mailbox read at 0x%" HWADDR_PRIx "\n",
                      TYPE_CANGYAO_MGMT, offset);
        return 0;
    }
}

static void cangyao_mgmt_mailbox_write(void *opaque, hwaddr offset,
                                        uint64_t value, unsigned int size)
{
    CangyaoMgmtState *s = opaque;
    unsigned int domain = offset / CANGYAO_MGMT_MAILBOX_STRIDE;
    hwaddr reg = offset % CANGYAO_MGMT_MAILBOX_STRIDE;

    if (domain >= CANGYAO_MGMT_NUM_DOMAINS) {
        return;
    }
    switch (reg) {
    case CANGYAO_MGMT_MBOX_REQUEST:
        s->request[domain] = value;
        break;
    case CANGYAO_MGMT_MBOX_ARG0:
        s->argument0[domain] = value;
        break;
    case CANGYAO_MGMT_MBOX_ARG1:
        s->argument1[domain] = value;
        break;
    case CANGYAO_MGMT_MBOX_DOORBELL:
        if (value & 1) {
            s->mailbox_status[domain] |=
                CANGYAO_MGMT_MBOX_REQUEST_PENDING;
            cangyao_mgmt_update_mailbox_irqs(s, domain);
        }
        break;
    case CANGYAO_MGMT_MBOX_RESPONSE:
        s->response[domain] = value;
        s->mailbox_status[domain] |=
            CANGYAO_MGMT_MBOX_RESPONSE_VALID;
        cangyao_mgmt_update_mailbox_irqs(s, domain);
        break;
    case CANGYAO_MGMT_MBOX_ACK:
        if (value & CANGYAO_MGMT_MBOX_ACK_REQUEST) {
            s->mailbox_status[domain] &=
                ~CANGYAO_MGMT_MBOX_REQUEST_PENDING;
        }
        if (value & CANGYAO_MGMT_MBOX_ACK_RESPONSE) {
            s->mailbox_status[domain] &=
                ~CANGYAO_MGMT_MBOX_RESPONSE_VALID;
        }
        cangyao_mgmt_update_mailbox_irqs(s, domain);
        break;
    case CANGYAO_MGMT_MBOX_STATUS:
        break;
    default:
        qemu_log_mask(LOG_GUEST_ERROR,
                      "%s: invalid mailbox write at 0x%" HWADDR_PRIx "\n",
                      TYPE_CANGYAO_MGMT, offset);
        break;
    }
}

static const MemoryRegionOps cangyao_mgmt_control_ops = {
    .read = cangyao_mgmt_control_read,
    .write = cangyao_mgmt_control_write,
    .endianness = DEVICE_LITTLE_ENDIAN,
    .valid = {
        .min_access_size = 4,
        .max_access_size = 4,
    },
};

static const MemoryRegionOps cangyao_mgmt_mailbox_ops = {
    .read = cangyao_mgmt_mailbox_read,
    .write = cangyao_mgmt_mailbox_write,
    .endianness = DEVICE_LITTLE_ENDIAN,
    .valid = {
        .min_access_size = 4,
        .max_access_size = 4,
    },
};

static void cangyao_mgmt_cpu_reset(void *opaque)
{
    cpu_reset(CPU(opaque));
}

static bool cangyao_mgmt_load_firmware(CangyaoMgmtState *s,
                                        unsigned int domain, Error **errp)
{
    g_autofree uint8_t *image = NULL;
    uint8_t *sram;
    ssize_t size;

    if (!s->firmware[domain]) {
        return true;
    }

    image = g_malloc(CANGYAO_MGMT_FW_SLOT_SIZE + 1);
    size = load_image_size(s->firmware[domain], image,
                           CANGYAO_MGMT_FW_SLOT_SIZE + 1);
    if (size < 0) {
        error_setg(errp, "cannot load %s management firmware '%s'",
                   cangyao_mgmt_domain_names[domain], s->firmware[domain]);
        return false;
    }
    if (size == 0 || size > CANGYAO_MGMT_FW_SLOT_SIZE) {
        error_setg(errp, "%s management firmware '%s' must be between "
                   "1 and %u bytes", cangyao_mgmt_domain_names[domain],
                   s->firmware[domain], CANGYAO_MGMT_FW_SLOT_SIZE);
        return false;
    }
    sram = memory_region_get_ram_ptr(&s->sram);
    memcpy(sram + domain * CANGYAO_MGMT_FW_SLOT_SIZE, image, size);
    s->firmware_size[domain] = size;
    s->status[domain] |= CANGYAO_MGMT_STATUS_FW_LOADED;
    return true;
}

static void cangyao_mgmt_realize(DeviceState *dev, Error **errp)
{
    CangyaoMgmtState *s = CANGYAO_MGMT(dev);
    unsigned int domain;

    for (domain = 0; domain < CANGYAO_MGMT_NUM_DOMAINS; domain++) {
        RISCVCPU *cpu = RISCV_CPU(object_new(TYPE_RISCV_CPU_RV32I));
        Object *cpu_obj = OBJECT(cpu);

        object_property_add_child(OBJECT(s), cangyao_mgmt_domain_names[domain],
                                  cpu_obj);
        object_property_set_bool(cpu_obj, "start-powered-off", true,
                                 &error_abort);
        object_property_set_uint(cpu_obj, "resetvec",
                                 cangyao_mgmt_slot_base(domain),
                                 &error_abort);
        cpu->env.mhartid = CANGYAO_MGMT_HARTID_BASE + domain;
        cpu->satp_modes.map = 1U << VM_1_10_MBARE;
        cpu->satp_modes.init = 1U << VM_1_10_MBARE;
        if (!qdev_realize(DEVICE(cpu), NULL, errp)) {
            object_unref(cpu_obj);
            return;
        }
        s->cpus[domain] = CPU(cpu);
        s->cpu_software_irq[domain] =
            qdev_get_gpio_in(DEVICE(cpu), IRQ_M_SOFT);
        qemu_register_reset(cangyao_mgmt_cpu_reset, cpu);
        object_unref(cpu_obj);

        s->entry[domain] = cangyao_mgmt_slot_base(domain);
        s->status[domain] = CANGYAO_MGMT_STATUS_RESET_HELD;
        s->reset_cause[domain] = CANGYAO_MGMT_RESET_POWER_ON;
        if (!cangyao_mgmt_load_firmware(s, domain, errp)) {
            return;
        }
    }
}

static void cangyao_mgmt_reset_hold(Object *obj, ResetType type)
{
    CangyaoMgmtState *s = CANGYAO_MGMT(obj);
    unsigned int domain;

    for (domain = 0; domain < CANGYAO_MGMT_NUM_DOMAINS; domain++) {
        uint32_t loaded = s->firmware_size[domain] ?
                          CANGYAO_MGMT_STATUS_FW_LOADED : 0;

        s->pending_valid[domain] = false;
        s->status[domain] = loaded | CANGYAO_MGMT_STATUS_RESET_HELD;
        s->entry[domain] = cangyao_mgmt_slot_base(domain);
        s->fault[domain] = 0;
        s->recovery_count[domain] = 0;
        s->boot_status[domain] = 0;
        s->reset_cause[domain] = CANGYAO_MGMT_RESET_POWER_ON;
        cangyao_mgmt_clear_mailbox(s, domain);
    }
}

static int cangyao_mgmt_post_load(void *opaque, int version_id)
{
    CangyaoMgmtState *s = opaque;
    unsigned int domain;

    for (domain = 0; domain < CANGYAO_MGMT_NUM_DOMAINS; domain++) {
        cangyao_mgmt_update_mailbox_irqs(s, domain);
        if (s->pending_valid[domain]) {
            CangyaoMgmtCpuWorkKind kind = s->pending_kind[domain];

            s->pending_valid[domain] = false;
            s->work_queued[domain] = false;
            cangyao_mgmt_schedule_cpu(s, domain, kind);
        }
    }
    return 0;
}

static const VMStateDescription vmstate_cangyao_mgmt = {
    .name = TYPE_CANGYAO_MGMT,
    .version_id = 2,
    .minimum_version_id = 1,
    .post_load = cangyao_mgmt_post_load,
    .fields = (const VMStateField[]) {
        VMSTATE_UINT32_ARRAY(status, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(entry, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(fault, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(recovery_count, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(boot_status, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(firmware_size, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(reset_cause, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(request, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(argument0, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(argument1, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(response, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_UINT32_ARRAY(mailbox_status, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS),
        VMSTATE_BOOL_ARRAY_V(pending_valid, CangyaoMgmtState,
                             CANGYAO_MGMT_NUM_DOMAINS, 2),
        VMSTATE_UINT32_ARRAY_V(pending_kind, CangyaoMgmtState,
                               CANGYAO_MGMT_NUM_DOMAINS, 2),
        VMSTATE_END_OF_LIST()
    },
};

static const Property cangyao_mgmt_properties[] = {
    DEFINE_PROP_STRING("pmu-firmware", CangyaoMgmtState,
                       firmware[CANGYAO_MGMT_PMU]),
    DEFINE_PROP_STRING("ddr-firmware", CangyaoMgmtState,
                       firmware[CANGYAO_MGMT_DDR]),
    DEFINE_PROP_STRING("npu-firmware", CangyaoMgmtState,
                       firmware[CANGYAO_MGMT_NPU]),
};

static void cangyao_mgmt_instance_init(Object *obj)
{
    CangyaoMgmtState *s = CANGYAO_MGMT(obj);
    SysBusDevice *sbd = SYS_BUS_DEVICE(obj);
    unsigned int domain;

    memory_region_init_ram(&s->sram, obj, "cangyao.mgmt.sram",
                           CANGYAO_MGMT_SRAM_SIZE, &error_abort);
    sysbus_init_mmio(sbd, &s->sram);

    for (domain = 0; domain < CANGYAO_MGMT_NUM_DOMAINS; domain++) {
        char *name = g_strdup_printf("cangyao.mgmt.%s-control",
                                     cangyao_mgmt_domain_names[domain]);

        s->control_region[domain].owner = s;
        s->control_region[domain].domain = domain;
        memory_region_init_io(&s->control[domain], obj,
                              &cangyao_mgmt_control_ops,
                              &s->control_region[domain], name,
                              CANGYAO_MGMT_CTRL_SIZE);
        sysbus_init_mmio(sbd, &s->control[domain]);
        sysbus_init_irq(sbd, &s->application_irq[domain]);
        g_free(name);
    }

    memory_region_init_io(&s->mailbox, obj, &cangyao_mgmt_mailbox_ops, s,
                          "cangyao.mgmt.mailbox",
                          CANGYAO_MGMT_MAILBOX_SIZE);
    sysbus_init_mmio(sbd, &s->mailbox);
}

static void cangyao_mgmt_class_init(ObjectClass *klass, const void *data)
{
    DeviceClass *dc = DEVICE_CLASS(klass);
    ResettableClass *rc = RESETTABLE_CLASS(klass);

    dc->realize = cangyao_mgmt_realize;
    dc->user_creatable = false;
    dc->vmsd = &vmstate_cangyao_mgmt;
    device_class_set_props(dc, cangyao_mgmt_properties);
    rc->phases.hold = cangyao_mgmt_reset_hold;
}

static const TypeInfo cangyao_mgmt_type_info = {
    .name = TYPE_CANGYAO_MGMT,
    .parent = TYPE_SYS_BUS_DEVICE,
    .instance_size = sizeof(CangyaoMgmtState),
    .instance_init = cangyao_mgmt_instance_init,
    .class_init = cangyao_mgmt_class_init,
};

static void cangyao_mgmt_register_types(void)
{
    type_register_static(&cangyao_mgmt_type_info);
}
type_init(cangyao_mgmt_register_types)
