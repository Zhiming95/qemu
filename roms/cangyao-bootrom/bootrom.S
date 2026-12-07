.section .text.start,"ax"
.globl _start
.type _start,@function
_start:
    csrr a0, mhartid
    beqz a0, .Lhart0
    slli t0, a0, 6
    li t1, 0x0803f000
    add t0, t0, t1
.Lpark:
    ld t2, 0(t0)
    li t3, 0x4359425252454144
    bne t2, t3, .Lpark
    fence r, rw
    ld a0, 16(t0)
    ld a1, 24(t0)
    ld a2, 32(t0)
    ld t3, 8(t0)
    fence.i
    jr t3
.Lhart0:
    li sp, 0x08033000
    la t0, __data_load
    la t1, __data_start
    la t2, __data_end
.Lcopy_data:
    bgeu t1, t2, .Lclear_bss
    lbu t3, 0(t0)
    sb t3, 0(t1)
    addi t0, t0, 1
    addi t1, t1, 1
    j .Lcopy_data
.Lclear_bss:
    la t0, __bss_start
    la t1, __bss_end
.Lzero_bss:
    bgeu t0, t1, .Lboot
    sb zero, 0(t0)
    addi t0, t0, 1
    j .Lzero_bss
.Lboot:
    call cy_bootrom_main
.Lhalt:
    wfi
    j .Lhalt
.size _start, .-_start
