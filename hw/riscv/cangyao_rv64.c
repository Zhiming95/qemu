/*
 * QEMU RISC-V SoC compatible with the Cangyao-RV64
 *
 * Copyright (c) 2025 Cangyao Project
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include "qemu/osdep.h"
#include <stdlib.h>
#include "qapi/error.h"
#include "system/address-spaces.h"
#include "hw/core/boards.h"
#include "hw/core/loader.h"
#include "hw/char/serial-mm.h"
#include "hw/intc/riscv_aclint.h"
#include "hw/intc/riscv_aplic.h"
#include "hw/intc/riscv_imsic.h"
#include "hw/misc/sifive_test.h"
#include "hw/misc/sifive_u_otp.h"
#include "hw/misc/unimp.h"
#include "hw/watchdog/cmsdk-apb-watchdog.h"
#include "hw/gpio/sifive_gpio.h"
#include "hw/timer/cmsdk-apb-timer.h"
#include "hw/timer/sifive_pwm.h"
#include "hw/adc/stm32f2xx_adc.h"
#include "hw/i2c/imx_i2c.h"
#include "hw/nvram/eeprom_at24c.h"
#include "hw/gpio/pca9552.h"
#include "hw/rtc/pl031.h"
#include "hw/sensor/tmp105.h"
#include "hw/ssi/pl022.h"
#include "hw/ssi/ssi.h"
#include "hw/pci-host/gpex.h"
#include "hw/sd/sdhci.h"
#include "hw/ide/ahci-sysbus.h"
#include "hw/net/cadence_gem.h"
#include "hw/usb/hcd-dwc2.h"
#include "hw/core/qdev-properties.h"
#include "hw/core/qdev-clock.h"
#include "hw/riscv/boot.h"
#include "hw/riscv/cangyao_mgmt.h"
#include "hw/riscv/cangyao_rv64.h"
#include "hw/riscv/riscv_hart.h"
#include "net/net.h"
#include "net/can_emu.h"
#include "system/blockdev.h"
#include "system/block-backend-io.h"
#include "system/memory.h"
#include "system/reset.h"
#include "migration/blocker.h"
#include "system/system.h"
#include "system/device_tree.h"
#include "qemu/error-report.h"
#include "qemu/cutils.h"
#include "qemu/units.h"
#include "qemu/audio.h"
#include "qom/object_interfaces.h"
#include "target/riscv/cpu-qom.h"

static const MemMapEntry cangyao_rv64_memmap[CANGYAO_RV64_MEMMAP_MAX] = {
    [CANGYAO_RV64_ROM] =         {        0x0ULL,   0x4000 },
    [CANGYAO_RV64_ACLINT] =      { 0x02000000ULL,  0x10000 },
    [CANGYAO_RV64_IMSIC_M] =     { 0x0c000000ULL,  0x80000 },
    [CANGYAO_RV64_IMSIC_S] =     { 0x0c080000ULL,  0x80000 },
    [CANGYAO_RV64_APLIC_M] =     { 0x0d000000ULL,  0x80000 },
    [CANGYAO_RV64_APLIC_S] =     { 0x0d080000ULL,  0x80000 },
    [CANGYAO_RV64_UART0] =       { 0xfd890000ULL,   0x1000 },
    [CANGYAO_RV64_UART1_9] =     { 0xfeb40000ULL,   0x9000 },
    [CANGYAO_RV64_I2C0] =        { 0xfd880000ULL,   0x1000 },
    [CANGYAO_RV64_I2C1_5] =      { 0xfea90000ULL,   0x5000 },
    [CANGYAO_RV64_I2C6_8] =      { 0xfec80000ULL,   0x3000 },
    [CANGYAO_RV64_SPI0_4] =      { 0xfeb00000ULL,   0x4000 },
    [CANGYAO_RV64_SPI5] =        { 0xfecc1000ULL,   0x1000 },
    [CANGYAO_RV64_WDT] =         { 0xfeb05000ULL,   0x5000 },
    [CANGYAO_RV64_TIMER] =       { 0xfeae0000ULL, 0x1e000 },
    [CANGYAO_RV64_GPIO0] =       { 0xfd8a0000ULL,   0x1000 },
    [CANGYAO_RV64_GPIO1_4] =     { 0xfec20000ULL,   0x4000 },
    [CANGYAO_RV64_PWM0_3] =      { 0xfd8b0000ULL,   0x4000 },
    [CANGYAO_RV64_PWM4_15] =     { 0xfebd0000ULL,   0xc000 },
    [CANGYAO_RV64_TSADC] =       { 0xfec00000ULL,   0x1000 },
    [CANGYAO_RV64_ADC] =         { 0xfec10000ULL,   0x1000 },
    [CANGYAO_RV64_RTC] =         { 0xff000000ULL,   0x1000 },
    [CANGYAO_RV64_USB0] =        { 0xfc000000ULL,  0x11000 },
    [CANGYAO_RV64_USB1] =        { 0xfc400000ULL,  0x11000 },
    [CANGYAO_RV64_OTP] =         { 0xfecc0000ULL,   0x1000 },
    /*
     * The PL330 model only decodes PL330_IOMEM_SIZE (0x1000) and places the
     * PrimeCell ID registers at 0xfe0, so the advertised window must be 4 KiB
     * for amba_read_periphid() to find them at window_end - 0x20.
     */
    [CANGYAO_RV64_DMA0] =        { 0xfea10000ULL,   0x1000 },
    [CANGYAO_RV64_DMA1] =        { 0xfea30000ULL,   0x1000 },
    [CANGYAO_RV64_DMA2] =        { 0xfed10000ULL,   0x1000 },
    [CANGYAO_RV64_SDHCI0] =      { 0xfe2b0000ULL,   0x1000 },
    [CANGYAO_RV64_SDHCI1] =      { 0xfe2c0000ULL,   0x1000 },
    [CANGYAO_RV64_SDHCI2] =      { 0xfe2d0000ULL,   0x1000 },
    [CANGYAO_RV64_AHCI0] =       { 0xfe210000ULL,  0x10000 },
    [CANGYAO_RV64_AHCI1] =       { 0xfe220000ULL,  0x10000 },
    [CANGYAO_RV64_AHCI2] =       { 0xfe230000ULL,  0x10000 },
    [CANGYAO_RV64_GEM0] =        { 0xfe1b0000ULL,   0x4000 },
    [CANGYAO_RV64_GEM1] =        { 0xfe1c0000ULL,   0x4000 },
    [CANGYAO_RV64_PCIE_ECAM] =   { 0x0a40000000ULL, 0x10000000 },
    [CANGYAO_RV64_PCIE_MMIO32] = { 0x80000000ULL,  0x10000000 },
    [CANGYAO_RV64_PCIE_MMIO] =   { 0x0b00000000ULL, 0x100000000ULL },
    [CANGYAO_RV64_PCIE_PIO] =    { 0x0c00000000ULL, 0x10000 },
    [CANGYAO_RV64_SIFIVE_TEST] = { 0xff800000ULL,   0x1000 },
    [CANGYAO_RV64_MGMT_SRAM] =   { CANGYAO_MGMT_SRAM_BASE,
                                    CANGYAO_MGMT_SRAM_SIZE },
    [CANGYAO_RV64_MGMT_PMU_CTRL] = { CANGYAO_MGMT_PMU_CTRL_BASE,
                                      CANGYAO_MGMT_CTRL_SIZE },
    [CANGYAO_RV64_MGMT_DDR_CTRL] = { CANGYAO_MGMT_DDR_CTRL_BASE,
                                      CANGYAO_MGMT_CTRL_SIZE },
    [CANGYAO_RV64_MGMT_NPU_CTRL] = { CANGYAO_MGMT_NPU_CTRL_BASE,
                                      CANGYAO_MGMT_CTRL_SIZE },
    [CANGYAO_RV64_MGMT_MAILBOX] = { CANGYAO_MGMT_MAILBOX_BASE,
                                     CANGYAO_MGMT_MAILBOX_SIZE },
    [CANGYAO_RV64_RAM] =         { 0x90000000ULL,   0x0 },
};

static GlobalProperty cangyao_rv64_1_2_compat[] = {
    { "vhost-user-blk", "num-queues", "8" },
};

static void cangyao_rv64_attach_pvt(DeviceState *i2c_controller,
                                    unsigned int index)
{
    I2CBus *bus = IMX_I2C(i2c_controller)->bus;
    I2CSlave *sensor = i2c_slave_create_simple(bus, TYPE_TMP105, 0x48);

    object_property_set_int(OBJECT(sensor), "temperature",
                            25000 + index * 1000, &error_abort);
}

static bool cangyao_rv64_has_error(Error **errp)
{
    return errp && *errp;
}

static bool cangyao_rv64_create_virtio_crypto(PCIBus *bus,
                                               unsigned int slot,
                                               const char *backend_name,
                                               Error **errp)
{
    PCIDevice *crypto;
    Object *backend;
    Object *vdev;

    crypto = pci_new(PCI_DEVFN(slot, 0), "virtio-crypto-pci");
    backend = object_new("cryptodev-backend-builtin");
    object_property_add_child(object_get_objects_root(), backend_name, backend);
    if (!user_creatable_complete(USER_CREATABLE(backend), errp)) {
        object_unparent(backend);
        object_unref(backend);
        object_unref(OBJECT(crypto));
        return false;
    }

    vdev = object_resolve_path_component(OBJECT(crypto), "virtio-backend");
    if (!object_property_set_link(vdev, "cryptodev", backend,
                                  errp)) {
        object_unparent(backend);
        object_unref(backend);
        object_unref(OBJECT(crypto));
        return false;
    }
    object_unref(backend);

    return pci_realize_and_unref(crypto, bus, errp);
}

static bool cangyao_rv64_create_ctucan(PCIBus *bus, Error **errp)
{
    PCIDevice *ctucan = pci_new(PCI_DEVFN(15, 0), "ctucan_pci");
    Object *canbus = object_new(TYPE_CAN_BUS);
    bool realized;

    DEVICE(ctucan)->id = g_strdup("cangyao-ctucan");
    object_property_add_child(object_get_objects_root(), "cangyao-canbus",
                              canbus);
    if (!object_property_set_link(OBJECT(ctucan), "canbus0", canbus, errp) ||
        !object_property_set_link(OBJECT(ctucan), "canbus1", canbus, errp)) {
        object_unparent(canbus);
        object_unref(canbus);
        object_unref(OBJECT(ctucan));
        return false;
    }

    realized = pci_realize_and_unref(ctucan, bus, errp);
    if (!realized) {
        object_unparent(canbus);
    }
    object_unref(canbus);
    return realized;
}

static unsigned int cangyao_rv64_gpio_irq(unsigned int bank, unsigned int pin)
{
    /* Keep the original pin-zero IRQs; reserve 512..666 for other pins. */
    return pin == 0 ? CANGYAO_RV64_GPIO0_IRQ + bank :
        CANGYAO_RV64_GPIO_EXT_IRQ + bank * (CANGYAO_RV64_GPIO_PINS - 1) +
        pin - 1;
}

static void cangyao_rv64_gpio_sync_irq(void *opaque, uint32_t pending)
{
    CangyaoGPIOIRQState *s = opaque;

    s->pending = pending;
}

static void cangyao_rv64_gpio_legacy_irq(void *opaque, int n, int level)
{
    CangyaoGPIOIRQState *s = opaque;
    SIFIVEGPIOState *gpio = SIFIVE_GPIO(s->gpio);
    bool old_pending = s->pending != 0;
    bool new_pending;

    (void)n;
    (void)level;

    s->pending = (gpio->high_ip & gpio->high_ie) |
                 (gpio->low_ip & gpio->low_ie) |
                 (gpio->rise_ip & gpio->rise_ie) |
                 (gpio->fall_ip & gpio->fall_ie);
    new_pending = s->pending != 0;
    /* One bank IRQ remains asserted while any enabled pin condition is live. */
    if (old_pending != new_pending) {
        qemu_set_irq(s->parent_irq, new_pending);
    }
}

static void cangyao_rv64_connect_gpio_irqs(CangyaoRv64SoCState *s,
                                            SysBusDevice *dev,
                                            unsigned int bank)
{
    int i;

    if (!s->gpio_per_pin) {
        CangyaoGPIOIRQState *state = &s->gpio_irqs[bank];

        state->parent_irq = qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_GPIO0_IRQ + bank);
        state->gpio = DEVICE(dev);
        sifive_gpio_set_irq_sync(DEVICE(dev), cangyao_rv64_gpio_sync_irq,
                                 state);
        for (i = 0; i < CANGYAO_RV64_GPIO_PINS; i++) {
            sysbus_connect_irq(dev, i,
                qemu_allocate_irq(cangyao_rv64_gpio_legacy_irq, state, i));
        }
        return;
    }
    for (i = 0; i < CANGYAO_RV64_GPIO_PINS; i++) {
        sysbus_connect_irq(dev, i, qdev_get_gpio_in(s->irqchip,
                                  cangyao_rv64_gpio_irq(bank, i)));
    }
}

static void cangyao_rv64_gpio_fdt_irqs(void *fdt, const char *name,
                                     unsigned int bank, bool per_pin)
{
    uint32_t cells[CANGYAO_RV64_GPIO_PINS * 2];

    if (!per_pin) {
        qemu_fdt_setprop_cells(fdt, name, "interrupts",
                               CANGYAO_RV64_GPIO0_IRQ + bank, 4);
        return;
    }
    for (unsigned int pin = 0; pin < CANGYAO_RV64_GPIO_PINS; pin++) {
        cells[pin * 2] = cpu_to_be32(cangyao_rv64_gpio_irq(bank, pin));
        cells[pin * 2 + 1] = cpu_to_be32(4);
    }
    qemu_fdt_setprop(fdt, name, "interrupts", cells, sizeof(cells));
}

