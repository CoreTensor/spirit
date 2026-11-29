# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V Vectored mtvec Test
# Test 1: Vectored mode — timer interrupt dispatches to BASE + 4*cause
# Test 2: Vectored mode — ecall goes to BASE (exception, not vectored)
# Test 3: Direct mode — timer interrupt goes to BASE
.global _start

# CSR addresses
.equ MSTATUS, 0x300
.equ MIE,     0x304
.equ MTVEC,   0x305
.equ MEPC,    0x341
.equ MCAUSE,  0x342

# mstatus bits
.equ MSTATUS_MIE,  0x08

# mie bits
.equ MIE_MTIE,     0x80

# CLINT memory-mapped addresses
.equ CLINT_MTIMECMP, 0x02004000
.equ CLINT_MTIME,    0x0200BFF8

_start:
    # Initialize
    li s0, 0                # trap_fired flag
    li s1, 0                # saved mcause

    # Disable timer (mtimecmp = MAX)
    li t0, CLINT_MTIMECMP
    li t1, -1
    sd t1, 0(t0)

    # Enable MTIE
    li t0, MIE_MTIE
    csrs MIE, t0

    # ===== Test 1: Vectored mtvec — timer interrupt =====

    # Set vectored mtvec
    la t0, vector_table
    ori t0, t0, 1            # mode = 1 (vectored)
    csrw MTVEC, t0

    # Read mtime
    li t1, CLINT_MTIME
    ld t2, 0(t1)

    # Arm timer: mtimecmp = mtime + 1000
    li t3, 1000
    add t3, t2, t3
    li t1, CLINT_MTIMECMP
    sd t3, 0(t1)

    # Enable global MIE
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    wfi
    nop
    nop

    # Disable MIE
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0

    # Check: trap fired
    li t0, 1
    bne s0, t0, fail_t1_no_trap
    # Check: mcause = interrupt + timer (0x8000000000000007)
    li t0, -1
    srli t0, t0, 1           # 0x7FFF...FFFF
    and t0, s1, t0           # clear bit 63
    li t1, 7
    bne t0, t1, fail_t1_cause
    srli t0, s1, 63
    beqz t0, fail_t1_cause

    # ===== Test 2: Vectored mtvec — ecall =====

    li s0, 0
    li s1, 0

    # mtvec still vectored from test 1
    # Disable timer
    li t0, CLINT_MTIMECMP
    li t1, -1
    sd t1, 0(t0)

    # Enable MIE
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    ecall
    nop

    li t0, MSTATUS_MIE
    csrc MSTATUS, t0

    # Check: trap fired
    li t0, 1
    bne s0, t0, fail_t2_no_trap
    # Check: mcause = 11 (ecall from M-mode), bit 63 = 0
    andi t0, s1, 0x1F
    li t1, 11
    bne t0, t1, fail_t2_cause
    srli t0, s1, 63
    bnez t0, fail_t2_cause

    # ===== Test 3: Direct mtvec — timer interrupt =====

    li s0, 0
    li s1, 0

    # Switch to direct mode
    la t0, direct_handler
    csrw MTVEC, t0

    # Read mtime
    li t1, CLINT_MTIME
    ld t2, 0(t1)

    # Arm timer
    li t3, 1000
    add t3, t2, t3
    li t1, CLINT_MTIMECMP
    sd t3, 0(t1)

    # Enable MIE
    li t0, MSTATUS_MIE
    csrs MSTATUS, t0

    wfi
    nop
    nop

    li t0, MSTATUS_MIE
    csrc MSTATUS, t0

    # Check: trap fired
    li t0, 1
    bne s0, t0, fail_t3_no_trap
    # Check: mcause = interrupt + timer
    andi t0, s1, 0xF
    li t1, 7
    bne t0, t1, fail_t3_cause
    srli t0, s1, 63
    beqz t0, fail_t3_cause

    # PASS
    li a0, 0x50415353       # "PASS"
    j done

    # ===== Vector table =====
    .align 2
vector_table:
    j     vec_exc_handler    # cause 0: exceptions
    j     done               # cause 1
    j     done               # cause 2
    j     done               # cause 3
    j     done               # cause 4
    j     done               # cause 5
    j     done               # cause 6
    j     vec_timer_handler  # cause 7: machine timer
    j     done               # cause 8
    j     done               # cause 9
    j     done               # cause 10
    j     done               # cause 11

vec_timer_handler:
    csrr  s1, MCAUSE
    li    s0, 1
    li    t0, CLINT_MTIMECMP
    li    t1, -1
    sd    t1, 0(t0)
    nop
    nop
    mret

vec_exc_handler:
    csrr  s1, MCAUSE
    li    s0, 1
    csrr  t0, MEPC
    addi  t0, t0, 4
    csrw  MEPC, t0
    mret

    .align 2
direct_handler:
    csrr  s1, MCAUSE
    li    s0, 1
    li    t0, CLINT_MTIMECMP
    li    t1, -1
    sd    t1, 0(t0)
    nop
    nop
    mret

fail_t1_no_trap:
    li a0, 0x4641494C
    li a1, 1
    j done
fail_t1_cause:
    li a0, 0x4641494C
    li a1, 2
    mv a2, s1
    j done
fail_t2_no_trap:
    li a0, 0x4641494C
    li a1, 3
    j done
fail_t2_cause:
    li a0, 0x4641494C
    li a1, 4
    mv a2, s1
    j done
fail_t3_no_trap:
    li a0, 0x4641494C
    li a1, 5
    j done
fail_t3_cause:
    li a0, 0x4641494C
    li a1, 6
    mv a2, s1
    j done

done:
    # Clean up
    li t2, 0
    li t3, 0
    csrw MTVEC, zero
    li t0, MSTATUS_MIE
    csrc MSTATUS, t0
    csrw 0x7C0, zero
