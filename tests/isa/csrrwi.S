# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RISC-V CSRRWI Test
# Test: CSRRWI rd, csr, zimm[4:0]
# - rd = old_csr; csr = zero_extend(zimm)
# - rd=x0: csr = zero_extend(zimm), no read side-effects

.global _start
_start:
    # Initialize mscratch to known value
    li t0, 0x55
    csrrw zero, 0x340, t0      # mscratch = 0x55

    # Test 1: CSRRWI with 5-bit immediate
    csrrwi a0, 0x340, 0x1F     # a0 = old(0x55), mscratch = 0x1F
    csrr a1, 0x340             # a1 = mscratch (should be 0x1F)

    # Test 2: CSRRWI with zimm=0 (writes zero)
    csrrwi a2, 0x340, 0x0      # a2 = old(0x1F), mscratch = 0x00
    csrr a3, 0x340             # a3 = mscratch (should be 0x00)

    csrw 0x7C0, zero