static void cangyao_rv64_create_aia(uint32_t num_harts,
                                     uint32_t num_sources,
                                     DeviceState **aplic_m_out,
                                     DeviceState **aplic_s_out)
{
    int i;
    const MemMapEntry *memmap = cangyao_rv64_memmap;
    DeviceState *aplic_m, *aplic_s;

    for (i = 0; i < num_harts; i++) {
        riscv_imsic_create(memmap[CANGYAO_RV64_IMSIC_M].base +
                           i * IMSIC_HART_SIZE(0),
                           i, true, 1, CANGYAO_RV64_IMSIC_NUM_IDS);
    }

    for (i = 0; i < num_harts; i++) {
        riscv_imsic_create(memmap[CANGYAO_RV64_IMSIC_S].base +
                           i * IMSIC_HART_SIZE(CANGYAO_RV64_IMSIC_GUEST_BITS),
                           i, false, 1 + CANGYAO_RV64_IMSIC_GUEST_BITS,
                           CANGYAO_RV64_IMSIC_NUM_IDS);
    }

    aplic_m = riscv_aplic_create(memmap[CANGYAO_RV64_APLIC_M].base,
                                 memmap[CANGYAO_RV64_APLIC_M].size,
                                 0, 0, num_sources,
                                 1, true, true, NULL);

    aplic_s = riscv_aplic_create(memmap[CANGYAO_RV64_APLIC_S].base,
                                 memmap[CANGYAO_RV64_APLIC_S].size,
                                 0, 0, num_sources,
                                 1, true, false, aplic_m);

    *aplic_m_out = aplic_m;
    *aplic_s_out = aplic_s;
}

