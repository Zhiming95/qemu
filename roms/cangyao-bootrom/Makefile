CROSS_COMPILE ?= /home/user/gill-me/buildroot/output/host/bin/riscv64-linux-
CC := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
SIZE := $(CROSS_COMPILE)size
HOSTCC ?= cc
BUILD ?= ../../build/cangyao-bootrom/firmware

RISCV_FLAGS := -march=rv64imafdc_zicsr_zifencei -mabi=lp64d -mcmodel=medany \
	-msmall-data-limit=0 -ffreestanding -fno-builtin -fno-common \
	-fno-pic -fno-pie -fno-stack-protector -fno-unwind-tables \
	-fno-asynchronous-unwind-tables -ffunction-sections -fdata-sections \
	-O2 -Wall -Wextra -Werror -Wconversion -Wshadow -Wstrict-prototypes
LINK_FLAGS := -nostdlib -static -Wl,--build-id=none -Wl,--gc-sections \
	-Wl,--fatal-warnings

.PHONY: all
all: $(BUILD)/bootrom.bin $(BUILD)/spl.bin $(BUILD)/pack-cangyao-bootrom

$(BUILD):
	mkdir -p $@

$(BUILD)/bootrom.elf: bootrom.S bootrom.c bootrom_support.h \
		bootrom_validate.h bootrom_format.h bootrom.ld | $(BUILD)
	$(CC) $(RISCV_FLAGS) $(LINK_FLAGS) -T bootrom.ld -o $@ bootrom.S bootrom.c

$(BUILD)/bootrom.bin: $(BUILD)/bootrom.elf
	$(OBJCOPY) -O binary $< $@
	test "$$(stat -c %s $@)" -le 16384
	truncate -s 16384 $@
	$(SIZE) $<

$(BUILD)/spl.elf: spl.S spl.c bootrom_support.h bootrom_validate.h \
		bootrom_format.h spl.ld | $(BUILD)
	$(CC) $(RISCV_FLAGS) $(LINK_FLAGS) -T spl.ld -o $@ spl.S spl.c

$(BUILD)/spl.bin: $(BUILD)/spl.elf
	$(OBJCOPY) -O binary $< $@
	$(SIZE) $<

$(BUILD)/pack-cangyao-bootrom: pack.c bootrom_validate.h bootrom_format.h | $(BUILD)
	$(HOSTCC) -std=c11 -D_POSIX_C_SOURCE=200809L -O2 -Wall -Wextra \
		-Werror -Wconversion -Wshadow -Wstrict-prototypes \
		-I. -o $@ pack.c
