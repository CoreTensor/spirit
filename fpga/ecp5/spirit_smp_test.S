# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# SPIRIT 2-core SMP test firmware for ECP5 FPGA
# Exercises: mhartid, shared memory, LR/SC cross-core invalidation, AMO atomics
# Pass = knight rider LED sweep.  Fail = blink test number (a0).
#
# Usage: make docker-synth-spirit-ecp5-smp SPIRIT_BOOT_PROG=spirit_smp_test
#
# LED mapping: LED6..0 = D11..D5 (gpio_out[6:0]).  D12 = heartbeat (HW).
# Fail blink: ~1Hz visible blink.  Progress: test# shown briefly between tests.

.equ MHARTID,     0xF14

# Worker commands
.equ CMD_ECHO,     1
.equ CMD_AMOADD,   2
.equ CMD_AMOSWAP,  3
.equ CMD_SC_BREAK, 4
.equ CMD_EXIT,     0xFF

# Shared memory layout — offsets from s2 (0x80000F00)
.equ OFF_CMD,       0       # word: command code
.equ OFF_ARG,       8       # dword: argument
.equ OFF_RESULT,   16       # dword: result from core 1
.equ OFF_ACK,      24       # word: 1 = done
.equ OFF_CTR,      32       # dword: shared counter (AMO tests)
.equ OFF_LRSC,     40       # dword: LR/SC target

# Delay counts (24 MHz clock, ~2 cycles/iter)
.equ BLINK_DELAY,  6000000  # ~500ms per half-cycle = ~1Hz blink
.equ PROGRESS_DLY, 3000000  # ~250ms progress marker

.section .text
.globl _start
_start:
    # ---- Common setup (both cores) ----
    lui   s1, 0xA0
    slli  s1, s1, 12           # s1 = 0xA0000000 (GPIO base)
    li    a0, 0x7F
    sw    a0, 0x30(s1)         # all LEDs on (boot signal)

    # Shared memory base = 0x80000F00
    lui   s2, 0x80001
    addi  s2, s2, -256         # s2 = 0x80000F00

    # Precompute AMO target addresses
    addi  s3, s2, OFF_CTR      # s3 = &shared_counter
    addi  s4, s2, OFF_LRSC     # s4 = &lr_sc_target

    # Diverge by hart
    csrr  t0, MHARTID
    bnez  t0, core1_entry

    # ---- Core 0: init shared region ----
    sd    zero, OFF_CMD(s2)
    sd    zero, OFF_ARG(s2)
    sd    zero, OFF_RESULT(s2)
    sd    zero, OFF_ACK(s2)
    sd    zero, OFF_CTR(s2)
    sd    zero, OFF_LRSC(s2)
    fence

    # ===========================================================
    # Test 1 — mhartid = 0
    # ===========================================================
    li    a0, 1
    sw    a0, 0x30(s1)         # progress: show test 1
    csrr  t0, MHARTID
    bnez  t0, fail

    # ===========================================================
    # Test 2 — Core 1 alive: shared memory echo
    # ===========================================================
    li    a0, 2
    sw    a0, 0x30(s1)         # progress: show test 2
    li    t0, 0xDEADBEEF
    sd    t0, OFF_ARG(s2)
    fence
    li    t0, CMD_ECHO
    sw    t0, OFF_CMD(s2)
    fence
    jal   ra, wait_ack
    ld    t0, OFF_RESULT(s2)
    li    t1, 0xDEADBEEF
    bne   t0, t1, fail

    # ===========================================================
    # Test 3 — AMO ADD cross-core
    # ===========================================================
    li    a0, 3
    sw    a0, 0x30(s1)         # progress: show test 3
    # Init counter = 100
    li    t0, 100
    sd    t0, OFF_CTR(s2)
    fence
    # Core 1: amoadd +50
    li    t0, 50
    sd    t0, OFF_ARG(s2)
    fence
    li    t0, CMD_AMOADD
    sw    t0, OFF_CMD(s2)
    fence
    jal   ra, wait_ack
    # Old value from core 1 = 100
    ld    t0, OFF_RESULT(s2)
    li    t1, 100
    bne   t0, t1, fail
    # Counter now 150
    ld    t0, OFF_CTR(s2)
    li    t1, 150
    bne   t0, t1, fail
    # Core 0: amoadd +25 → old=150, new=175
    li    t0, 25
    amoadd.d t1, t0, (s3)
    li    t2, 150
    bne   t1, t2, fail         # old value
    ld    t0, 0(s3)
    li    t1, 175
    bne   t0, t1, fail         # new value

    # ===========================================================
    # Test 4 — AMO SWAP cross-core
    # ===========================================================
    li    a0, 4
    sw    a0, 0x30(s1)         # progress: show test 4
    li    t0, 0xAAAA
    sd    t0, OFF_CTR(s2)
    fence
    li    t0, 0xBBBB
    sd    t0, OFF_ARG(s2)
    fence
    li    t0, CMD_AMOSWAP
    sw    t0, OFF_CMD(s2)
    fence
    jal   ra, wait_ack
    # Old value = 0xAAAA
    ld    t0, OFF_RESULT(s2)
    li    t1, 0xAAAA
    bne   t0, t1, fail
    # Counter now 0xBBBB
    ld    t0, OFF_CTR(s2)
    li    t1, 0xBBBB
    bne   t0, t1, fail

    # ===========================================================
    # Test 5a — LR/SC: SC should fail after cross-core write
    # LED pattern: 5 = SC succeeded (should have failed)
    # ===========================================================
    li    a0, 5
    sw    a0, 0x30(s1)         # progress: show test 5
    sd    zero, OFF_LRSC(s2)
    fence
    # LR on lr_sc_target
    lr.d  t0, (s4)
    # Tell core 1 to write to lr_sc_target
    li    t0, CMD_SC_BREAK
    sw    t0, OFF_CMD(s2)
    fence
    jal   ra, wait_ack
    # SC should FAIL (core 1 wrote to reservation set)
    li    t0, 0x42
    sc.d  t1, t0, (s4)
    beqz  t1, fail             # 0 = succeeded (wrong) → blinks 5

    # ===========================================================
    # Test 5b — LR/SC: SC should succeed without interference
    # LED pattern: 15 = SC failed (should have succeeded)
    # ===========================================================
    li    a0, 15
    lr.d  t0, (s4)
    li    t0, 0x99
    sc.d  t1, t0, (s4)
    bnez  t1, fail             # nonzero = failed (wrong) → blinks 15

    # ===========================================================
    # Test 5c — LR/SC: verify stored value
    # LED pattern: 25 = value mismatch
    # ===========================================================
    li    a0, 25
    ld    t0, 0(s4)
    li    t1, 0x99
    bne   t0, t1, fail         # mismatch → blinks 25

    # ===========================================================
    # Test 6 — LR/SC spinlock pattern
    # ===========================================================
    li    a0, 6
    sw    a0, 0x30(s1)         # progress: show test 6
    sd    zero, 0(s4)          # unlock
    fence
    li    t2, 1
