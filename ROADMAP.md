<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Roadmap

## FPGA coverage gaps

The committed FPGA firmware (`fpga/ecp5/spirit_megatest.S` and
`spirit_smp_test.S`) does not execute these instructions, so they are
validated only in simulation:

- FENCE.I
- LR.W, SC.W
- All `.W` AMOs
- AMOAND.D, AMOOR.D, AMOXOR.D, AMOMIN.D, AMOMAX.D, AMOMINU.D, AMOMAXU.D

FENCE, LR.D, SC.D, AMOADD.D and AMOSWAP.D run only in the 2-core SMP test.
A single-core atomics batch in the megatest would cover the A extension.
Use word addresses with `addr[2]` both 0 and 1, and check the memory
result as well as rd.