static void cangyao_rv64_soc_realize(DeviceState *dev, Error **errp)
{
    CangyaoRv64SoCState *s = CANGYAO_RV64_SOC(dev);
    const MemMapEntry *memmap = cangyao_rv64_memmap;
    MemoryRegion *system_memory = get_system_memory();
    DeviceState *i2c_dev;
    DeviceState *spi_nor = NULL;
    uint32_t num_harts = CANGYAO_RV64_NUM_CPUS;
    int i;

    /* Cluster 0: big cores (RVV, VLEN=256) */
    qdev_prop_set_uint32(DEVICE(&s->cluster0), "num-harts",
                         CANGYAO_RV64_CLUSTER0_HARTS);
    qdev_prop_set_uint32(DEVICE(&s->cluster0), "hartid-base", 0);
    qdev_prop_set_uint64(DEVICE(&s->cluster0), "resetvec",
                         memmap[CANGYAO_RV64_ROM].base);
    qdev_prop_set_string(DEVICE(&s->cluster0), "cpu-type",
                         TYPE_RISCV_CPU_CANGYAO_BIG);
    if (!sysbus_realize(SYS_BUS_DEVICE(&s->cluster0), errp)) {
        return;
    }

    /* Cluster 1: little cores (no RVV) */
    qdev_prop_set_uint32(DEVICE(&s->cluster1), "num-harts",
                         CANGYAO_RV64_CLUSTER1_HARTS);
    qdev_prop_set_uint32(DEVICE(&s->cluster1), "hartid-base",
                         CANGYAO_RV64_CLUSTER0_HARTS);
    qdev_prop_set_uint64(DEVICE(&s->cluster1), "resetvec",
                         memmap[CANGYAO_RV64_ROM].base);
    qdev_prop_set_string(DEVICE(&s->cluster1), "cpu-type",
                         TYPE_RISCV_CPU_CANGYAO_LITTLE);
    if (!sysbus_realize(SYS_BUS_DEVICE(&s->cluster1), errp)) {
        return;
    }

    cangyao_rv64_create_aia(
        num_harts,
        s->gpio_per_pin ? CANGYAO_RV64_APLIC_NUM_SOURCES : 512,
        &s->irqchip, &s->irqchip_s);

    if (s->management_domain) {
        DeviceState *management = qdev_new(TYPE_CANGYAO_MGMT);
        SysBusDevice *management_sbd = SYS_BUS_DEVICE(management);

        object_property_add_child(OBJECT(s), "management",
                                  OBJECT(management));
        if (s->management_firmware[CANGYAO_MGMT_PMU]) {
            qdev_prop_set_string(
                management, "pmu-firmware",
                s->management_firmware[CANGYAO_MGMT_PMU]);
        }
        if (s->management_firmware[CANGYAO_MGMT_DDR]) {
            qdev_prop_set_string(
                management, "ddr-firmware",
                s->management_firmware[CANGYAO_MGMT_DDR]);
        }
        if (s->management_firmware[CANGYAO_MGMT_NPU]) {
            qdev_prop_set_string(
                management, "npu-firmware",
                s->management_firmware[CANGYAO_MGMT_NPU]);
        }
        if (!sysbus_realize(management_sbd, errp)) {
            object_unparent(OBJECT(management));
            object_unref(OBJECT(management));
            return;
        }
        s->management = management;
        sysbus_mmio_map(management_sbd, 0,
                        memmap[CANGYAO_RV64_MGMT_SRAM].base);
        sysbus_mmio_map(management_sbd, 1,
                        memmap[CANGYAO_RV64_MGMT_PMU_CTRL].base);
        sysbus_mmio_map(management_sbd, 2,
                        memmap[CANGYAO_RV64_MGMT_DDR_CTRL].base);
        sysbus_mmio_map(management_sbd, 3,
                        memmap[CANGYAO_RV64_MGMT_NPU_CTRL].base);
        sysbus_mmio_map(management_sbd, 4,
                        memmap[CANGYAO_RV64_MGMT_MAILBOX].base);
        for (i = 0; i < CANGYAO_MGMT_NUM_DOMAINS; i++) {
            sysbus_connect_irq(
                management_sbd, i,
                qdev_get_gpio_in(s->irqchip, CANGYAO_RV64_MGMT_IRQ + i));
        }
        object_unref(OBJECT(management));
    }

    /* UART0 */
    serial_mm_init(system_memory, memmap[CANGYAO_RV64_UART0].base, 0,
                   qdev_get_gpio_in(s->irqchip, CANGYAO_RV64_UART0_IRQ),
                   115200, serial_hd(0), DEVICE_LITTLE_ENDIAN);

    /* UART1-9: stride 0x1000 starting at 0xfeb40000 */
    for (i = 1; i < CANGYAO_RV64_NUM_UART; i++) {
        hwaddr base = memmap[CANGYAO_RV64_UART1_9].base + (i - 1) * 0x1000;
        serial_mm_init(system_memory, base, 0,
                       qdev_get_gpio_in(s->irqchip,
                                        CANGYAO_RV64_UART1_IRQ + i - 1),
                       115200, serial_hd(i), DEVICE_LITTLE_ENDIAN);
    }

    /* I2C0 */
    i2c_dev = sysbus_create_simple("imx.i2c",
                                   memmap[CANGYAO_RV64_I2C0].base,
                                   qdev_get_gpio_in(s->irqchip,
                                                    CANGYAO_RV64_I2C0_IRQ));
    cangyao_rv64_attach_pvt(i2c_dev, 0);

    /* I2C1-5 */
    for (i = 0; i < 5; i++) {
        hwaddr base = memmap[CANGYAO_RV64_I2C1_5].base + i * 0x1000;
        i2c_dev = sysbus_create_simple("imx.i2c", base,
                                       qdev_get_gpio_in(s->irqchip, 333 + i));
        cangyao_rv64_attach_pvt(i2c_dev, i + 1);
    }

    /* I2C6-8 */
    for (i = 0; i < 3; i++) {
        hwaddr base = memmap[CANGYAO_RV64_I2C6_8].base + i * 0x1000;
        i2c_dev = sysbus_create_simple("imx.i2c", base,
                                       qdev_get_gpio_in(s->irqchip, 408 + i));
        if (i == 0) {
            at24c_eeprom_init(IMX_I2C(i2c_dev)->bus, 0x50, 256);
        } else if (i == 1 && s->pca9552) {
            i2c_slave_create_simple(IMX_I2C(i2c_dev)->bus,
                                    TYPE_PCA9552, 0x60);
        }
    }

    /* SPI0-4 */
    for (i = 0; i < 5; i++) {
        hwaddr base = memmap[CANGYAO_RV64_SPI0_4].base + i * 0x1000;
        DeviceState *spi = sysbus_create_simple(
            TYPE_PL022, base,
            qdev_get_gpio_in(s->irqchip, CANGYAO_RV64_SPI0_IRQ + i));

        if (i == 0) {
            spi_nor = ssi_create_peripheral(PL022(spi)->ssi, "w25q64");
        }
    }

    /* SPI5 */
    sysbus_create_simple("pl022", memmap[CANGYAO_RV64_SPI5].base,
                         qdev_get_gpio_in(s->irqchip,
                                          CANGYAO_RV64_SPI5_IRQ));

    /* Watchdog 0-4 with clock */
    for (i = 0; i < CANGYAO_RV64_NUM_WDT; i++) {
        hwaddr base = memmap[CANGYAO_RV64_WDT].base + i * 0x1000;
        DeviceState *dev_wdt = qdev_new("cmsdk-apb-watchdog");
        SysBusDevice *sbd_wdt = SYS_BUS_DEVICE(dev_wdt);
        char clk_name[32];
        Clock *wdogclk;

        snprintf(clk_name, sizeof(clk_name), "wdogclk%d", i);
        wdogclk = clock_new(OBJECT(dev_wdt), clk_name);
        clock_set_hz(wdogclk, CANGYAO_RV64_TIMEBASE_FREQ);
        qdev_connect_clock_in(dev_wdt, "WDOGCLK", wdogclk);

        if (!sysbus_realize_and_unref(sbd_wdt, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_wdt, 0, base);
        sysbus_connect_irq(sbd_wdt, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_WDT_IRQ + i));
    }

    /* Timer 0-29 with clock */
    for (i = 0; i < CANGYAO_RV64_NUM_TIMERS; i++) {
        hwaddr base = memmap[CANGYAO_RV64_TIMER].base + i * 0x1000;
        DeviceState *dev_tm = qdev_new(TYPE_CMSDK_APB_TIMER);
        SysBusDevice *sbd_tm = SYS_BUS_DEVICE(dev_tm);
        char clk_name[32];
        Clock *pclk;

        snprintf(clk_name, sizeof(clk_name), "pclk%d", i);
        pclk = clock_new(OBJECT(dev_tm), clk_name);
        clock_set_hz(pclk, CANGYAO_RV64_TIMEBASE_FREQ);
        qdev_connect_clock_in(dev_tm, "pclk", pclk);

        if (!sysbus_realize_and_unref(sbd_tm, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_tm, 0, base);
        sysbus_connect_irq(sbd_tm, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_TIMER0_IRQ + i));
    }

    /* GPIO0 */
    {
        DeviceState *dev_gpio = qdev_new("sifive_soc.gpio");
        SysBusDevice *sbd_gpio = SYS_BUS_DEVICE(dev_gpio);

        if (!sysbus_realize_and_unref(sbd_gpio, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_gpio, 0, memmap[CANGYAO_RV64_GPIO0].base);
        cangyao_rv64_connect_gpio_irqs(s, sbd_gpio, 0);
    }

    /* GPIO1-4 */
    for (i = 0; i < 4; i++) {
        hwaddr base = memmap[CANGYAO_RV64_GPIO1_4].base + i * 0x1000;
        DeviceState *dev_gpio = qdev_new("sifive_soc.gpio");
        SysBusDevice *sbd_gpio = SYS_BUS_DEVICE(dev_gpio);

        if (!sysbus_realize_and_unref(sbd_gpio, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_gpio, 0, base);
        cangyao_rv64_connect_gpio_irqs(s, sbd_gpio, i + 1);
        if (i == 3) {
            qdev_connect_gpio_out(
                dev_gpio, 0,
                qdev_get_gpio_in_named(spi_nor, SSI_GPIO_CS, 0));
        }
    }

    /* PWM 0-3 */
    for (i = 0; i < 4; i++) {
        hwaddr base = memmap[CANGYAO_RV64_PWM0_3].base + i * 0x1000;
        DeviceState *dev_pwm = qdev_new("sifive-pwm");
        SysBusDevice *sbd_pwm = SYS_BUS_DEVICE(dev_pwm);

        qdev_prop_set_uint64(dev_pwm, "clock-frequency",
                             CANGYAO_RV64_TIMEBASE_FREQ);
        if (!sysbus_realize_and_unref(sbd_pwm, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_pwm, 0, base);
        sysbus_connect_irq(sbd_pwm, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_PWM0_IRQ + i));
    }

    /* PWM 4-15 */
    for (i = 4; i < CANGYAO_RV64_NUM_PWM; i++) {
        hwaddr base = memmap[CANGYAO_RV64_PWM4_15].base + (i - 4) * 0x1000;
        DeviceState *dev_pwm = qdev_new("sifive-pwm");
        SysBusDevice *sbd_pwm = SYS_BUS_DEVICE(dev_pwm);

        qdev_prop_set_uint64(dev_pwm, "clock-frequency",
                             CANGYAO_RV64_TIMEBASE_FREQ);
        if (!sysbus_realize_and_unref(sbd_pwm, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_pwm, 0, base);
        sysbus_connect_irq(sbd_pwm, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_PWM0_IRQ + i));
    }

    for (i = 0; i < 2; i++) {
        const int map_index[] = {
            CANGYAO_RV64_TSADC,
            CANGYAO_RV64_ADC,
        };
        const int adc_irq[] = {
            CANGYAO_RV64_TSADC_IRQ,
            CANGYAO_RV64_ADC_IRQ,
        };
        DeviceState *dev_adc = qdev_new(TYPE_STM32F2XX_ADC);
        SysBusDevice *sbd_adc = SYS_BUS_DEVICE(dev_adc);

        if (!sysbus_realize_and_unref(sbd_adc, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_adc, 0, memmap[map_index[i]].base);
        sysbus_connect_irq(sbd_adc, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            adc_irq[i]));
    }

    sysbus_create_simple(TYPE_PL031, memmap[CANGYAO_RV64_RTC].base,
                         qdev_get_gpio_in(s->irqchip,
                                          CANGYAO_RV64_RTC_IRQ));

    /* PL330 DMA ×3 with abort + event IRQ outputs */
    {
        hwaddr dma_bases[] = {
            memmap[CANGYAO_RV64_DMA0].base,
            memmap[CANGYAO_RV64_DMA1].base,
            memmap[CANGYAO_RV64_DMA2].base,
        };
        for (i = 0; i < CANGYAO_RV64_NUM_DMA; i++) {
            DeviceState *dev_dma = qdev_new("pl330");
            SysBusDevice *sbd_dma = SYS_BUS_DEVICE(dev_dma);

            qdev_prop_set_uint8(dev_dma, "num_events",
                                CANGYAO_RV64_DMA_NUM_EVENTS);
            object_property_set_link(OBJECT(dev_dma), "memory",
                                     OBJECT(get_system_memory()), errp);
            if (cangyao_rv64_has_error(errp)) {
                object_unref(OBJECT(dev_dma));
                return;
            }

            if (!sysbus_realize_and_unref(sbd_dma, errp)) {
                return;
            }
            sysbus_mmio_map(sbd_dma, 0, dma_bases[i]);

            sysbus_connect_irq(sbd_dma, 0,
                               qdev_get_gpio_in(s->irqchip,
                                                CANGYAO_RV64_DMA0_ABORT_IRQ +
                                                i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE));
            for (int event = 0; event < CANGYAO_RV64_DMA_NUM_EVENTS; event++) {
                sysbus_connect_irq(sbd_dma, event + 1,
                                   qdev_get_gpio_in(s->irqchip,
                                                    CANGYAO_RV64_DMA0_EVENT_IRQ +
                                                    i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE +
                                                    event));
            }
        }
    }

    for (i = 0; i < 3; i++) {
        hwaddr base = memmap[CANGYAO_RV64_SDHCI0 + i].base;
        DeviceState *dev_sdhci = qdev_new(TYPE_SYSBUS_SDHCI);
        DriveInfo *dinfo = drive_get(IF_SD, 0, i);
        BlockBackend *blk = dinfo ? blk_by_legacy_dinfo(dinfo) : NULL;
        DeviceState *card;

        if (i == 0 && s->emmc && (!blk || !blk_is_inserted(blk))) {
            error_setg(errp, "eMMC machine requires an SD drive backend");
            object_unref(OBJECT(dev_sdhci));
            return;
        }
        if (i == 0 && s->emmc) {
            uint8_t sd_ver = 2;
            uint64_t sd_cap = 0x280737ec34b4ULL;
            const char *env_ver = getenv("CANGYAO_EMMC_SDHCI_SPEC");
            const char *env_cap = getenv("CANGYAO_EMMC_CAPAREG");

            if (env_ver) {
                unsigned long parsed_ver;

                if (qemu_strtoul(env_ver, NULL, 0, &parsed_ver) ||
                    parsed_ver > UINT8_MAX) {
                    error_setg(errp,
                               "invalid CANGYAO_EMMC_SDHCI_SPEC value '%s'",
                               env_ver);
                    object_unref(OBJECT(dev_sdhci));
                    return;
                }
                sd_ver = parsed_ver;
            }
            if (env_cap && qemu_strtou64(env_cap, NULL, 0, &sd_cap)) {
                error_setg(errp, "invalid CANGYAO_EMMC_CAPAREG value '%s'",
                           env_cap);
                object_unref(OBJECT(dev_sdhci));
                return;
            }
            qdev_prop_set_uint8(dev_sdhci, "sd-spec-version", sd_ver);
            qdev_prop_set_uint64(dev_sdhci, "capareg", sd_cap);
        } else {
            qdev_prop_set_uint8(dev_sdhci, "sd-spec-version", 3);
            qdev_prop_set_uint64(dev_sdhci, "capareg", 0x280737ec6481ULL);
        }
        qdev_prop_set_uint8(dev_sdhci, "uhs", UHS_I);
        if (!sysbus_realize_and_unref(SYS_BUS_DEVICE(dev_sdhci), errp)) {
            return;
        }
        sysbus_mmio_map(SYS_BUS_DEVICE(dev_sdhci), 0, base);
        sysbus_connect_irq(SYS_BUS_DEVICE(dev_sdhci), 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_SDHCI0_IRQ + i));

        card = qdev_new(i == 0 && s->emmc ? TYPE_EMMC : TYPE_SD_CARD);
        qdev_prop_set_drive_err(card, "drive",
                                blk, errp);
        if (cangyao_rv64_has_error(errp)) {
            object_unref(OBJECT(card));
            return;
        }
        if (i == 0 && s->emmc) {
            qdev_prop_set_uint64(card, "boot-partition-size",
                                 s->bootrom_mode ? 2 * MiB : 1 * MiB);
            qdev_prop_set_uint8(card, "boot-config", 0x1 << 3);
            qdev_prop_set_uint64(card, "rpmb-partition-size", 1 * MiB);
        }
        if (!qdev_realize_and_unref(card,
                                    qdev_get_child_bus(dev_sdhci, "sd-bus"),
                                    errp)) {
            return;
        }
    }

    for (i = 0; i < CANGYAO_RV64_NUM_AHCI; i++) {
        sysbus_create_simple("sysbus-ahci",
                             memmap[CANGYAO_RV64_AHCI0 + i].base,
                             qdev_get_gpio_in(s->irqchip,
                                              CANGYAO_RV64_AHCI0_IRQ + i));
    }

    /* GEM ×2 with DMA link */
    for (i = 0; i < CANGYAO_RV64_NUM_GEM; i++) {
        hwaddr base = memmap[CANGYAO_RV64_GEM0 + i].base;
        const char *nic_alias = i == 0 ? "cangyao-gem0" : "cangyao-gem1";
        DeviceState *dev_gem = qdev_new("cadence_gem");
        SysBusDevice *sbd_gem = SYS_BUS_DEVICE(dev_gem);

        qemu_configure_nic_device(dev_gem, true, nic_alias);
        qdev_prop_set_uint32(dev_gem, "phy-addr", 0);
        object_property_set_link(OBJECT(dev_gem), "dma",
                                 OBJECT(get_system_memory()), errp);
        if (cangyao_rv64_has_error(errp)) {
            object_unref(OBJECT(dev_gem));
            return;
        }

        if (!sysbus_realize_and_unref(sbd_gem, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_gem, 0, base);
        sysbus_connect_irq(sbd_gem, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_GEM0_IRQ + i));
    }

    /* OTP */
    {
        DeviceState *dev_otp = qdev_new("riscv.sifive.u.otp");
        SysBusDevice *sbd_otp = SYS_BUS_DEVICE(dev_otp);

        qdev_prop_set_uint32(dev_otp, "serial", 1);

        if (!sysbus_realize_and_unref(sbd_otp, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_otp, 0, memmap[CANGYAO_RV64_OTP].base);
    }

    for (i = 0; i < 2; i++) {
        DeviceState *dev_dwc2 = qdev_new(TYPE_DWC2_USB);
        SysBusDevice *sbd_dwc2 = SYS_BUS_DEVICE(dev_dwc2);

        object_property_add_const_link(OBJECT(dev_dwc2), "dma-mr",
                                       OBJECT(get_system_memory()));
        if (!sysbus_realize_and_unref(sbd_dwc2, errp)) {
            return;
        }
        sysbus_mmio_map(sbd_dwc2, 0, memmap[CANGYAO_RV64_USB0 + i].base);
        sysbus_connect_irq(sbd_dwc2, 0,
                           qdev_get_gpio_in(s->irqchip,
                                            CANGYAO_RV64_USB0_IRQ + i));
    }

    /* GPEX PCIe root complex (following hw/riscv/virt.c pattern) */
    {
        hwaddr ecam_base = memmap[CANGYAO_RV64_PCIE_ECAM].base;
        hwaddr ecam_size = memmap[CANGYAO_RV64_PCIE_ECAM].size;
        hwaddr mmio32_base = memmap[CANGYAO_RV64_PCIE_MMIO32].base;
        hwaddr mmio32_size = memmap[CANGYAO_RV64_PCIE_MMIO32].size;
        hwaddr mmio_base = memmap[CANGYAO_RV64_PCIE_MMIO].base;
        hwaddr mmio_size = memmap[CANGYAO_RV64_PCIE_MMIO].size;
        hwaddr pio_base = memmap[CANGYAO_RV64_PCIE_PIO].base;
        hwaddr pio_size = memmap[CANGYAO_RV64_PCIE_PIO].size;
        MemoryRegion *ecam_alias, *ecam_reg;
        MemoryRegion *mmio32_alias, *mmio_alias, *mmio_reg;
        DeviceState *dev_gpex;
        int j;

        dev_gpex = qdev_new(TYPE_GPEX_HOST);

        object_property_set_uint(OBJECT(dev_gpex),
                                PCI_HOST_ECAM_BASE, ecam_base, errp);
        object_property_set_int(OBJECT(dev_gpex),
                                PCI_HOST_ECAM_SIZE, ecam_size, errp);
        object_property_set_uint(OBJECT(dev_gpex),
                                PCI_HOST_BELOW_4G_MMIO_BASE, mmio32_base,
                                errp);
        object_property_set_int(OBJECT(dev_gpex),
                                PCI_HOST_BELOW_4G_MMIO_SIZE, mmio32_size,
                                errp);
        object_property_set_uint(OBJECT(dev_gpex),
                                PCI_HOST_ABOVE_4G_MMIO_BASE,
                                mmio_base, errp);
        object_property_set_int(OBJECT(dev_gpex),
                                PCI_HOST_ABOVE_4G_MMIO_SIZE,
                                mmio_size, errp);
        object_property_set_uint(OBJECT(dev_gpex),
                                PCI_HOST_PIO_BASE, pio_base, errp);
        object_property_set_int(OBJECT(dev_gpex),
                                PCI_HOST_PIO_SIZE, pio_size, errp);
        if (cangyao_rv64_has_error(errp)) {
            object_unref(OBJECT(dev_gpex));
            return;
        }

        if (!sysbus_realize_and_unref(SYS_BUS_DEVICE(dev_gpex), errp)) {
            return;
        }

        /* Map ECAM via alias */
        ecam_alias = g_new0(MemoryRegion, 1);
        ecam_reg = sysbus_mmio_get_region(SYS_BUS_DEVICE(dev_gpex), 0);
        memory_region_init_alias(ecam_alias, OBJECT(dev_gpex), "pcie-ecam",
                                 ecam_reg, 0, ecam_size);
        memory_region_add_subregion(system_memory, ecam_base, ecam_alias);

        mmio32_alias = g_new0(MemoryRegion, 1);
        mmio_reg = sysbus_mmio_get_region(SYS_BUS_DEVICE(dev_gpex), 1);
        memory_region_init_alias(mmio32_alias, OBJECT(dev_gpex),
                                 "pcie-mmio32", mmio_reg, mmio32_base,
                                 mmio32_size);
        memory_region_add_subregion(system_memory, mmio32_base, mmio32_alias);

        /* Map MMIO via alias */
        mmio_alias = g_new0(MemoryRegion, 1);
        memory_region_init_alias(mmio_alias, OBJECT(dev_gpex), "pcie-mmio",
                                 mmio_reg, mmio_base, mmio_size);
        memory_region_add_subregion(system_memory, mmio_base, mmio_alias);

        /* Map PIO directly */
        sysbus_mmio_map(SYS_BUS_DEVICE(dev_gpex), 2, pio_base);

        /* Connect INTx interrupts to APLIC-M (root APLIC has GPIO inputs;
         * APLIC-S is child and has none) */
        for (j = 0; j < 4; j++) {
            sysbus_connect_irq(SYS_BUS_DEVICE(dev_gpex), j,
                               qdev_get_gpio_in(s->irqchip, 448 + j));
            gpex_set_irq_num(GPEX_HOST(dev_gpex), j, 448 + j);
        }

        GPEX_HOST(dev_gpex)->gpex_cfg.bus =
            PCI_HOST_BRIDGE(dev_gpex)->bus;
        pci_create_simple(PCI_HOST_BRIDGE(dev_gpex)->bus, -1, "qemu-xhci");
        pci_create_simple(PCI_HOST_BRIDGE(dev_gpex)->bus, -1, "qemu-xhci");
        if (!s->migration_safe) {
            if (!cangyao_rv64_create_virtio_crypto(
                    PCI_HOST_BRIDGE(dev_gpex)->bus, 4,
                    "cangyao-crypto0", errp) ||
                !cangyao_rv64_create_virtio_crypto(
                    PCI_HOST_BRIDGE(dev_gpex)->bus, 5,
                    "cangyao-crypto1", errp)) {
                return;
            }
        }
        {
            DeviceState *rng = qdev_new("virtio-rng-pci");

            rng->id = g_strdup("cangyao-vrng");
            qdev_prop_set_uint32(rng, "addr", PCI_DEVFN(8, 0));
            if (!qdev_realize_and_unref(
                    rng, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        {
            DeviceState *gpu = qdev_new("virtio-gpu-pci");

            qdev_prop_set_uint32(gpu, "addr", PCI_DEVFN(11, 0));
            qdev_prop_set_uint32(gpu, "max_outputs", 7);
            if (!qdev_realize_and_unref(
                    gpu, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        if (!s->migration_safe) {
            DeviceState *sound = qdev_new("virtio-sound-pci");

            qdev_prop_set_uint32(sound, "addr", PCI_DEVFN(12, 0));
            if (s->audiodev) {
                qdev_prop_set_string(sound, "audiodev", s->audiodev);
            }
            if (!qdev_realize_and_unref(
                    sound, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        if (!s->migration_safe) {
            DeviceState *nvme = qdev_new("nvme");

            nvme->id = g_strdup("cangyao-nvme");
            qdev_prop_set_uint32(nvme, "addr", PCI_DEVFN(13, 0));
            qdev_prop_set_string(nvme, "serial", "CANGYAO-NVME-0001");
            if (!qdev_realize_and_unref(
                    nvme, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        {
            DeviceState *vserial = qdev_new("virtio-serial-pci");

            vserial->id = g_strdup("cangyao-vserial");
            qdev_prop_set_uint32(vserial, "addr", PCI_DEVFN(14, 0));
            if (!qdev_realize_and_unref(
                    vserial, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        if (!cangyao_rv64_create_ctucan(
                PCI_HOST_BRIDGE(dev_gpex)->bus, errp)) {
            return;
        }
        for (j = 0; j < CANGYAO_RV64_NUM_PCIE_ROOT_PORTS; j++) {
            DeviceState *root_port = qdev_new("pcie-root-port");

            root_port->id = g_strdup_printf("cangyao-rp%u", j);
            qdev_prop_set_uint32(root_port, "addr", PCI_DEVFN(16 + j, 0));
            qdev_prop_set_uint8(root_port, "port", j + 1);
            qdev_prop_set_uint8(root_port, "chassis", j + 1);
            qdev_prop_set_uint16(root_port, "slot", j + 1);
            qdev_prop_set_bit(root_port, "dpc", true);
            if (!qdev_realize_and_unref(root_port,
                                        BUS(PCI_HOST_BRIDGE(dev_gpex)->bus),
                                        errp)) {
                return;
            }
        }
        {
            DeviceState *tablet = qdev_new("virtio-tablet-pci");

            tablet->id = g_strdup("cangyao-tablet");
            qdev_prop_set_uint32(tablet, "addr", PCI_DEVFN(21, 0));
            if (!qdev_realize_and_unref(
                    tablet, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        if (s->iommu && !s->migration_safe) {
            DeviceState *iommu = qdev_new("riscv-iommu-pci");

            iommu->id = g_strdup("cangyao-iommu");
            qdev_prop_set_uint32(iommu, "addr", PCI_DEVFN(22, 0));
            /*
             * Cangyao has no PCI firmware that can program the IOMMU before
             * Linux probes it.  Reset in BARE mode so early PCI DMA remains
             * usable, then let the upstream Linux driver install translated
             * domains.  This is the RISC-V IOMMU 1.0 reference interface, not
             * a claim of compatibility with another SoC's private SMMU.
             */
            qdev_prop_set_bit(iommu, "off", false);
            if (!qdev_realize_and_unref(
                    iommu, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
        if (!s->migration_safe) {
            DeviceState *ufs = qdev_new("ufs");

            ufs->id = g_strdup("cangyao-ufs");
            /*
             * UFS must register first on its shared legacy INTx line.  Its
             * threaded handler requests IRQF_ONESHOT; later virtio handlers
             * carry IRQF_COND_ONESHOT and can adopt that setting.  A later
             * UFS slot reverses the order and fails with -EBUSY under pci=nomsi.
             */
            qdev_prop_set_uint32(ufs, "addr", PCI_DEVFN(3, 0));
            qdev_prop_set_string(ufs, "serial", "CANGYAO-UFS-0001");
            if (!qdev_realize_and_unref(
                    ufs, BUS(PCI_HOST_BRIDGE(dev_gpex)->bus), errp)) {
                return;
            }
        }
    }

    /* SiFive test device */
    sifive_test_create(memmap[CANGYAO_RV64_SIFIVE_TEST].base);

    /* ACLINT */
    riscv_aclint_swi_create(memmap[CANGYAO_RV64_ACLINT].base,
                            0, num_harts, false);
    riscv_aclint_mtimer_create(memmap[CANGYAO_RV64_ACLINT].base +
                               RISCV_ACLINT_SWI_SIZE,
                               RISCV_ACLINT_DEFAULT_MTIMER_SIZE,
                               0, num_harts, RISCV_ACLINT_DEFAULT_MTIMECMP,
                               RISCV_ACLINT_DEFAULT_MTIME,
                               CANGYAO_RV64_TIMEBASE_FREQ, true);

    /* ROM */
    memory_region_init_rom(&s->rom, OBJECT(dev), "cangyao.rv64.rom",
                           memmap[CANGYAO_RV64_ROM].size, errp);
    if (cangyao_rv64_has_error(errp)) {
        return;
    }
    memory_region_add_subregion(system_memory,
                                memmap[CANGYAO_RV64_ROM].base, &s->rom);
    if (s->bootrom_mode) {
        memory_region_init_ram(&s->boot_sram, OBJECT(dev),
                               "cangyao.rv64.boot-sram",
                               CANGYAO_RV64_BOOTROM_SRAM_SIZE, errp);
        if (cangyao_rv64_has_error(errp)) {
            return;
        }
        memory_region_add_subregion(system_memory,
                                    CANGYAO_RV64_BOOTROM_SRAM_BASE,
                                    &s->boot_sram);
    }
}

static void cangyao_rv64_soc_class_init(ObjectClass *klass, const void *data)
{
    DeviceClass *dc = DEVICE_CLASS(klass);
    dc->realize = cangyao_rv64_soc_realize;
    dc->user_creatable = false;
}

static void cangyao_rv64_soc_instance_init(Object *obj)
{
    CangyaoRv64SoCState *s = CANGYAO_RV64_SOC(obj);

    object_initialize_child(obj, "cluster0", &s->cluster0,
                            TYPE_RISCV_HART_ARRAY);
    object_initialize_child(obj, "cluster1", &s->cluster1,
                            TYPE_RISCV_HART_ARRAY);
}

static const TypeInfo cangyao_rv64_soc_info = {
    .name = TYPE_CANGYAO_RV64_SOC,
    .parent = TYPE_DEVICE,
    .instance_size = sizeof(CangyaoRv64SoCState),
    .instance_init = cangyao_rv64_soc_instance_init,
    .class_init = cangyao_rv64_soc_class_init,
};

static void cangyao_rv64_soc_register_types(void)
{
    type_register_static(&cangyao_rv64_soc_info);
}
type_init(cangyao_rv64_soc_register_types)

/* ── FDT generation ─────────────────────────────────────────────── */

static void cangyao_rv64_create_fdt(CangyaoRv64State *s)
{
    MachineState *ms = MACHINE(s);
    const MemMapEntry *memmap = cangyao_rv64_memmap;
    uint32_t num_harts = CANGYAO_RV64_NUM_CPUS;
    uint32_t num_sources = s->soc.gpio_per_pin ?
                          CANGYAO_RV64_APLIC_NUM_SOURCES : 512;
    uint32_t i, j, irq;
    uint64_t ram_base = memmap[CANGYAO_RV64_RAM].base;
    uint64_t ram_size = ms->ram_size;
    uint64_t ram_low_size = MIN(ram_size, CANGYAO_RV64_RAM_LOW_SIZE);
    uint64_t ram_high_offset = CANGYAO_RV64_RAM_HIGH_BASE - ram_base;
    uint64_t ram_high_size = ram_size > ram_high_offset ?
                             ram_size - ram_high_offset : 0;
    g_autofree uint32_t *cpu_intc_phandles = g_new0(uint32_t, num_harts);
    uint32_t imsic_m_phandle, imsic_s_phandle;
    uint32_t aplic_m_phandle, aplic_s_phandle;
    uint32_t gem_pclk_phandle, gem_txrx_clk_phandle, timebase_clk_phandle;
    uint32_t gpio_phandles[CANGYAO_RV64_NUM_GPIO];

    static const char * const imsic_compat[] = {
        "qemu,imsics", "riscv,imsics"
    };
    static const char * const aplic_compat[] = {
        "qemu,aplic", "riscv,aplic"
    };

    ms->fdt = create_device_tree(&s->fdt_size);
    if (!ms->fdt) {
        error_report("Failed to create device tree");
        exit(1);
    }

    qemu_fdt_setprop_string(ms->fdt, "/", "model", "cangyao-rv64");
    if (ms->dt_compatible && ms->dt_compatible[0]) {
        qemu_fdt_setprop(ms->fdt, "/", "compatible", ms->dt_compatible,
                         strlen(ms->dt_compatible) + 1);
    } else {
        qemu_fdt_setprop_string(ms->fdt, "/", "compatible", "cangyao,rv64");
    }
    qemu_fdt_setprop_cell(ms->fdt, "/", "#address-cells", 2);
    qemu_fdt_setprop_cell(ms->fdt, "/", "#size-cells", 2);

    qemu_fdt_add_subnode(ms->fdt, "/soc");
    qemu_fdt_setprop_string(ms->fdt, "/soc", "compatible", "simple-bus");
    qemu_fdt_setprop_cell(ms->fdt, "/soc", "#address-cells", 2);
    qemu_fdt_setprop_cell(ms->fdt, "/soc", "#size-cells", 2);
    qemu_fdt_setprop(ms->fdt, "/soc", "ranges", NULL, 0);

    qemu_fdt_add_subnode(ms->fdt, "/chosen");
    qemu_fdt_add_subnode(ms->fdt, "/aliases");

    gem_pclk_phandle = qemu_fdt_alloc_phandle(ms->fdt);
    qemu_fdt_add_subnode(ms->fdt, "/gem-pclk");
    qemu_fdt_setprop_string(ms->fdt, "/gem-pclk", "compatible",
                            "fixed-clock");
    qemu_fdt_setprop_cell(ms->fdt, "/gem-pclk", "#clock-cells", 0);
    qemu_fdt_setprop_cell(ms->fdt, "/gem-pclk", "clock-frequency",
                          25000000);
    qemu_fdt_setprop_cell(ms->fdt, "/gem-pclk", "phandle",
                          gem_pclk_phandle);

    gem_txrx_clk_phandle = qemu_fdt_alloc_phandle(ms->fdt);
    qemu_fdt_add_subnode(ms->fdt, "/gem-txrx-clk");
    qemu_fdt_setprop_string(ms->fdt, "/gem-txrx-clk", "compatible",
                            "fixed-clock");
    qemu_fdt_setprop_cell(ms->fdt, "/gem-txrx-clk", "#clock-cells", 0);
    qemu_fdt_setprop_cell(ms->fdt, "/gem-txrx-clk", "clock-frequency",
                          125000000);
    qemu_fdt_setprop_cell(ms->fdt, "/gem-txrx-clk", "phandle",
                          gem_txrx_clk_phandle);

    /*
     * The timebase clock is real and modelled: it is driven into every
     * cmsdk-apb-timer as "pclk", into every cmsdk-apb-watchdog as "WDOGCLK"
     * and into every sifive-pwm as its clock-frequency, so the device tree
     * has to name a provider for it.  It is also the SoC apb_pclk, and the
     * Linux DTS contract fixes it at the same 10 MHz.
     *
     * The PL022, PL330 and imx.i2c cells consume no Clock input -- their
     * behaviour does not vary with the rate.  They are still described as
     * clocked, because the bindings this tree names in "compatible" require
     * it: every "arm,primecell" node must supply an "apb_pclk" or the
     * PrimeCell bus core cannot even add the device, and fsl,imx27-i2c and
     * arm,pl022 each take a clock at index 0.  Declaring a binding and
     * withholding what that binding mandates would describe a device no
     * conforming consumer can bind, so the tree names the provider and the
     * model simply ignores the rate.
     */
    timebase_clk_phandle = qemu_fdt_alloc_phandle(ms->fdt);
    qemu_fdt_add_subnode(ms->fdt, "/timebase-clk");
    qemu_fdt_setprop_string(ms->fdt, "/timebase-clk", "compatible",
                            "fixed-clock");
    qemu_fdt_setprop_cell(ms->fdt, "/timebase-clk", "#clock-cells", 0);
    qemu_fdt_setprop_cell(ms->fdt, "/timebase-clk", "clock-frequency",
                          CANGYAO_RV64_TIMEBASE_FREQ);
    qemu_fdt_setprop_cell(ms->fdt, "/timebase-clk", "phandle",
                          timebase_clk_phandle);

    /* /cpus */
    qemu_fdt_add_subnode(ms->fdt, "/cpus");
    qemu_fdt_setprop_cell(ms->fdt, "/cpus", "#address-cells", 1);
    qemu_fdt_setprop_cell(ms->fdt, "/cpus", "#size-cells", 0);
    qemu_fdt_setprop_cell(ms->fdt, "/cpus", "timebase-frequency",
                          CANGYAO_RV64_TIMEBASE_FREQ);

    /* cpu-map with per-core subnodes */
    qemu_fdt_add_subnode(ms->fdt, "/cpus/cpu-map");
    qemu_fdt_add_subnode(ms->fdt, "/cpus/cpu-map/cluster0");
    if (num_harts > CANGYAO_RV64_CLUSTER0_HARTS) {
        qemu_fdt_add_subnode(ms->fdt, "/cpus/cpu-map/cluster1");
    }

    for (i = 0; i < num_harts; i++) {
        char cpu_name[64];
        char intc_name[96];
        uint32_t cpu_phandle;
        const char *cluster = (i < CANGYAO_RV64_CLUSTER0_HARTS)
                              ? "cluster0" : "cluster1";
        RISCVCPU *cpu = i < CANGYAO_RV64_CLUSTER0_HARTS
                        ? &s->soc.cluster0.harts[i]
                        : &s->soc.cluster1.harts[i -
                                                 CANGYAO_RV64_CLUSTER0_HARTS];
        g_autofree char *mmu_type = NULL;
        char core_name[64];

        snprintf(cpu_name, sizeof(cpu_name), "/cpus/cpu@%x", i);
        qemu_fdt_add_subnode(ms->fdt, cpu_name);
        cpu_phandle = qemu_fdt_alloc_phandle(ms->fdt);
        qemu_fdt_setprop_cell(ms->fdt, cpu_name, "phandle", cpu_phandle);
        qemu_fdt_setprop_string(ms->fdt, cpu_name, "device_type", "cpu");
        qemu_fdt_setprop_string(ms->fdt, cpu_name, "compatible", "riscv");
        qemu_fdt_setprop_string(ms->fdt, cpu_name, "status", "okay");
        qemu_fdt_setprop_cell(ms->fdt, cpu_name, "reg", i);
        if (cpu->cfg.max_satp_mode != -1) {
            mmu_type = g_strdup_printf("riscv,%s",
                                       satp_mode_str(cpu->cfg.max_satp_mode,
                                                     false));
            qemu_fdt_setprop_string(ms->fdt, cpu_name, "mmu-type", mmu_type);
        }
        riscv_isa_write_fdt(cpu, ms->fdt, cpu_name);
        if (riscv_has_ext(&cpu->env, RVV) && cpu->cfg.vlenb) {
            qemu_fdt_setprop_cell(ms->fdt, cpu_name, "riscv,vlen-bits",
                                  cpu->cfg.vlenb * 8);
        }

        irq = qemu_fdt_alloc_phandle(ms->fdt);
        cpu_intc_phandles[i] = irq;

        snprintf(intc_name, sizeof(intc_name),
                 "%s/interrupt-controller", cpu_name);
        qemu_fdt_add_subnode(ms->fdt, intc_name);
        qemu_fdt_setprop_string(ms->fdt, intc_name, "compatible",
                                "riscv,cpu-intc");
        qemu_fdt_setprop_cell(ms->fdt, intc_name, "#interrupt-cells", 1);
        qemu_fdt_setprop(ms->fdt, intc_name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, intc_name, "phandle", irq);

        /*
         * cpu-map core subnodes. The cpu property must reference the CPU
         * node itself, not its interrupt controller, otherwise the guest
         * cannot resolve the core back to a CPU.
         */
        snprintf(core_name, sizeof(core_name),
                 "/cpus/cpu-map/%s/core%d", cluster, i %
                 CANGYAO_RV64_CLUSTER0_HARTS);
        qemu_fdt_add_subnode(ms->fdt, core_name);
        qemu_fdt_setprop_cell(ms->fdt, core_name, "cpu", cpu_phandle);
    }

    {
        char name[64];
        snprintf(name, sizeof(name), "/memory@%" PRIx64, ram_base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "device_type", "memory");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, ram_base, 2, ram_low_size);
    }

    if (ram_high_size) {
        char name[64];

        snprintf(name, sizeof(name), "/memory@%" PRIx64,
                 (uint64_t)CANGYAO_RV64_RAM_HIGH_BASE);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "device_type", "memory");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, CANGYAO_RV64_RAM_HIGH_BASE,
                                     2, ram_high_size);
    }

    /* ACLINT: per-hart MSWI + MTIMER */
    {
        uint64_t base = memmap[CANGYAO_RV64_ACLINT].base;
        char name[64];
        g_autofree uint32_t *mswi_cells = g_new0(uint32_t, num_harts * 2);
        g_autofree uint32_t *mtimer_cells = g_new0(uint32_t, num_harts * 2);
        uint32_t cells_size = num_harts * 2 * sizeof(uint32_t);

        for (i = 0; i < num_harts; i++) {
            mswi_cells[i * 2 + 0] = cpu_to_be32(cpu_intc_phandles[i]);
            mswi_cells[i * 2 + 1] = cpu_to_be32(3);
            mtimer_cells[i * 2 + 0] = cpu_to_be32(cpu_intc_phandles[i]);
            mtimer_cells[i * 2 + 1] = cpu_to_be32(7);
        }

        snprintf(name, sizeof(name), "/soc/mswi@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "riscv,aclint-mswi");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x4000);
        qemu_fdt_setprop(ms->fdt, name, "interrupts-extended",
                         mswi_cells, cells_size);
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 0);

        {
            uint64_t mtimer_base = base + RISCV_ACLINT_SWI_SIZE;
            snprintf(name, sizeof(name), "/soc/mtimer@%" PRIx64,
                     mtimer_base + 0x7ff8);
            qemu_fdt_add_subnode(ms->fdt, name);
            qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                    "riscv,aclint-mtimer");
            qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                2, mtimer_base + 0x7ff8, 2, 0x8,
                2, mtimer_base, 2, 0x7ff8);
            /*
             * The two windows are the mtime counter and the mtimecmp
             * array, in that order.  Without names a consumer cannot tell
             * which is which.
             */
            qemu_fdt_setprop(ms->fdt, name, "reg-names",
                             "mtime\0mtimecmp", sizeof("mtime\0mtimecmp"));
            qemu_fdt_setprop(ms->fdt, name, "interrupts-extended",
                             mtimer_cells, cells_size);
        }
    }

    /* IMSIC M — per-hart interrupts-extended, msi-controller */
    {
        uint64_t base = memmap[CANGYAO_RV64_IMSIC_M].base;
        char name[64];
        g_autofree uint32_t *imsic_cells = g_new0(uint32_t, num_harts * 2);

        imsic_m_phandle = qemu_fdt_alloc_phandle(ms->fdt);

        for (i = 0; i < num_harts; i++) {
            imsic_cells[i * 2 + 0] = cpu_to_be32(cpu_intc_phandles[i]);
            imsic_cells[i * 2 + 1] = cpu_to_be32(11); /* IRQ_M_EXT */
        }

        snprintf(name, sizeof(name), "/soc/interrupt-controller@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string_array(ms->fdt, name, "compatible",
                                      (char **)&imsic_compat,
                                      ARRAY_SIZE(imsic_compat));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, num_harts * 0x1000);
        qemu_fdt_setprop(ms->fdt, name, "interrupts-extended",
                         imsic_cells, num_harts * 2 * sizeof(uint32_t));
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop(ms->fdt, name, "msi-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#msi-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,num-ids",
                              CANGYAO_RV64_IMSIC_NUM_IDS);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,guest-index-bits", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle", imsic_m_phandle);
    }

    /* IMSIC S — per-hart interrupts-extended, msi-controller */
    {
        uint64_t base = memmap[CANGYAO_RV64_IMSIC_S].base;
        uint32_t guest_size = 1 << CANGYAO_RV64_IMSIC_GUEST_BITS;
        char name[64];
        g_autofree uint32_t *imsic_cells = g_new0(uint32_t, num_harts * 2);

        imsic_s_phandle = qemu_fdt_alloc_phandle(ms->fdt);

        for (i = 0; i < num_harts; i++) {
            imsic_cells[i * 2 + 0] = cpu_to_be32(cpu_intc_phandles[i]);
            imsic_cells[i * 2 + 1] = cpu_to_be32(9); /* IRQ_S_EXT */
        }

        snprintf(name, sizeof(name), "/soc/interrupt-controller@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string_array(ms->fdt, name, "compatible",
                                      (char **)&imsic_compat,
                                      ARRAY_SIZE(imsic_compat));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2,
                                     num_harts * guest_size * 0x1000);
        qemu_fdt_setprop(ms->fdt, name, "interrupts-extended",
                         imsic_cells, num_harts * 2 * sizeof(uint32_t));
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop(ms->fdt, name, "msi-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#msi-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,num-ids",
                              CANGYAO_RV64_IMSIC_NUM_IDS);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,guest-index-bits",
                              CANGYAO_RV64_IMSIC_GUEST_BITS);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle", imsic_s_phandle);
    }

    /* APLIC M — with interrupts-extended, #address-cells, dual compat */
    {
        uint64_t base = memmap[CANGYAO_RV64_APLIC_M].base;
        uint64_t size = memmap[CANGYAO_RV64_APLIC_M].size;
        char name[64];

        aplic_m_phandle = qemu_fdt_alloc_phandle(ms->fdt);
        aplic_s_phandle = qemu_fdt_alloc_phandle(ms->fdt);

        snprintf(name, sizeof(name), "/soc/interrupt-controller@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string_array(ms->fdt, name, "compatible",
                                      (char **)&aplic_compat,
                                      ARRAY_SIZE(aplic_compat));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, size);
        qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 2);
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,num-sources",
                              num_sources);
        qemu_fdt_setprop_cell(ms->fdt, name, "msi-parent", imsic_m_phandle);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,children",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "riscv,delegation",
                               aplic_s_phandle, 0x1,
                               num_sources);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle", aplic_m_phandle);
    }

    /* APLIC S — with interrupts-extended, delegation from M */
    {
        uint64_t base = memmap[CANGYAO_RV64_APLIC_S].base;
        uint64_t size = memmap[CANGYAO_RV64_APLIC_S].size;
        char name[64];

        snprintf(name, sizeof(name), "/soc/interrupt-controller@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string_array(ms->fdt, name, "compatible",
                                      (char **)&aplic_compat,
                                      ARRAY_SIZE(aplic_compat));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, size);
        qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 2);
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "riscv,num-sources",
                              num_sources);
        qemu_fdt_setprop_cell(ms->fdt, name, "msi-parent", imsic_s_phandle);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle", aplic_s_phandle);
    }

    /* ── Peripheral DTB nodes ── */

    /* UART0 */
    {
        uint64_t base = memmap[CANGYAO_RV64_UART0].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/serial@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible", "ns16550a");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "clock-frequency", 3686400);
        qemu_fdt_setprop_cell(ms->fdt, name, "reg-shift", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "reg-io-width", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_UART0_IRQ, 4);
        qemu_fdt_setprop_string(ms->fdt, "/chosen", "stdout-path", name);
        qemu_fdt_setprop_string(ms->fdt, "/aliases", "serial0", name);
    }

    /* UART1-9 */
    for (i = 1; i < CANGYAO_RV64_NUM_UART; i++) {
        char name[64], alias[16];
        uint64_t base = memmap[CANGYAO_RV64_UART1_9].base + (i - 1) * 0x1000;
        snprintf(name, sizeof(name), "/soc/serial@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible", "ns16550a");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "clock-frequency", 3686400);
        qemu_fdt_setprop_cell(ms->fdt, name, "reg-shift", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "reg-io-width", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_UART1_IRQ + i - 1, 4);
        snprintf(alias, sizeof(alias), "serial%u", i);
        qemu_fdt_setprop_string(ms->fdt, "/aliases", alias, name);
    }

    /* I2C0-8 */
    {
        static const uint32_t i2c_irqs[] = {
            CANGYAO_RV64_I2C0_IRQ,
            CANGYAO_RV64_I2C1_IRQ, CANGYAO_RV64_I2C2_IRQ,
            CANGYAO_RV64_I2C3_IRQ, CANGYAO_RV64_I2C4_IRQ,
            CANGYAO_RV64_I2C5_IRQ,
            CANGYAO_RV64_I2C6_IRQ, CANGYAO_RV64_I2C7_IRQ,
            CANGYAO_RV64_I2C8_IRQ,
        };

        for (i = 0; i < 9; i++) {
            uint64_t base;
            char name[64], alias[16];

            if (i == 0) {
                base = memmap[CANGYAO_RV64_I2C0].base;
            } else if (i <= 5) {
                base = memmap[CANGYAO_RV64_I2C1_5].base + (i - 1) * 0x1000;
            } else {
                base = memmap[CANGYAO_RV64_I2C6_8].base + (i - 6) * 0x1000;
            }

            snprintf(name, sizeof(name), "/soc/i2c@%" PRIx64, base);
            qemu_fdt_add_subnode(ms->fdt, name);
            /*
             * imx.i2c implements the i.MX21 programming model.  The binding
             * only accepts "fsl,imx27-i2c" as the first entry of a two-string
             * list closed by that fallback, so emitting it alone describes no
             * binding at all.
             */
            qemu_fdt_setprop(ms->fdt, name, "compatible",
                             "fsl,imx27-i2c\0fsl,imx21-i2c",
                             sizeof("fsl,imx27-i2c\0fsl,imx21-i2c"));
            qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                         2, base, 2, 0x1000);
            qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 1);
            qemu_fdt_setprop_cell(ms->fdt, name, "#size-cells", 0);
            qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                                  aplic_s_phandle);
            qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                                   i2c_irqs[i], 4);
            /*
             * fsl,imx27-i2c requires a clock at index 0: i2c-imx calls
             * devm_clk_get_enabled(dev, NULL) and derives the divider from
             * clk_get_rate().  Naming the SoC apb_pclk here is what the
             * binding demands; the imx.i2c model itself is rate-independent.
             */
            qemu_fdt_setprop_cell(ms->fdt, name, "clocks",
                                  timebase_clk_phandle);
            qemu_fdt_setprop_cell(ms->fdt, name, "clock-frequency", 100000);
            snprintf(alias, sizeof(alias), "i2c%u", i);
            qemu_fdt_setprop_string(ms->fdt, "/aliases", alias, name);
            if (i < 6) {
                char sensor_name[96];

                snprintf(sensor_name, sizeof(sensor_name),
                         "%s/temperature-sensor@48", name);
                qemu_fdt_add_subnode(ms->fdt, sensor_name);
                qemu_fdt_setprop_string(ms->fdt, sensor_name, "compatible",
                                        "ti,tmp105");
                qemu_fdt_setprop_cell(ms->fdt, sensor_name, "reg", 0x48);
            } else if (i == 6) {
                char eeprom_name[96];

                snprintf(eeprom_name, sizeof(eeprom_name),
                         "%s/eeprom@50", name);
                qemu_fdt_add_subnode(ms->fdt, eeprom_name);
                qemu_fdt_setprop_string(ms->fdt, eeprom_name, "compatible",
                                        "atmel,24c02");
                qemu_fdt_setprop_cell(ms->fdt, eeprom_name, "reg", 0x50);
                qemu_fdt_setprop_cell(ms->fdt, eeprom_name, "pagesize", 8);
            } else if (i == 7 && s->soc.pca9552) {
                char led_controller_name[96];
                unsigned int led;

                snprintf(led_controller_name, sizeof(led_controller_name),
                         "%s/led-controller@60", name);
                qemu_fdt_add_subnode(ms->fdt, led_controller_name);
                qemu_fdt_setprop_string(ms->fdt, led_controller_name,
                                        "compatible", "nxp,pca9552");
                qemu_fdt_setprop_cell(ms->fdt, led_controller_name,
                                      "reg", 0x60);
                qemu_fdt_setprop_cell(ms->fdt, led_controller_name,
                                      "#address-cells", 1);
                qemu_fdt_setprop_cell(ms->fdt, led_controller_name,
                                      "#size-cells", 0);
                for (led = 0; led < 4; led++) {
                    char led_name[112];
                    char label[32];

                    snprintf(led_name, sizeof(led_name), "%s/led@%u",
                             led_controller_name, led);
                    snprintf(label, sizeof(label), "cangyao:status%u", led);
                    qemu_fdt_add_subnode(ms->fdt, led_name);
                    qemu_fdt_setprop_cell(ms->fdt, led_name, "reg", led);
                    qemu_fdt_setprop_string(ms->fdt, led_name,
                                            "label", label);
                    qemu_fdt_setprop_cell(ms->fdt, led_name, "type", 1);
                }
            }
        }
    }

    for (i = 0; i < CANGYAO_RV64_NUM_GPIO; i++) {
        gpio_phandles[i] = qemu_fdt_alloc_phandle(ms->fdt);
    }

    /* SPI0-4 */
    for (i = 0; i < 5; i++) {
        uint64_t base = memmap[CANGYAO_RV64_SPI0_4].base + i * 0x1000;
        char name[64], alias[16];
        snprintf(name, sizeof(name), "/soc/spi@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        /* pl022 implements the PrimeCell id registers (id 0x00041022). */
        qemu_fdt_setprop(ms->fdt, name, "compatible",
                         "arm,pl022\0arm,primecell",
                         sizeof("arm,pl022\0arm,primecell"));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "#size-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_SPI0_IRQ + i, 4);
        /*
         * arm,pl022 needs two clocks: spi-pl022 takes index 0 via
         * devm_clk_get_enabled(dev, NULL), and the PrimeCell bus core takes
         * "apb_pclk" (drivers/amba/bus.c).  Both are the SoC apb_pclk.
         */
        qemu_fdt_setprop_cells(ms->fdt, name, "clocks",
                               timebase_clk_phandle, timebase_clk_phandle);
        qemu_fdt_setprop(ms->fdt, name, "clock-names",
                         "sspclk\0apb_pclk", sizeof("sspclk\0apb_pclk"));
        if (i == 0) {
            char flash_name[96];

            qemu_fdt_setprop_cells(ms->fdt, name, "cs-gpios",
                                   gpio_phandles[4], 0, 1);
            qemu_fdt_setprop_cell(ms->fdt, name, "num-cs", 1);
            snprintf(flash_name, sizeof(flash_name), "%s/flash@0", name);
            qemu_fdt_add_subnode(ms->fdt, flash_name);
            qemu_fdt_setprop_string(ms->fdt, flash_name, "compatible",
                                    "jedec,spi-nor");
            qemu_fdt_setprop_cell(ms->fdt, flash_name, "reg", 0);
            qemu_fdt_setprop_cell(ms->fdt, flash_name,
                                  "spi-max-frequency", 5000000);
        }
        snprintf(alias, sizeof(alias), "spi%u", i);
        qemu_fdt_setprop_string(ms->fdt, "/aliases", alias, name);
    }

    /* SPI5 */
    {
        uint64_t base = memmap[CANGYAO_RV64_SPI5].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/spi@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        /* pl022 implements the PrimeCell id registers (id 0x00041022). */
        qemu_fdt_setprop(ms->fdt, name, "compatible",
                         "arm,pl022\0arm,primecell",
                         sizeof("arm,pl022\0arm,primecell"));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "#size-cells", 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_SPI5_IRQ, 4);
        qemu_fdt_setprop_cells(ms->fdt, name, "clocks",
                               timebase_clk_phandle, timebase_clk_phandle);
        qemu_fdt_setprop(ms->fdt, name, "clock-names",
                         "sspclk\0apb_pclk", sizeof("sspclk\0apb_pclk"));
        qemu_fdt_setprop_string(ms->fdt, "/aliases", "spi5", name);
    }

    /* WDT0-4 */
    for (i = 0; i < CANGYAO_RV64_NUM_WDT; i++) {
        uint64_t base = memmap[CANGYAO_RV64_WDT].base + i * 0x1000;
        char name[64];
        /*
         * "watchdog@", not "wdt@": watchdog.yaml constrains $nodename to
         * ^(pmic|timer|watchdog)(@.*|-[0-9]+)?$, and a tree that names a
         * binding is bound by that binding's node name too.
         */
        snprintf(name, sizeof(name), "/soc/watchdog@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        /*
         * cmsdk-apb-watchdog implements the PrimeCell id registers and
         * reports id 0x001bb824, the part number ARM assigned to this
         * watchdog, so the cell has to be discoverable as a PrimeCell.
         */
        qemu_fdt_setprop(ms->fdt, name, "compatible",
                         "arm,cmsdk-apb-watchdog\0arm,primecell",
                         sizeof("arm,cmsdk-apb-watchdog\0arm,primecell"));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_WDT_IRQ + i, 4);
        /*
         * The counter clock is WDOGCLK, driven at the timebase rate above.
         * The second entry is the PrimeCell bus clock the AMBA core looks
         * up by name (drivers/amba/bus.c); without it the cell cannot be
         * described as a PrimeCell at all.  Both are the SoC apb_pclk.
         */
        qemu_fdt_setprop_cells(ms->fdt, name, "clocks",
                               timebase_clk_phandle, timebase_clk_phandle);
        qemu_fdt_setprop(ms->fdt, name, "clock-names",
                         "wdog_clk\0apb_pclk", sizeof("wdog_clk\0apb_pclk"));
    }

    /* Timer0-29 */
    for (i = 0; i < CANGYAO_RV64_NUM_TIMERS; i++) {
        uint64_t base = memmap[CANGYAO_RV64_TIMER].base + i * 0x1000;
        char name[64];
        snprintf(name, sizeof(name), "/soc/timer@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "arm,cmsdk-apb-timer");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_TIMER0_IRQ + i, 4);
        qemu_fdt_setprop_cell(ms->fdt, name, "clocks", timebase_clk_phandle);
        qemu_fdt_setprop_string(ms->fdt, name, "clock-names", "pclk");
    }

    /* GPIO0 */
    {
        uint64_t base = memmap[CANGYAO_RV64_GPIO0].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/gpio@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "sifive,gpio0");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        cangyao_rv64_gpio_fdt_irqs(ms->fdt, name, 0, s->soc.gpio_per_pin);
        /*
         * sifive_soc.gpio drives real gpio lines and per-pin interrupts,
         * so the bank is both a gpio controller and an interrupt
         * controller and must advertise the cell counts for each.
         */
        qemu_fdt_setprop(ms->fdt, name, "gpio-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#gpio-cells", 2);
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 2);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle", gpio_phandles[0]);
    }

    /* GPIO1-4 */
    for (i = 0; i < 4; i++) {
        uint64_t base = memmap[CANGYAO_RV64_GPIO1_4].base + i * 0x1000;
        char name[64];
        snprintf(name, sizeof(name), "/soc/gpio@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "sifive,gpio0");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        cangyao_rv64_gpio_fdt_irqs(ms->fdt, name, i + 1, s->soc.gpio_per_pin);
        qemu_fdt_setprop(ms->fdt, name, "gpio-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#gpio-cells", 2);
        qemu_fdt_setprop(ms->fdt, name, "interrupt-controller", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 2);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle",
                              gpio_phandles[i + 1]);
    }

    /* PWM0-3 */
    for (i = 0; i < 4; i++) {
        uint64_t base = memmap[CANGYAO_RV64_PWM0_3].base + i * 0x1000;
        char name[64];
        snprintf(name, sizeof(name), "/soc/pwm@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "sifive,pwm0");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_PWM0_IRQ + i, 4);
        qemu_fdt_setprop_cell(ms->fdt, name, "clocks", timebase_clk_phandle);
        /*
         * Without #pwm-cells the bank cannot be named by a consumer's
         * pwms = <&pwm N period flags>, so it is not usable as a
         * provider at all.
         */
        qemu_fdt_setprop_cell(ms->fdt, name, "#pwm-cells", 3);
    }

    /* PWM4-15 */
    for (i = 0; i < 12; i++) {
        uint64_t base = memmap[CANGYAO_RV64_PWM4_15].base + i * 0x1000;
        char name[64];
        snprintf(name, sizeof(name), "/soc/pwm@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "sifive,pwm0");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_PWM0_IRQ + 4 + i, 4);
        qemu_fdt_setprop_cell(ms->fdt, name, "clocks", timebase_clk_phandle);
        qemu_fdt_setprop_cell(ms->fdt, name, "#pwm-cells", 3);
    }

    for (i = 0; i < 2; i++) {
        const int map_index[] = {
            CANGYAO_RV64_TSADC,
            CANGYAO_RV64_ADC,
        };
        const int adc_irq[] = {
            CANGYAO_RV64_TSADC_IRQ,
            CANGYAO_RV64_ADC_IRQ,
        };
        uint64_t base = memmap[map_index[i]].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/adc@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "st,stm32f2xx-adc");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               adc_irq[i], 4);
    }

    {
        uint64_t base = memmap[CANGYAO_RV64_RTC].base;
        char name[64];

        snprintf(name, sizeof(name), "/soc/rtc@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop(ms->fdt, name, "compatible",
                         "arm,pl031\0arm,primecell",
                         sizeof("arm,pl031\0arm,primecell"));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2,
                                     memmap[CANGYAO_RV64_RTC].size);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_RTC_IRQ, 4);
        qemu_fdt_setprop_cell(ms->fdt, name, "clocks",
                              timebase_clk_phandle);
        qemu_fdt_setprop_string(ms->fdt, name, "clock-names", "apb_pclk");
    }

    /* DMA0-2 */
    for (i = 0; i < CANGYAO_RV64_NUM_DMA; i++) {
        uint64_t base = memmap[CANGYAO_RV64_DMA0 + i].base;
        char name[64];
        /* dma-controller.yaml constrains $nodename to ^dma-controller(@.*)?$. */
        snprintf(name, sizeof(name), "/soc/dma-controller@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        /* pl330 implements the PrimeCell id registers (id 0x00241330). */
        qemu_fdt_setprop(ms->fdt, name, "compatible",
                         "arm,pl330\0arm,primecell",
                         sizeof("arm,pl330\0arm,primecell"));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base,
                                     2, memmap[CANGYAO_RV64_DMA0 + i].size);
        qemu_fdt_setprop(ms->fdt, name, "dma-coherent", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "#dma-cells", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
            CANGYAO_RV64_DMA0_ABORT_IRQ +
            i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE, 4,
            CANGYAO_RV64_DMA0_EVENT_IRQ +
            i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE, 4,
            CANGYAO_RV64_DMA0_EVENT_IRQ +
            i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE + 1, 4,
            CANGYAO_RV64_DMA0_EVENT_IRQ +
            i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE + 2, 4,
            CANGYAO_RV64_DMA0_EVENT_IRQ +
            i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE + 3, 4,
            CANGYAO_RV64_DMA0_EVENT_IRQ +
            i * CANGYAO_RV64_DMA_IRQ_GROUP_SIZE + 4, 4);
        /*
         * pl330 consumes no clock of its own; the single entry is the
         * PrimeCell bus clock the AMBA core looks up by name
         * (drivers/amba/bus.c), i.e. the SoC apb_pclk.
         */
        qemu_fdt_setprop_cell(ms->fdt, name, "clocks", timebase_clk_phandle);
        qemu_fdt_setprop_string(ms->fdt, name, "clock-names", "apb_pclk");
    }

    /* SDHCI0-2 */
    for (i = 0; i < 3; i++) {
        uint64_t base = memmap[CANGYAO_RV64_SDHCI0 + i].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/mmc@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "arasan,sdhci-8.9a");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_SDHCI0_IRQ + i, 4);
        qemu_fdt_setprop_cells(ms->fdt, name, "clocks",
                               gem_pclk_phandle, gem_pclk_phandle);
        qemu_fdt_setprop(ms->fdt, name, "clock-names",
                         "clk_xin\0clk_ahb", sizeof("clk_xin\0clk_ahb"));
    }

    /* USB0-1 (DWC2) */
    for (i = 0; i < 2; i++) {
        uint64_t base = memmap[CANGYAO_RV64_USB0 + i].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/usb@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible", "snps,dwc2");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base,
                                     2, memmap[CANGYAO_RV64_USB0 + i].size);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_USB0_IRQ + i, 4);
        qemu_fdt_setprop_string(ms->fdt, name, "dr_mode", "host");
    }

    for (i = 0; i < CANGYAO_RV64_NUM_AHCI; i++) {
        uint64_t base = memmap[CANGYAO_RV64_AHCI0 + i].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/ahci@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "generic-ahci");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x10000);
        qemu_fdt_setprop(ms->fdt, name, "dma-coherent", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_AHCI0_IRQ + i, 4);
    }

    /* GEM0-1 */
    for (i = 0; i < CANGYAO_RV64_NUM_GEM; i++) {
        uint64_t base = memmap[CANGYAO_RV64_GEM0 + i].base;
        char name[64], phy_name[96], alias[16];
        uint32_t phy_phandle = qemu_fdt_alloc_phandle(ms->fdt);
        static const char clock_names[] = "pclk\0hclk\0tx_clk\0rx_clk";
        snprintf(name, sizeof(name), "/soc/ethernet@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "cdns,gem");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x4000);
        qemu_fdt_setprop_cell(ms->fdt, name, "interrupt-parent",
                              aplic_s_phandle);
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupts",
                               CANGYAO_RV64_GEM0_IRQ + i, 4);
        qemu_fdt_setprop(ms->fdt, name, "dma-coherent", NULL, 0);
        qemu_fdt_setprop_cells(ms->fdt, name, "clocks",
                               gem_pclk_phandle, gem_pclk_phandle,
                               gem_txrx_clk_phandle, gem_txrx_clk_phandle);
        qemu_fdt_setprop(ms->fdt, name, "clock-names", clock_names,
                         sizeof(clock_names));
        qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "#size-cells", 0);
        /*
         * The machine pins the controller's internal PHY to MDIO address 0
         * (the "phy-addr" property set above) and cadence_gem defaults
         * "phy-connected" to true, so a PHY really does answer on this bus:
         * gem_phy_reset() serves Marvell id 0x0141/0x0CC2.  The node already
         * advertises MDIO child addressing, so describe the child that is
         * there instead of leaving the bus empty.
         *
         * No "phy-mode" is emitted on purpose.  cadence_gem models no link
         * mode -- the RGMII and SGMII symbols in that file are register field
         * definitions with no behaviour behind them -- so any value here
         * would be invented rather than described.
         */
        qemu_fdt_setprop_cell(ms->fdt, name, "phy-handle", phy_phandle);
        snprintf(phy_name, sizeof(phy_name), "%s/ethernet-phy@0", name);
        qemu_fdt_add_subnode(ms->fdt, phy_name);
        qemu_fdt_setprop_cell(ms->fdt, phy_name, "reg", 0x0);
        qemu_fdt_setprop_cell(ms->fdt, phy_name, "phandle", phy_phandle);
        snprintf(alias, sizeof(alias), "ethernet%u", i);
        qemu_fdt_setprop_string(ms->fdt, "/aliases", alias, name);
    }

    /* OTP */
    {
        uint64_t base = memmap[CANGYAO_RV64_OTP].base;
        char name[64];
        snprintf(name, sizeof(name), "/soc/otp@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "sifive,u74-otp");
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
    }

    /* PCIe (GPEX) */
    {
        uint64_t ecam_base = memmap[CANGYAO_RV64_PCIE_ECAM].base;
        uint64_t ecam_size = memmap[CANGYAO_RV64_PCIE_ECAM].size;
        uint64_t mmio32_base = memmap[CANGYAO_RV64_PCIE_MMIO32].base;
        uint64_t mmio32_size = memmap[CANGYAO_RV64_PCIE_MMIO32].size;
        uint64_t mmio_base = memmap[CANGYAO_RV64_PCIE_MMIO].base;
        uint64_t mmio_size = memmap[CANGYAO_RV64_PCIE_MMIO].size;
        uint64_t pio_base = memmap[CANGYAO_RV64_PCIE_PIO].base;
        uint64_t pio_size = memmap[CANGYAO_RV64_PCIE_PIO].size;
        uint32_t pci_irq_phandle = aplic_s_phandle;
        const uint32_t iommu_bdf = PCI_DEVFN(22, 0);
        char name[64];
        char iommu_name[96];
        uint32_t full_irq_map[PCI_NUM_PINS * PCI_NUM_PINS * 7] = {};
        uint32_t *irq_map = full_irq_map;

        snprintf(name, sizeof(name), "/soc/pci@%" PRIx64, ecam_base);
        qemu_fdt_add_subnode(ms->fdt, name);
        qemu_fdt_setprop_string(ms->fdt, name, "compatible",
                                "pci-host-ecam-generic");
        qemu_fdt_setprop_string(ms->fdt, name, "device_type", "pci");
        qemu_fdt_setprop_cell(ms->fdt, name, "#address-cells", 3);
        qemu_fdt_setprop_cell(ms->fdt, name, "#interrupt-cells", 1);
        qemu_fdt_setprop_cell(ms->fdt, name, "#size-cells", 2);
        qemu_fdt_setprop_cell(ms->fdt, name, "linux,pci-domain", 0);
        /*
         * ECAM maps one bus per PCIE_MMCFG_SIZE_MIN (1 MiB), not per 16 MiB:
         * the bus number sits at bits 20-27 of the config address
         * (PCIE_MMCFG_BUS_BIT).  The GPEX bridge decodes the whole 256 MiB
         * window, so the model really does answer for 256 buses and the
         * device tree has to say so.
         */
        qemu_fdt_setprop_cells(ms->fdt, name, "bus-range", 0,
                               ecam_size / PCIE_MMCFG_SIZE_MIN - 1);
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, ecam_base, 2, ecam_size);
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "ranges",
            1, FDT_PCI_RANGE_IOPORT, 2, 0,
            2, pio_base, 2, pio_size,
            1, FDT_PCI_RANGE_MMIO,
            2, mmio32_base, 2, mmio32_base, 2, mmio32_size,
            1, FDT_PCI_RANGE_MMIO_64BIT,
            2, mmio_base, 2, mmio_base, 2, mmio_size);
        qemu_fdt_setprop(ms->fdt, name, "dma-coherent", NULL, 0);
        qemu_fdt_setprop_cell(ms->fdt, name, "msi-parent",
                              imsic_s_phandle);
        if (s->iommu && !s->migration_safe) {
            uint32_t iommu_phandle = qemu_fdt_alloc_phandle(ms->fdt);

            /*
             * The PCI IOMMU intercepts DMA for the whole root bus.  Describe
             * the standard binding and exclude the IOMMU's own requester ID,
             * matching the upstream RISC-V virt contract.
             */
            snprintf(iommu_name, sizeof(iommu_name), "%s/iommu@16,0", name);
            qemu_fdt_add_subnode(ms->fdt, iommu_name);
            qemu_fdt_setprop_string(ms->fdt, iommu_name, "compatible",
                                    "riscv,pci-iommu");
            qemu_fdt_setprop_cell(ms->fdt, iommu_name, "#iommu-cells", 1);
            qemu_fdt_setprop_cell(ms->fdt, iommu_name, "phandle",
                                  iommu_phandle);
            qemu_fdt_setprop_cells(ms->fdt, iommu_name, "reg",
                                   iommu_bdf << 8, 0, 0, 0, 0);
            qemu_fdt_setprop_cells(ms->fdt, name, "iommu-map",
                                   0, iommu_phandle, 0, iommu_bdf,
                                   iommu_bdf + 1, iommu_phandle,
                                   iommu_bdf + 1, 0xffff - iommu_bdf);
        }

        for (j = 0; j < PCI_NUM_PINS; j++) {
            int devfn = j * 0x8;
            int pin;

            for (pin = 0; pin < PCI_NUM_PINS; pin++) {
                int irq_nr = CANGYAO_RV64_PCIE_IRQ +
                             ((pin + PCI_SLOT(devfn)) % PCI_NUM_PINS);

                irq_map[0] = cpu_to_be32(devfn << 8);
                irq_map[3] = cpu_to_be32(pin + 1);
                irq_map[4] = cpu_to_be32(pci_irq_phandle);
                irq_map[5] = cpu_to_be32(irq_nr);
                irq_map[6] = cpu_to_be32(4);
                irq_map += 7;
            }
        }

        qemu_fdt_setprop(ms->fdt, name, "interrupt-map",
                         full_irq_map, sizeof(full_irq_map));
        qemu_fdt_setprop_cells(ms->fdt, name, "interrupt-map-mask",
                               0x1800, 0, 0, 0x7);
    }

    /* SiFive test finisher, plus the reset and poweroff handles it backs */
    {
        uint64_t base = memmap[CANGYAO_RV64_SIFIVE_TEST].base;
        uint32_t test_phandle = qemu_fdt_alloc_phandle(ms->fdt);
        char name[64];

        snprintf(name, sizeof(name), "/soc/test@%" PRIx64, base);
        qemu_fdt_add_subnode(ms->fdt, name);
        /*
         * hw/misc/sifive_test.c registers a single type with no variant
         * property and no version register -- sifive_test_read() returns 0
         * for every offset -- so the model implements test0 and nothing
         * distinguishes a "sifive,test1" part.  Claiming test1, as virt.c
         * does, would describe hardware that is not here.  "syscon" is
         * different: the cell really is a plain MMIO register block, and
         * without it the reboot and poweroff handles below have no regmap
         * to bind to.
         */
        qemu_fdt_setprop(ms->fdt, name, "compatible",
                         "sifive,test0\0syscon",
                         sizeof("sifive,test0\0syscon"));
        qemu_fdt_setprop_sized_cells(ms->fdt, name, "reg",
                                     2, base, 2, 0x1000);
        qemu_fdt_setprop_cell(ms->fdt, name, "phandle", test_phandle);

        /*
         * FINISHER_RESET and FINISHER_PASS are the two commands the finisher
         * actually implements (hw/misc/sifive_test.c:50-51 and :46-48), so
         * the tree exports each one as the syscon consumer that reaches it.
         */
        qemu_fdt_add_subnode(ms->fdt, "/reboot");
        qemu_fdt_setprop_string(ms->fdt, "/reboot", "compatible",
                                "syscon-reboot");
        qemu_fdt_setprop_cell(ms->fdt, "/reboot", "regmap", test_phandle);
        qemu_fdt_setprop_cell(ms->fdt, "/reboot", "offset", 0x0);
        qemu_fdt_setprop_cell(ms->fdt, "/reboot", "value", FINISHER_RESET);

        qemu_fdt_add_subnode(ms->fdt, "/poweroff");
        qemu_fdt_setprop_string(ms->fdt, "/poweroff", "compatible",
                                "syscon-poweroff");
        qemu_fdt_setprop_cell(ms->fdt, "/poweroff", "regmap", test_phandle);
        qemu_fdt_setprop_cell(ms->fdt, "/poweroff", "offset", 0x0);
        qemu_fdt_setprop_cell(ms->fdt, "/poweroff", "value", FINISHER_PASS);
    }
}

