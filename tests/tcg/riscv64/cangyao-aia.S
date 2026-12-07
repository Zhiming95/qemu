/* SPDX-License-Identifier: GPL-2.0-or-later */
.option norvc
.option norelax
#ifdef SUPERVISOR
#define ISELECT 0x150
#define IREG 0x151
#define TOPEI 0x15c
#define XIP sip
#define XIE sie
#define XSTATUS sstatus
#define XTVEC stvec
#define XCAUSE scause
#define EXT_MASK 0x200
#define GLOBAL_IE 2
#define EXT_CAUSE 0x8000000000000009
#define APLIC_BASE 0x0d080000
#else
#define ISELECT 0x350
#define IREG 0x351
#define TOPEI 0x35c
#define XIP mip
#define XIE mie
#define XSTATUS mstatus
#define XTVEC mtvec
#define XCAUSE mcause
#define EXT_MASK 0x800
#define GLOBAL_IE 8
#define EXT_CAUSE 0x800000000000000b
#define APLIC_BASE 0x0d000000
#endif
.section .text
.globl _start
_start:
    csrr a0, mhartid
    la s0, handshake
    la t0, fail
    csrw mtvec, t0
    csrw mie, zero
    li t0, 0x70
    csrw ISELECT, t0
    li t0, 1
    csrw IREG, t0
    li t0, 0xc0
    csrw ISELECT, t0
    csrw IREG, zero
    beqz a0, sender
    li t0, 1
    beq a0, t0, receiver
park:
    wfi
    j park

sender:
    lw t0, 0(s0)
    beqz t0, sender
    fence rw, rw
    la a1, ready_message
    jal ra, puts
    li t0, 0x0d001bc0
    li t1, 0xc000
    sw t1, 0(t0)
    li t1, 0x3000
    sw t1, 4(t0)
#ifdef SUPERVISOR
    li t0, 0x0d001bc8
    li t1, 0xc080
    sw t1, 0(t0)
    li t1, 3 << 20
    sw t1, 4(t0)
    li t0, 0x0d000270
    li t1, 0x400
#ifdef WRONG_CHILD
    ori t1, t1, 1
#endif
    sw t1, 0(t0)
#endif
    li t0, APLIC_BASE + 0x270
    li t1, 6
    sw t1, 0(t0)
    li t0, APLIC_BASE + 0x3270
#ifdef WRONG_HART
    li t1, 7
#else
    li t1, (1 << 18) | 7
#endif
    sw t1, 0(t0)
    li t0, APLIC_BASE
    li t1, 0x100
    sw t1, 0(t0)
    li t0, 0xfd890001
    li t1, 2
    sb t1, 0(t0)
    li t0, APLIC_BASE + 0x1c10
    lw t1, 0(t0)
    li t2, 1 << 28
    and t1, t1, t2
#ifdef WRONG_CHILD
    bnez t1, fail
#else
    bne t1, t2, fail
#endif
    lw t1, 4(s0)
    bnez t1, fail
#ifndef MASK_SOURCE
    li t0, APLIC_BASE + 0x1edc
    li t1, 156
    sw t1, 0(t0)
#endif
wait_pending:
    lw t0, 4(s0)
    beqz t0, wait_pending
    fence rw, rw
    li t0, 0x80
    csrw ISELECT, t0
    csrr t0, IREG
    andi t0, t0, 128
    bnez t0, fail
    li t0, 0xfd890001
    sb zero, 0(t0)
#ifdef MIGRATION
    li t0, 1
    fence rw, rw
    sw t0, 16(s0)
wait_migration:
    lw t0, 24(s0)
    beqz t0, wait_migration
    fence rw, rw
#endif
    li t0, 1
    fence rw, rw
    sw t0, 8(s0)
wait_claim:
    lw t0, 12(s0)
    beqz t0, wait_claim
    fence rw, rw
    la a1, pass_message
    jal ra, puts
#ifdef MIGRATION
    li t0, 1
    fence rw, rw
    sw t0, 20(s0)
    j park
#endif
    li t0, 0xff800000
    li t1, 0x5555
    sw t1, 0(t0)
    j park

receiver:
    la t0, trap
    csrw XTVEC, t0
#ifdef SUPERVISOR
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    li t0, EXT_MASK
    csrw mideleg, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    la t0, receiver_supervisor
    csrw mepc, t0
    mret
receiver_supervisor:
#endif
    li t0, 1
    fence rw, rw
    sw t0, 0(s0)
    li t0, 0x80
    csrw ISELECT, t0
wait_eip:
    csrr t0, IREG
    andi t0, t0, 128
    beqz t0, wait_eip
    csrr t0, XIP
    li t1, EXT_MASK
    and t0, t0, t1
    bnez t0, fail
    li t0, 1
    fence rw, rw
    sw t0, 4(s0)
wait_unmask:
    lw t0, 8(s0)
    beqz t0, wait_unmask
    fence rw, rw
    li t0, 0x80
    csrw ISELECT, t0
    csrr t0, IREG
    andi t0, t0, 128
    beqz t0, fail
    li t0, 0xc0
    csrw ISELECT, t0
    li t0, 128
    csrw IREG, t0
    li t0, EXT_MASK
    csrw XIE, t0
    csrsi XSTATUS, GLOBAL_IE
    j park

.balign 4
trap:
#ifdef SUPERVISOR
    csrr t0, sstatus
    andi t0, t0, 0x100
    beqz t0, fail
#endif
    csrr t0, XCAUSE
    li t1, EXT_CAUSE
    bne t0, t1, fail
    csrrw t0, TOPEI, zero
    li t1, (7 << 16) | 7
    bne t0, t1, fail
    csrr t0, TOPEI
    bnez t0, fail
    li t0, 0x80
    csrw ISELECT, t0
    csrr t0, IREG
    andi t0, t0, 128
    bnez t0, fail
    csrr t0, XIP
    li t1, EXT_MASK
    and t0, t0, t1
    bnez t0, fail
    li t0, 1
    fence rw, rw
    sw t0, 12(s0)
    j park

.balign 4
fail:
    li t0, 0xff800000
    li t1, 0x13333
    sw t1, 0(t0)
    j park

puts:
    li t0, 0xfd890000
1:
    lbu t1, 0(a1)
    beqz t1, 2f
    sb t1, 0(t0)
    addi a1, a1, 1
    j 1b
2:
    ret

.section .rodata
ready_message:
    .asciz "CANGYAO_AIA_READY\n"
pass_message:
#ifdef SUPERVISOR
    .asciz "CANGYAO_AIA_S_HART1_CLAIM7_CLEAR_PASS\n"
#else
    .asciz "CANGYAO_AIA_HART1_CLAIM7_CLEAR_PASS\n"
#endif

.section .data
.balign 16
handshake:
    .word 0, 0, 0, 0, 0, 0, 0
