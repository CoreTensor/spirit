# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V CSRRS Test
# Test: CSRRS rd, csr, rs1
# - Normal: rd = old_csr; csr = csr | rs1
# - rs1=x0: rd = old_csr; csr unchanged (SPEC: write suppression)

.global _start
_start:
    # Initialize mscratch to known value (0x340)
    li t0, 0x55
    csrrw zero, 0x340, t0      # mscratch = 0x55

    # Test 1: CSRRS normal operation (set bits)
    li t1, 0xAA
    csrrs a0, 0x340, t1        # a0 = old(0x55), mscratch = 0x55 | 0xAA = 0xFF
    csrr a1, 0x340             # a1 = mscratch (should be 0xFF)

    # Test 2: CSRRS with rs1=x0 (read-only, no write)
    csrrs a2, 0x340, zero      # a2 = mscratch (0xFF), mscratch unchanged
    csrr a3, 0x340             # a3 = mscratch (should still be 0xFF)

    csrw 0x7C0, zero