spin_lock:
    lr.d  t0, (s4)
    bnez  t0, spin_lock        # wait if locked
    sc.d  t1, t2, (s4)
    bnez  t1, spin_lock        # retry on SC fail
    # Locked — verify
    ld    t0, 0(s4)
    bne   t0, t2, fail
    # Unlock
    sd    zero, 0(s4)
    fence

    # ===========================================================
    # All pass — tell core 1 to exit, then sweep
    # ===========================================================
    li    t0, CMD_EXIT
    sw    t0, OFF_CMD(s2)
    fence
    j     pass_sweep

    # ===========================================================
    # Core 1 — Worker
    # ===========================================================
core1_entry:
    fence
core1_loop:
    fence
    lw    t0, OFF_CMD(s2)
    beqz  t0, core1_loop
    ld    a1, OFF_ARG(s2)      # read argument

    # Dispatch on command
    li    t1, CMD_ECHO
    beq   t0, t1, c1_echo
    li    t1, CMD_AMOADD
    beq   t0, t1, c1_amoadd
    li    t1, CMD_AMOSWAP
    beq   t0, t1, c1_amoswap
    li    t1, CMD_SC_BREAK
    beq   t0, t1, c1_sc_break
    li    t1, CMD_EXIT
    beq   t0, t1, c1_exit
    j     core1_done           # unknown — ignore

c1_echo:
    mv    a3, a1
    j     core1_done

c1_amoadd:
    amoadd.d a3, a1, (s3)
    j     core1_done

c1_amoswap:
    amoswap.d a3, a1, (s3)
    j     core1_done

c1_sc_break:
    li    a3, 0xBE
    sd    a3, 0(s4)            # write to lr_sc_target
    fence
    li    a3, 0                # result unused
    j     core1_done

c1_exit:
c1_wfi:
    wfi
    j     c1_wfi

core1_done:
    sd    a3, OFF_RESULT(s2)
    fence
    li    t0, 1
    sw    t0, OFF_ACK(s2)
    fence
    sw    zero, OFF_CMD(s2)
    j     core1_loop

    # ===========================================================
    # wait_ack — poll OFF_ACK until nonzero, then clear
    # Clobbers: t5, t6.  Preserves: s1-s4, a0.
    # ===========================================================
wait_ack:
    li    t5, 10000000         # timeout
wa_loop:
    fence
    lw    t6, OFF_ACK(s2)
    bnez  t6, wa_done
    addi  t5, t5, -1
    beqz  t5, fail             # timeout
    j     wa_loop
wa_done:
    sw    zero, OFF_ACK(s2)
    fence
    ret

    # ===========================================================
    # ALL PASS — knight rider LED sweep
    # ===========================================================
pass_sweep:
    li    s2, 1
    li    s3, 1
sweep_loop:
    sw    s2, 0x30(s1)
    li    t0, BLINK_DELAY
pd:
    addi  t0, t0, -1
    bnez  t0, pd
    li    t1, 0x40
    beq   s2, t1, go_right
    li    t1, 0x01
    beq   s2, t1, go_left
    j     do_shift
go_right:
    li    s3, -1
    j     do_shift
go_left:
    li    s3, 1
do_shift:
    bltz  s3, do_shr
    slli  s2, s2, 1
    j     sweep_loop
do_shr:
    srli  s2, s2, 1
    j     sweep_loop

    # ===========================================================
    # FAIL — blink test number (a0) on LEDs (~1Hz)
    # ===========================================================
fail:
    sw    a0, 0x30(s1)
fail_loop:
    li    t0, BLINK_DELAY
fd1:
    addi  t0, t0, -1
    bnez  t0, fd1
    sw    zero, 0x30(s1)
    li    t0, BLINK_DELAY
fd2:
    addi  t0, t0, -1
    bnez  t0, fd2
    sw    a0, 0x30(s1)
    j     fail_loop