/* ── Machine lifecycle ──────────────────────────────────────────── */

static uint64_t cangyao_bootrom_ddr_gate_read(void *opaque, hwaddr offset,
                                              unsigned size)
{
    CangyaoRv64State *s = opaque;

    if (size != 4) {
        return 0;
    }
    switch (offset) {
    case 0x00:
        return CANGYAO_RV64_DDR_GATE_ID;
    case 0x04:
        return s->ddr_ready ? CANGYAO_RV64_DDR_GATE_INIT : 0;
    case 0x08:
        return s->ddr_ready ? 1 : 0;
    default:
        return 0;
    }
}

static void cangyao_bootrom_ddr_gate_write(void *opaque, hwaddr offset,
                                           uint64_t value, unsigned size)
{
    CangyaoRv64State *s = opaque;

    if (size == 4 && offset == 0x04 &&
        value == CANGYAO_RV64_DDR_GATE_INIT && !s->ddr_ready) {
        s->ddr_ready = true;
        memory_region_set_enabled(MACHINE(s)->ram, true);
    }
}

static const MemoryRegionOps cangyao_bootrom_ddr_gate_ops = {
    .read = cangyao_bootrom_ddr_gate_read,
    .write = cangyao_bootrom_ddr_gate_write,
    .endianness = DEVICE_LITTLE_ENDIAN,
    .valid = {
        .min_access_size = 4,
        .max_access_size = 4,
    },
    .impl = {
        .min_access_size = 4,
        .max_access_size = 4,
    },
};

