# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V FENCE Test
.global _start
_start:
    fence
    csrw 0x7C0, zero