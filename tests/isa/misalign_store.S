# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V Misaligned Store Test
# Verify misaligned SW triggers trap with mcause=6 (store address misaligned)
.global _start

# CSR addresses
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342
.equ MTVAL,   0x343

# Exception codes
.equ EXC_STORE_MISALIGN, 6

_start:
    la t0, trap_handler
    csrw MTVEC, t0

    # Set up misaligned address
    li a1, 0x80001003

    # Save expected mepc
    la t1, store_instr

    # Value to store
    li t6, 0xDEADBEEF

    # Execute misaligned store - should trap
store_instr:
    sw t6, 0(a1)

    # Return here after mret
    j done

.align 2
trap_handler:
    # Verify mcause = 6 (store address misaligned)
    csrr t2, MCAUSE
    li t3, EXC_STORE_MISALIGN
    bne t2, t3, fail

    # Verify mepc = address of faulting instruction
    csrr t4, MEPC
    bne t4, t1, fail

    # Verify mtval = faulting address
    csrr t5, MTVAL
    bne t5, a1, fail

    # Pass
    li a0, 0x50415353      # "PASS"
    # Skip past faulting instruction (reuse t4 from csrr above)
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
