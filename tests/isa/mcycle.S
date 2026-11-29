# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V mcycle counter test
# Verify mcycle increments over a spin loop
.global _start

.equ MCYCLE, 0xB00

_start:
    csrr s0, MCYCLE            # before

    li   t0, 50
1:
    addi t0, t0, -1
    bnez t0, 1b

    csrr s1, MCYCLE            # after

    sub  a0, s1, s0
    # delta must be > 50 (at least one cycle per loop iteration)
    li   t0, 50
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