static void cangyao_bootrom_reset(void *opaque)
{
    CangyaoRv64State *s = opaque;
    uint8_t *sram;

    if (!s->soc.bootrom_mode) {
        return;
    }
    sram = memory_region_get_ram_ptr(&s->soc.boot_sram);
    memset(sram + 0x3e000, 0, 0x2000);
    s->ddr_ready = false;
    memory_region_set_enabled(MACHINE(s)->ram, false);
}

static void cangyao_rv64_machine_done(Notifier *notifier, void *opaque)
{
    CangyaoRv64State *s = container_of(notifier, CangyaoRv64State,
                                       machine_done);
    MachineState *ms = MACHINE(s);
    const MemMapEntry *memmap = cangyao_rv64_memmap;
    hwaddr start_addr = memmap[CANGYAO_RV64_RAM].base;
    hwaddr firmware_end_addr = start_addr;
    const char *firmware_name = riscv_default_firmware_name(&s->soc.cluster0);
    uint64_t fdt_load_addr;
    uint64_t kernel_entry = 0;
    uint64_t ram_low_size = MIN(ms->ram_size, CANGYAO_RV64_RAM_LOW_SIZE);
    RISCVBootInfo boot_info;

    if (s->bootrom_file) {
        ssize_t size;

        if (ms->firmware || ms->kernel_filename || ms->initrd_filename ||
            ms->shim_filename || ms->dtb ||
            (ms->kernel_cmdline && ms->kernel_cmdline[0])) {
            error_report("bootrom mode rejects host firmware, kernel, shim, "
                         "initrd, DTB, and append options");
            exit(1);
        }
        if (ms->ram_size < 0x06300000ULL) {
            error_report("bootrom mode requires at least 99 MiB of RAM");
            exit(1);
        }
        size = load_image_mr(s->bootrom_file, &s->soc.rom);
        if (size != (ssize_t)memmap[CANGYAO_RV64_ROM].size) {
            error_report("bootrom '%s' must be exactly 16 KiB",
                         s->bootrom_file);
            exit(1);
        }
        cangyao_rv64_create_fdt(s);
        return;
    }

    if (ms->dtb) {
        ms->fdt = load_device_tree(ms->dtb, &s->fdt_size);
        if (!ms->fdt) {
            error_report("load_device_tree() failed");
            exit(1);
        }
    } else {
        cangyao_rv64_create_fdt(s);
    }

    riscv_boot_info_init(&boot_info, &s->soc.cluster0);

    firmware_end_addr = riscv_find_and_load_firmware(ms, firmware_name,
                                                      &start_addr, NULL);

    if (ms->kernel_filename) {
        vaddr kernel_start_addr;
        kernel_start_addr = riscv_calc_kernel_start_addr(&boot_info,
                                                          firmware_end_addr);
        riscv_load_kernel(ms, &boot_info, kernel_start_addr, true, NULL);
        kernel_entry = boot_info.image_low_addr;
    }

    fdt_load_addr = riscv_compute_fdt_addr(memmap[CANGYAO_RV64_RAM].base,
                                           ram_low_size, ms, &boot_info);
    riscv_load_fdt(fdt_load_addr, ms->fdt);

    riscv_setup_rom_reset_vec(ms, &s->soc.cluster0, start_addr,
                              memmap[CANGYAO_RV64_ROM].base,
                              memmap[CANGYAO_RV64_ROM].size,
                              kernel_entry, fdt_load_addr);
}

