# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V LR.W / SC.W Test
.global _start
_start:
    lr.w a0, 0(zero)      # Load reserved word
    sc.w a1, a0, 0(zero)  # Store conditional word
    # a1 should be 0 (success)
    csrw 0x7C0, zero