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

