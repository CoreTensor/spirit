# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V minstret counter test
# Verify minstret increments over known instruction count
.global _start

.equ MINSTRET, 0xB02

_start:
    csrr s0, MINSTRET          # before
    nop                        # 1
    nop                        # 2
    nop                        # 3
    nop                        # 4
    nop                        # 5
    nop                        # 6
    nop                        # 7
    nop                        # 8
    nop                        # 9
    nop                        # 10
    csrr s1, MINSTRET          # after

    sub  a0, s1, s0
    # delta must be >= 10
    li   t0, 10
    blt  a0, t0, fail

    li   a0, 0x50415353        # PASS
    j    done

fail:
    li   a0, 0x4641494C        # FAIL

done:
    # Clear timing-dependent regs (differ QEMU vs RTL)
    li   s0, 0
    li   s1, 0
    li   t0, 0
    csrw 0x7C0, zero