static void cangyao_rv64_machine_init(MachineState *machine)
{
    CangyaoRv64State *s = CANGYAO_RV64_MACHINE(machine);
    CangyaoRv64MachineClass *cmc =
        CANGYAO_RV64_MACHINE_GET_CLASS(machine);
    const MemMapEntry *memmap = cangyao_rv64_memmap;
    MemoryRegion *system_memory = get_system_memory();
    Error *err = NULL;

    if (machine->usb_disabled) {
        error_report("usb=off is an invalid option on cangyao-rv64: the SoC "
                     "has fixed native USB controllers");
        exit(1);
    }

    object_initialize_child(OBJECT(machine), "soc", &s->soc,
                            TYPE_CANGYAO_RV64_SOC);
    s->soc.iommu = s->iommu;
    s->soc.migration_safe = s->migration_safe;
    s->soc.emmc = s->emmc;
    s->soc.bootrom_mode = s->bootrom_file != NULL;
    if (s->soc.bootrom_mode && !s->emmc) {
        error_report("bootrom mode requires emmc=on and an SDHCI0 backend");
        exit(1);
    }
    s->soc.pca9552 = cmc->pca9552;
    s->soc.gpio_per_pin = cmc->gpio_per_pin;
    s->soc.management_domain = cmc->management_domain;
    for (unsigned int i = 0; i < CANGYAO_MGMT_NUM_DOMAINS; i++) {
        s->soc.management_firmware[i] = s->management_firmware[i];
    }
    s->soc.audiodev = machine->audiodev;
    if (!s->soc.migration_safe && !s->soc.audiodev) {
        Audiodev *audio = g_new0(Audiodev, 1);

        audio->id = g_strdup("#cangyao-default");
        audio->driver = AUDIODEV_DRIVER_NONE;
        audio_add_default_audiodev(audio, &err);
        if (err) {
            error_report_err(err);
            exit(1);
        }
    }
    if (!qdev_realize(DEVICE(&s->soc), NULL, &err)) {
        error_report_err(err);
        exit(1);
    }

    if (!cmc->ram_banked) {
        memory_region_add_subregion_overlap(system_memory,
                                            memmap[CANGYAO_RV64_RAM].base,
                                            machine->ram, -1);
    } else {
        uint64_t low_size = MIN(machine->ram_size,
                                CANGYAO_RV64_RAM_LOW_SIZE);
        uint64_t high_offset = CANGYAO_RV64_RAM_HIGH_BASE -
                               memmap[CANGYAO_RV64_RAM].base;

        if (low_size) {
            memory_region_init_alias(&s->ram_low, OBJECT(machine),
                                    "cangyao.rv64.ram-low", machine->ram,
                                    0, low_size);
            memory_region_add_subregion_overlap(
                system_memory, memmap[CANGYAO_RV64_RAM].base,
                &s->ram_low, -1);
        }
        if (machine->ram_size > high_offset) {
            memory_region_init_alias(&s->ram_high, OBJECT(machine),
                                    "cangyao.rv64.ram-high", machine->ram,
                                    high_offset,
                                    machine->ram_size - high_offset);
            memory_region_add_subregion_overlap(system_memory,
                                                CANGYAO_RV64_RAM_HIGH_BASE,
                                                &s->ram_high, -1);
        }
    }

    if (s->soc.bootrom_mode) {
        memory_region_init_io(&s->ddr_gate, OBJECT(machine),
                              &cangyao_bootrom_ddr_gate_ops, s,
                              "cangyao.bootrom-ddr-gate",
                              CANGYAO_RV64_DDR_GATE_SIZE);
        memory_region_add_subregion(system_memory,
                                    CANGYAO_RV64_DDR_GATE_BASE,
                                    &s->ddr_gate);
        cangyao_bootrom_reset(s);
        qemu_register_reset(cangyao_bootrom_reset, s);
        error_setg(&s->bootrom_migration_blocker,
                   "migration is disabled in Cangyao bootrom mode");
        if (migrate_add_blocker(&s->bootrom_migration_blocker, &err) < 0) {
            error_report_err(err);
            exit(1);
        }
    }

    s->machine_done.notify = cangyao_rv64_machine_done;
    qemu_add_machine_init_done_notifier(&s->machine_done);
}

