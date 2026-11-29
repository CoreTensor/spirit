# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V Interrupt Masking Test
# Verify mstatus.MIE=0 prevents trap delivery, MIE=1 enables it
.global _start

# CSR addresses
.equ MSTATUS, 0x300
.equ MIE,     0x304
.equ MIP,     0x344
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# Bits
.equ MSTATUS_MIE, 0x08
.equ MIE_MSIE,    0x08
.equ MIP_MSIP,    0x08
.equ MCAUSE_MSI,  0x8000000000000003

_start:
    # Set up trap handler
    la t0, trap_handler
    csrw MTVEC, t0

    li a0, 0                # phase tracker
    li a4, 0                # trap count

    # Enable machine software interrupt in mie
    li t0, MIE_MSIE
    csrs MIE, t0

    # Set MSIP (pend the interrupt)
    li t0, MIP_MSIP
    csrs MIP, t0

    # Phase 1: MIE=0, spin — should NOT trap
    li t4, 0
    li t5, 50
spin_masked:
    addi t4, t4, 1
    bge t4, t5, phase1_done
    j spin_masked

phase1_done:
    # Verify no trap happened
    bne a4, zero, fail_trapped_masked

    # Phase 2: Enable MIE — interrupt should fire immediately
    li a0, 2                # phase marker
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    # Spin briefly
    li t4, 0
    li t5, 100
spin_enabled:
    addi t4, t4, 1
    bge t4, t5, fail_timeout
    j spin_enabled

after_trap:
    # Verify trap happened exactly once
    li t0, 1
    bne a4, t0, fail_count

    li a0, 0x50415353       # "PASS"
    j done

.align 2
trap_handler:
    addi a4, a4, 1          # increment trap count

    # Clear MSIP
    li t0, MIP_MSIP
    csrc MIP, t0

    # Return to after_trap
    la t0, after_trap
    csrw MEPC, t0
    mret

fail_trapped_masked:
    li a0, 0x4641494C       # "FAIL" - trapped while masked
    li a1, 1
    j done

fail_timeout:
    li a0, 0x4641494C       # "FAIL" - timeout
    li a1, 2
    j done

fail_count:
    li a0, 0x4641494C       # "FAIL" - wrong trap count
    li a1, 3
    mv a2, a4
    j done

done:
    csrw MTVEC, zero
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0
    csrw 0x7C0, zero
