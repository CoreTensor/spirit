# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V ECALL Test
# Verify ECALL triggers trap, saves mepc, sets mcause
.global _start

# CSR addresses
.equ MSTATUS, 0x300
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# Exception codes
.equ EXC_ECALL_MMODE, 11

_start:
    # Set up mtvec to point to trap handler (direct mode)
    la t0, trap_handler
    csrw MTVEC, t0

    # Save expected mepc (address of ecall instruction)
    la t1, ecall_instr

    # Execute ECALL - should trap
ecall_instr:
    ecall

    # Should not reach here
    li a0, 0xDEAD
    j done

.align 2
trap_handler:
    # Verify mcause = 11 (ECALL from M-mode)
    csrr t2, MCAUSE
    li t3, EXC_ECALL_MMODE
    bne t2, t3, fail

    # Verify mepc = address of ecall instruction
    csrr t4, MEPC
    bne t4, t1, fail

    # Pass - trap worked correctly
    li a0, 0x50415353  # "PASS"
    j done

fail:
    li a0, 0x4641494C  # "FAIL"

done:
    # Clear mtvec so next trap doesn't re-enter trap_handler
    csrw MTVEC, zero
    csrw 0x7C0, zero
