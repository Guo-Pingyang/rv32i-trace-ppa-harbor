# Each section starts from an independent cold reset.
.section .text.seven
    addi x1,x0,768
    addi x5,x0,85
    addi x10,x0,3
    beq x0,x0,target
    sw x5,0(x1)
target: addi x10,x10,4
    ecall

.section .text.branch
    addi x3,x0,8
    addi x1,x0,0
loop: lw x2,0(x1)
    addi x1,x1,16
    addi x3,x3,-1
    andi x4,x3,1
    addi x7,x7,1
    addi x7,x7,1
    beq x4,x0,join
    addi x10,x10,3
join: addi x10,x10,1
    bne x3,x0,loop
    sw x10,512(x0)
    ecall

.section .text.overlap
    addi x1,x0,768
    lw x3,0(x1)
    addi x4,x0,4
    addi x5,x0,5
    addi x6,x0,6
    addi x7,x0,7
    addi x8,x0,8
    addi x9,x0,9
    addi x10,x0,10
    addi x11,x0,11
    addi x12,x0,12
    addi x13,x0,13
    addi x14,x0,14
    addi x15,x0,15
    add x16,x3,x15
    addi x17,x0,1
    addi x17,x0,2
    add x18,x17,x16
    sw x18,4(x1)
    addi x10,x0,0
    ecall

.section .text.rename
    addi x8,x0,8
loop: addi x1,x8,3
    addi x1,x8,11
    addi x1,x8,17
    beq x0,x0,use
    addi x1,x0,99
use: add x10,x10,x1
    addi x8,x8,-1
    bne x8,x0,loop
    sw x10,516(x0)
    ecall

.section .text.straight
    .rept 24
    addi x10,x10,3
    .endr
    sw x10,520(x0)
    ecall
