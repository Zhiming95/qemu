.section .text.start,"ax"
.globl _spl_start
.type _spl_start,@function
_spl_start:
    li sp, 0x0803b000
    la t0, __bss_start
    la t1, __bss_end
.Lclear_bss:
    bgeu t0, t1, .Lcall_main
    sd zero, 0(t0)
    addi t0, t0, 8
    j .Lclear_bss
.Lcall_main:
    call cy_spl_main
.Lhalt:
    wfi
    j .Lhalt
.size _spl_start, .-_spl_start
