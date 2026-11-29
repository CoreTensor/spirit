# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V FENCE.I Test
.global _start
_start:
    fence.i
    csrw 0x7C0, zero