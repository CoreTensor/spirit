# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V CSRRC Test
# Test: CSRRC rd, csr, rs1
# - Normal: rd = old_csr; csr = csr & ~rs1
# - rs1=x0: rd = old_csr; csr unchanged (SPEC: write suppression)

.global _start
_start:
    # Initialize mscratch to known value (0x340)
    li t0, 0xFF
    csrrw zero, 0x340, t0      # mscratch = 0xFF

    # Test 1: CSRRC normal operation (clear bits)
    li t1, 0x0F
    csrrc a0, 0x340, t1        # a0 = old(0xFF), mscratch = 0xFF & ~0x0F = 0xF0
    csrr a1, 0x340             # a1 = mscratch (should be 0xF0)

    # Test 2: CSRRC with rs1=x0 (read-only, no write)
    csrrc a2, 0x340, zero      # a2 = mscratch (0xF0), mscratch unchanged
    csrr a3, 0x340             # a3 = mscratch (should still be 0xF0)

    csrw 0x7C0, zero
