# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V WFI + Timer Interrupt Test
# Test 1: WFI stalls pipeline and wakes on timer interrupt
# Test 2: Second WFI — instruction after WFI executes exactly once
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

# CLINT memory-mapped addresses
.equ CLINT_MTIMECMP, 0x02004000
.equ CLINT_MTIME,    0x0200BFF8

# mcause values
.equ MCAUSE_TIMER_INTR, 0x8000000000000007

_start:
    # Set up mtvec to point to trap handler (direct mode)
    la t0, trap_handler
    csrw MTVEC, t0

    # Initialize flags
    li s0, 0                # trap_fired flag
    li s1, 0                # saved mcause

    # Enable machine timer interrupt in mie
    li t0, MIE_MTIE
    csrs MIE, t0

    # ===== Test 1: WFI wake on timer interrupt =====

    # Read current mtime from CLINT
    li t1, CLINT_MTIME
    ld t2, 0(t1)

    # Set mtimecmp to mtime + 5000 (must fire AFTER WFI stalls)
    li t3, 1000
    add t3, t2, t3
    li t1, CLINT_MTIMECMP
    sd t3, 0(t1)

    # Enable global interrupts (MIE in mstatus)
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    # WFI — should stall until timer fires, then take interrupt
    wfi
    nop
    nop

    # Disable global interrupts
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0

    # Check: trap_fired flag
    li t0, 1
    bne s0, t0, fail_no_trap

    # Check: mcause = timer interrupt
    li t0, MCAUSE_TIMER_INTR
    bne s1, t0, fail_wrong_mcause

    # ===== Test 2: Second WFI — instruction after WFI executes once =====

    # Reset flags
    li s0, 0                # trap_fired
    li s2, 0                # post-WFI counter

    # Read current mtime
    li t1, CLINT_MTIME
    ld t2, 0(t1)

    # Set mtimecmp to mtime + 5000
    li t3, 1000
    add t3, t2, t3
    li t1, CLINT_MTIMECMP
    sd t3, 0(t1)

    # Enable global interrupts
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    # WFI — should stall until timer fires
    wfi
    addi s2, s2, 1          # must execute exactly once
    nop

    # Disable global interrupts
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0

    # Check: trap fired
    li t0, 1
    bne s0, t0, fail_no_trap2

    # Check: s2 == 1 (instruction after WFI ran exactly once)
    li t0, 1
    bne s2, t0, fail_bad_count

    # PASS
    li a0, 0x50415353       # "PASS"
    j done

.align 2
trap_handler:
    # Save mcause
    csrr s1, MCAUSE
    # Set trap_fired flag
    li s0, 1
    # Clear timer: mtimecmp = MAX
    li t0, CLINT_MTIMECMP
    li t1, -1
    sd t1, 0(t0)
    nop
    nop
    mret

fail_no_trap:
    li a0, 0x4641494C       # "FAIL"
    li a1, 1                # test 1: trap didn't fire
    j done

fail_wrong_mcause:
    li a0, 0x4641494C       # "FAIL"
    li a1, 2                # test 1: wrong mcause
    mv a2, s1
    j done

fail_no_trap2:
    li a0, 0x4641494C       # "FAIL"
    li a1, 3                # test 2: trap didn't fire
    j done

fail_bad_count:
    li a0, 0x4641494C       # "FAIL"
    li a1, 4                # test 2: wrong post-WFI count
    mv a2, s2
    j done

done:
    # Clean up timing-dependent registers (mtime differs QEMU vs RTL)
    li t2, 0
    li t3, 0
    csrw MTVEC, zero
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0
    csrw 0x7C0, zero