static bool cangyao_rv64_machine_get_iommu(Object *obj, Error **errp)
{
    return CANGYAO_RV64_MACHINE(obj)->iommu;
}

static void cangyao_rv64_machine_set_iommu(Object *obj, bool value,
                                           Error **errp)
{
    CANGYAO_RV64_MACHINE(obj)->iommu = value;
}

static bool cangyao_rv64_machine_get_migration_safe(Object *obj, Error **errp)
{
    return CANGYAO_RV64_MACHINE(obj)->migration_safe;
}

static void cangyao_rv64_machine_set_migration_safe(Object *obj, bool value,
                                                    Error **errp)
{
    CANGYAO_RV64_MACHINE(obj)->migration_safe = value;
}

static bool cangyao_rv64_machine_get_emmc(Object *obj, Error **errp)
{
    return CANGYAO_RV64_MACHINE(obj)->emmc;
}

static void cangyao_rv64_machine_set_emmc(Object *obj, bool value,
                                           Error **errp)
{
    CANGYAO_RV64_MACHINE(obj)->emmc = value;
}

static char *cangyao_rv64_machine_get_bootrom(Object *obj, Error **errp)
{
    return g_strdup(CANGYAO_RV64_MACHINE(obj)->bootrom_file);
}

static void cangyao_rv64_machine_set_bootrom(Object *obj, const char *value,
                                              Error **errp)
{
    CangyaoRv64State *s = CANGYAO_RV64_MACHINE(obj);

    g_free(s->bootrom_file);
    s->bootrom_file = g_strdup(value);
}

