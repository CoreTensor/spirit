# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V MRET Test
# Verify MRET restores MIE from MPIE and returns to mepc
.global _start

# CSR addresses
.equ MSTATUS, 0x300
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# mstatus bits
.equ MSTATUS_MIE,  0x08    # bit 3
.equ MSTATUS_MPIE, 0x80    # bit 7

# Exception codes
.equ EXC_ECALL_MMODE, 11

_start:
    # Set up mtvec to point to trap handler (direct mode)
    la t0, trap_handler
    csrw MTVEC, t0

    # Enable interrupts (set MIE bit in mstatus)
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    # Verify MIE is set before ECALL
    csrr t0, MSTATUS
    andi t0, t0, MSTATUS_MIE
    beqz t0, fail           # MIE should be 1

    # Save return address for after MRET
    la t6, after_mret

    # Execute ECALL - should trap
ecall_instr:
    ecall

    # Should not reach here
    li a0, 0xDEAD
    j done

after_mret:
    # Verify MIE is restored after MRET (should be 1 again)
    csrr t0, MSTATUS
    andi t0, t0, MSTATUS_MIE
    beqz t0, fail           # MIE should be restored to 1

    # Pass - MRET worked correctly
    li a0, 0x50415353       # "PASS"
    j done

.align 2
trap_handler:
    # In trap handler: MIE should be 0, MPIE should be 1

    # Verify MIE = 0 in trap (use t2 for read, t3 for check)
    csrr t2, MSTATUS
    andi t3, t2, MSTATUS_MIE
    bnez t3, fail           # MIE should be 0

    # Verify MPIE = 1 in trap
    andi t3, t2, MSTATUS_MPIE
    beqz t3, fail           # MPIE should be 1

    # Clear t2 to avoid mstatus upper bits mismatch with QEMU
    li t2, 0

    # Verify mcause = 11 (ECALL from M-mode)
    csrr t4, MCAUSE
    li t5, EXC_ECALL_MMODE
    bne t4, t5, fail

    # Set mepc to after_mret (skip ecall and continue)
    csrw MEPC, t6

    # Execute MRET - should return to after_mret with MIE restored
    mret

fail:
    li a0, 0x4641494C       # "FAIL"

done:
    # Clear mtvec so next trap doesn't re-enter trap_handler
    csrw MTVEC, zero
    csrw 0x7C0, zero
