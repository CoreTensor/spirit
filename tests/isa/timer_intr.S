# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V Timer Interrupt Test
# Verify machine timer interrupt triggers trap via CLINT
.global _start

# CSR addresses
.equ MSTATUS, 0x300
.equ MIE,     0x304
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# mstatus bits
.equ MSTATUS_MIE,  0x08    # bit 3: global interrupt enable

# mie bits
.equ MIE_MTIE,     0x80    # bit 7: machine timer interrupt enable

# CLINT memory-mapped addresses (SiFive standard)
.equ CLINT_BASE,   0x02000000
.equ CLINT_MTIMECMP, 0x02004000
.equ CLINT_MTIME,    0x0200BFF8

# mcause values
# For interrupts: bit 63 = 1, cause = 7 for timer
.equ MCAUSE_TIMER_INTR, 0x8000000000000007

_start:
    # Set up mtvec to point to trap handler (direct mode)
    la t0, trap_handler
    csrw MTVEC, t0

    # Initialize result to "running" marker
    li a0, 0

    # Enable machine timer interrupt in mie
    li t0, MIE_MTIE
    csrs MIE, t0

    # Verify MTIE is set
    csrr t0, MIE
    andi t0, t0, MIE_MTIE
    beqz t0, fail_mtie_not_set

    # Read current mtime from CLINT
    li t1, CLINT_MTIME
    ld t2, 0(t1)

    # Set mtimecmp to mtime + 10 (trigger interrupt soon)
    addi t3, t2, 10
    li t1, CLINT_MTIMECMP
    sd t3, 0(t1)

    # Enable global interrupts (MIE in mstatus) - this should trigger interrupt
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    # Spin waiting for interrupt (limit iterations to avoid infinite loop)
    li t4, 0            # counter
    li t5, 1000         # max iterations
wait_loop:
    addi t4, t4, 1
    bge t4, t5, fail_timeout
    j wait_loop

    # Should not reach here - interrupt should have fired
    j fail_no_interrupt

after_trap:
    # If we get here, interrupt was handled successfully
    li a0, 0x50415353       # "PASS"
    j done

.align 2
trap_handler:
    # Verify mcause indicates timer interrupt
    csrr t2, MCAUSE
    li t3, MCAUSE_TIMER_INTR
    bne t2, t3, fail_wrong_mcause

    # Clear timer interrupt by setting mtimecmp to max value
    li t0, CLINT_MTIMECMP
    li t1, -1               # 0xFFFFFFFFFFFFFFFF
    sd t1, 0(t0)

    # Set mepc to after_trap (return to success path)
    la t0, after_trap
    csrw MEPC, t0

    # Return from trap
    mret

fail_mtie_not_set:
    li a0, 0x4641494C       # "FAIL" - MTIE not set
    li a1, 1
    j done

fail_timeout:
    li a0, 0x4641494C       # "FAIL" - timeout
    li a1, 2
    j done

fail_no_interrupt:
    li a0, 0x4641494C       # "FAIL" - no interrupt
    li a1, 3
    j done

fail_wrong_mcause:
    li a0, 0x4641494C       # "FAIL" - wrong mcause
    li a1, 4
    # Store actual mcause for debugging
    mv a2, t2
    j done

done:
    # Clear mtvec
    csrw MTVEC, zero
    # Disable global interrupts
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0
    csrw 0x7C0, zero
