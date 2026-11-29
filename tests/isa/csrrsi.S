# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V CSRRSI Test
# Test: CSRRSI rd, csr, zimm[4:0]
# - rd = old_csr; csr = csr | zero_extend(zimm)
# - zimm=0: rd = old_csr, csr unchanged (read-only)

.global _start
_start:
    # Initialize mscratch to known value
    li t0, 0x50
    csrrw zero, 0x340, t0      # mscratch = 0x50

    # Test 1: CSRRSI set bits via 5-bit immediate
    csrrsi a0, 0x340, 0x0F     # a0 = old(0x50), mscratch = 0x50 | 0x0F = 0x5F
    csrr a1, 0x340             # a1 = mscratch (should be 0x5F)

    # Test 2: CSRRSI with zimm=0 (read-only, no set)
    csrrsi a2, 0x340, 0x0      # a2 = mscratch (0x5F), mscratch unchanged
    csrr a3, 0x340             # a3 = mscratch (should still be 0x5F)

    csrw 0x7C0, zero
