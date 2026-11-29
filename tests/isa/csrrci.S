# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V CSRRCI Test
# Test: CSRRCI rd, csr, zimm[4:0]
# - rd = old_csr; csr = csr & ~zero_extend(zimm)
# - zimm=0: rd = old_csr, csr unchanged (read-only)

.global _start
_start:
    # Initialize mscratch to known value
    li t0, 0xFF
    csrrw zero, 0x340, t0      # mscratch = 0xFF

    # Test 1: CSRRCI clear bits via 5-bit immediate
    csrrci a0, 0x340, 0x0F     # a0 = old(0xFF), mscratch = 0xFF & ~0x0F = 0xF0
    csrr a1, 0x340             # a1 = mscratch (should be 0xF0)

    # Test 2: CSRRCI with zimm=0 (read-only, no clear)
    csrrci a2, 0x340, 0x0      # a2 = mscratch (0xF0), mscratch unchanged
    csrr a3, 0x340             # a3 = mscratch (should still be 0xF0)

    csrw 0x7C0, zero
