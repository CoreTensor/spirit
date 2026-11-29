# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V Software Interrupt Test
# Set MSIP bit in mip, enable MIE+MSIE, verify mcause=3
.global _start

# CSR addresses
.equ MSTATUS, 0x300
.equ MIE,     0x304
.equ MIP,     0x344
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# mstatus bits
.equ MSTATUS_MIE, 0x08     # bit 3: global interrupt enable

# mie bits
.equ MIE_MSIE, 0x08        # bit 3: machine software interrupt enable

# mip bits
.equ MIP_MSIP, 0x08        # bit 3: machine software interrupt pending

# mcause for M-mode software interrupt (interrupt bit + cause 3)
.equ MCAUSE_MSI, 0x8000000000000003

_start:
    # Set up trap handler
    la t0, trap_handler
    csrw MTVEC, t0

    li a0, 0                # result marker

    # Enable machine software interrupt in mie
    li t0, MIE_MSIE
    csrs MIE, t0

    # Set MSIP bit in mip (pend the interrupt)
    li t0, MIP_MSIP
    csrs MIP, t0

    # Enable global interrupts — interrupt should fire immediately
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    # Spin briefly (interrupt should fire within a few cycles)
    li t4, 0
    li t5, 100
wait_loop:
    addi t4, t4, 1
    bge t4, t5, fail_timeout
    j wait_loop

after_trap:
    li a0, 0x50415353       # "PASS"
    j done

.align 2
trap_handler:
    # Verify mcause = MSI
    csrr t2, MCAUSE
    li t3, MCAUSE_MSI
    bne t2, t3, fail_wrong_mcause

    # Clear MSIP
    li t0, MIP_MSIP
    csrc MIP, t0

    # Return to after_trap
    la t0, after_trap
    csrw MEPC, t0
    mret

fail_timeout:
    li a0, 0x4641494C       # "FAIL" - timeout
    li a1, 1
    j done

fail_wrong_mcause:
    li a0, 0x4641494C       # "FAIL" - wrong mcause
    li a1, 2
    mv a2, t2               # actual mcause
    j done

done:
    csrw MTVEC, zero
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0
    csrw 0x7C0, zero
