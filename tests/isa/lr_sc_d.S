# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V LR.D / SC.D Test
.global _start
_start:
    lr.d a0, 0(zero)      # Load reserved doubleword
    sc.d a1, a0, 0(zero)  # Store conditional doubleword
    # a1 should be 0 (success)
    csrw 0x7C0, zero