static char *cangyao_rv64_machine_get_management_firmware(
    Object *obj, unsigned int domain)
{
    return g_strdup(
        CANGYAO_RV64_MACHINE(obj)->management_firmware[domain]);
}

static void cangyao_rv64_machine_set_management_firmware(
    Object *obj, unsigned int domain, const char *value, Error **errp)
{
    CangyaoRv64State *s = CANGYAO_RV64_MACHINE(obj);
    CangyaoRv64MachineClass *cmc = CANGYAO_RV64_MACHINE_GET_CLASS(obj);

    if (!cmc->management_domain) {
        error_setg(errp, "management firmware requires machine version 1.2");
        return;
    }
    g_free(s->management_firmware[domain]);
    s->management_firmware[domain] = g_strdup(value);
}

static char *cangyao_rv64_machine_get_pmu_firmware(Object *obj, Error **errp)
{
    return cangyao_rv64_machine_get_management_firmware(
        obj, CANGYAO_MGMT_PMU);
}

static void cangyao_rv64_machine_set_pmu_firmware(Object *obj,
                                                   const char *value,
                                                   Error **errp)
{
    cangyao_rv64_machine_set_management_firmware(
        obj, CANGYAO_MGMT_PMU, value, errp);
}

static char *cangyao_rv64_machine_get_ddr_firmware(Object *obj, Error **errp)
{
    return cangyao_rv64_machine_get_management_firmware(
        obj, CANGYAO_MGMT_DDR);
}

static void cangyao_rv64_machine_set_ddr_firmware(Object *obj,
                                                   const char *value,
                                                   Error **errp)
{
    cangyao_rv64_machine_set_management_firmware(
        obj, CANGYAO_MGMT_DDR, value, errp);
}

static char *cangyao_rv64_machine_get_npu_firmware(Object *obj, Error **errp)
{
    return cangyao_rv64_machine_get_management_firmware(
        obj, CANGYAO_MGMT_NPU);
}

static void cangyao_rv64_machine_set_npu_firmware(Object *obj,
                                                   const char *value,
                                                   Error **errp)
{
    cangyao_rv64_machine_set_management_firmware(
        obj, CANGYAO_MGMT_NPU, value, errp);
}

static void cangyao_rv64_machine_instance_init(Object *obj)
{
    MachineState *machine = MACHINE(obj);

    machine->usb = true;
    CANGYAO_RV64_MACHINE(obj)->iommu = true;
    CANGYAO_RV64_MACHINE(obj)->migration_safe = false;
}

static void cangyao_rv64_machine_instance_finalize(Object *obj)
{
    CangyaoRv64State *s = CANGYAO_RV64_MACHINE(obj);

    migrate_del_blocker(&s->bootrom_migration_blocker);
    g_free(s->bootrom_file);
    for (unsigned int i = 0; i < CANGYAO_MGMT_NUM_DOMAINS; i++) {
        g_free(s->management_firmware[i]);
    }
}

static void cangyao_rv64_machine_class_init(ObjectClass *klass,
                                            const void *data)
{
    MachineClass *mc = MACHINE_CLASS(klass);
    static const char * const valid_cpu_types[] = {
        TYPE_RISCV_CPU_CANGYAO_BIG,
        NULL,
    };

    mc->desc = "RISC-V Cangyao-RV64 SoC";
    mc->init = cangyao_rv64_machine_init;
    mc->min_cpus = CANGYAO_RV64_NUM_CPUS;
    mc->default_cpus = CANGYAO_RV64_NUM_CPUS;
    mc->max_cpus = CANGYAO_RV64_NUM_CPUS;
    mc->default_cpu_type = TYPE_RISCV_CPU_CANGYAO_BIG;
    mc->valid_cpu_types = valid_cpu_types;
    mc->default_ram_id = "cangyao.rv64.ram";
    mc->default_ram_size = 4 * GiB;
    machine_add_audiodev_property(mc);

    object_class_property_add_bool(klass, "iommu",
                                   cangyao_rv64_machine_get_iommu,
                                   cangyao_rv64_machine_set_iommu);
    object_class_property_set_description(
        klass, "iommu", "Enable the default RISC-V PCI IOMMU endpoint");
    object_class_property_add_bool(klass, "migration-safe",
                                   cangyao_rv64_machine_get_migration_safe,
                                   cangyao_rv64_machine_set_migration_safe);
    object_class_property_set_description(
        klass, "migration-safe",
        "Omit default endpoints whose upstream models block migration");
    object_class_property_add_bool(klass, "emmc",
                                   cangyao_rv64_machine_get_emmc,
                                   cangyao_rv64_machine_set_emmc);
    object_class_property_set_description(
        klass, "emmc", "Use eMMC on native SDHCI0 instead of an SD card");
    object_class_property_add_str(klass, "bootrom",
                                  cangyao_rv64_machine_get_bootrom,
                                  cangyao_rv64_machine_set_bootrom);
    object_class_property_set_description(
        klass, "bootrom",
        "Load a 16 KiB Cangyao BootROM image at physical address zero");
    object_class_property_add_str(klass, "pmu-firmware",
                                  cangyao_rv64_machine_get_pmu_firmware,
                                  cangyao_rv64_machine_set_pmu_firmware);
    object_class_property_add_str(klass, "ddr-firmware",
                                  cangyao_rv64_machine_get_ddr_firmware,
                                  cangyao_rv64_machine_set_ddr_firmware);
    object_class_property_add_str(klass, "npu-firmware",
                                  cangyao_rv64_machine_get_npu_firmware,
                                  cangyao_rv64_machine_set_npu_firmware);
}

static void cangyao_rv64_machine_1_0_class_init(ObjectClass *klass,
                                                const void *data)
{
    MachineClass *mc = MACHINE_CLASS(klass);

    mc->desc = "RISC-V Cangyao-RV64 SoC (version 1.0)";
}

static void cangyao_rv64_machine_1_1_class_init(ObjectClass *klass,
                                                const void *data)
{
    CangyaoRv64MachineClass *cmc = CANGYAO_RV64_MACHINE_CLASS(klass);
    MachineClass *mc = MACHINE_CLASS(klass);

    mc->desc = "RISC-V Cangyao-RV64 SoC (version 1.1)";
    cmc->pca9552 = true;
}

static void cangyao_rv64_machine_1_2_class_init(ObjectClass *klass,
                                                const void *data)
{
    CangyaoRv64MachineClass *cmc = CANGYAO_RV64_MACHINE_CLASS(klass);
    MachineClass *mc = MACHINE_CLASS(klass);

    mc->desc = "RISC-V Cangyao-RV64 SoC (version 1.2)";
    mc->min_cpus = CANGYAO_RV64_NUM_CPUS + CANGYAO_MGMT_NUM_DOMAINS;
    mc->default_cpus = CANGYAO_RV64_NUM_CPUS + CANGYAO_MGMT_NUM_DOMAINS;
    mc->max_cpus = CANGYAO_RV64_NUM_CPUS + CANGYAO_MGMT_NUM_DOMAINS;
    compat_props_add(mc->compat_props, cangyao_rv64_1_2_compat,
                     G_N_ELEMENTS(cangyao_rv64_1_2_compat));
    cmc->pca9552 = true;
    cmc->management_domain = true;
}

static void cangyao_rv64_machine_1_3_class_init(ObjectClass *klass,
                                               const void *data)
{
    CangyaoRv64MachineClass *cmc = CANGYAO_RV64_MACHINE_CLASS(klass);
    MachineClass *mc = MACHINE_CLASS(klass);

    mc->desc = "RISC-V Cangyao-RV64 SoC (version 1.3)";
    mc->alias = "cangyao-rv64";
    compat_props_add(mc->compat_props, cangyao_rv64_1_2_compat,
                     G_N_ELEMENTS(cangyao_rv64_1_2_compat));
    cmc->gpio_per_pin = true;
    cmc->ram_banked = true;
}

static const TypeInfo cangyao_rv64_machine_info = {
    .name = TYPE_CANGYAO_RV64_MACHINE,
    .parent = TYPE_MACHINE,
    .instance_size = sizeof(CangyaoRv64State),
    .class_size = sizeof(CangyaoRv64MachineClass),
    .instance_init = cangyao_rv64_machine_instance_init,
    .instance_finalize = cangyao_rv64_machine_instance_finalize,
    .class_init = cangyao_rv64_machine_class_init,
    .abstract = true,
};

static const TypeInfo cangyao_rv64_machine_1_0_info = {
    .name = TYPE_CANGYAO_RV64_MACHINE_V1_0,
    .parent = TYPE_CANGYAO_RV64_MACHINE,
    .class_init = cangyao_rv64_machine_1_0_class_init,
};

static const TypeInfo cangyao_rv64_machine_1_1_info = {
    .name = TYPE_CANGYAO_RV64_MACHINE_V1_1,
    .parent = TYPE_CANGYAO_RV64_MACHINE,
    .class_init = cangyao_rv64_machine_1_1_class_init,
};

static const TypeInfo cangyao_rv64_machine_1_2_info = {
    .name = TYPE_CANGYAO_RV64_MACHINE_V1_2,
    .parent = TYPE_CANGYAO_RV64_MACHINE,
    .class_init = cangyao_rv64_machine_1_2_class_init,
};

static const TypeInfo cangyao_rv64_machine_1_3_info = {
    .name = TYPE_CANGYAO_RV64_MACHINE_V1_3,
    .parent = TYPE_CANGYAO_RV64_MACHINE_V1_2,
    .class_init = cangyao_rv64_machine_1_3_class_init,
};

static void cangyao_rv64_machine_register_types(void)
{
    type_register_static(&cangyao_rv64_machine_info);
    type_register_static(&cangyao_rv64_machine_1_0_info);
    type_register_static(&cangyao_rv64_machine_1_1_info);
    type_register_static(&cangyao_rv64_machine_1_2_info);
    type_register_static(&cangyao_rv64_machine_1_3_info);
}
type_init(cangyao_rv64_machine_register_types)
