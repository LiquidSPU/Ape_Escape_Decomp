.set noreorder
.set noat
.text
.section .t_8005ECCC,"ax"
Pad_DebugGraph_8005ECCC:
    addiu $sp, $sp, -16
    sw $ra, 12($sp)

    lui $t0, 0x800E
    addiu $t0, $t0, 0x53E0
    lw $t1, 0x158($t0)
    lw $t2, 0x160($t0)

    lui $t3, 0x800C
    addiu $t3, $t3, -0xFE0
    lhu $t4, 0($t3)
    bnez $t4, call_run
    nop

    andi $t5, $t1, 0x0103
    li $t6, 0x0103
    bne $t5, $t6, call_run
    nop

    and $t5, $t1, $t2
    andi $t5, $t5, 0x0100
    beqz $t5, call_run
    nop

    jal DebugMenu_Open_8005C9D4
    nop

call_run:
    jal DebugMenu_Run_8007D590
    nop

    lw $ra, 12($sp)
    addiu $sp, $sp, 16
    jr $ra
    nop
.org 652
