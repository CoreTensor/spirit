# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# SPIRIT M-mode ISA Tests - Skip Lists
#
# BROKEN  = RTL bugs (should be fixed)
# QUIRKS  = Intentionally skipped (tool mismatch, spec ambiguity, etc.)

BROKEN_SPIRIT :=

# QEMU may handle misaligned accesses instead of trapping
QUIRKS_SPIRIT := misalign_load misalign_store
