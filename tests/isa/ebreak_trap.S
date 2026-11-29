# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V EBREAK Trap Test
# Set mtvec, execute ebreak, verify mcause==3, advance mepc+4, mret
.global _start

# CSR addresses
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# Exception codes
.equ EXC_BREAKPOINT, 3

_start:
    # Set up mtvec to point to trap handler (direct mode)
    la t0, trap_handler
    csrw MTVEC, t0

    # Save expected mepc (address of ebreak instruction)
    la t1, ebreak_instr

    # Execute EBREAK - should trap
ebreak_instr:
    ebreak

    # Return here after mret
    # Verify trap handler set PASS
    li t0, 0x50415353
    bne a0, t0, fail
    j done

.align 2
trap_handler:
    # Verify mcause = 3 (breakpoint)
    csrr t2, MCAUSE
    li t3, EXC_BREAKPOINT
    bne t2, t3, fail

    # Verify mepc = address of ebreak instruction
    csrr t4, MEPC
    bne t4, t1, fail

    # Pass - trap worked correctly
    li a0, 0x50415353      # "PASS"

    # Advance mepc past ebreak (4 bytes for 32-bit ebreak encoding)
    addi t4, t4, 4
    csrw MEPC, t4

    # NOPs to ensure writes commit before mret flush
    addi zero, zero, 0
    addi zero, zero, 0
    mret

fail:
    li a0, 0x4641494C      # "FAIL"

done:
    csrw MTVEC, zero
    csrw 0x7C0, zero
