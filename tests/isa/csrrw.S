# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V CSRRW Test
.global _start
_start:
    addi a1, zero, 1
    csrrw a0, 0x300, a1  # Write 1 to mstatus, read old to a0
    csrw 0x7C0, zero