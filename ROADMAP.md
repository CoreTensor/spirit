<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Roadmap

## Single-core atomics and fence batch in the FPGA megatest

Add a batch to `fpga/ecp5/spirit_megatest.S` that runs the instructions the
committed FPGA firmware does not execute today (they are covered only by
simulation difftests):

- FENCE.I
- LR.W, SC.W
- All `.W` AMOs
- AMOAND.D, AMOOR.D, AMOXOR.D, AMOMIN.D, AMOMAX.D, AMOMINU.D, AMOMAXU.D

FENCE, LR.D, SC.D, AMOADD.D and AMOSWAP.D currently run only in the 2-core
`spirit_smp_test.S`; the new batch should cover them single-core as well.
Use word addresses with `addr[2]` both 0 and 1, and check the memory
result as well as rd.
