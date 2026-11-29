# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# SPIRIT M-mode ISA Test Discovery
# Auto-discover tests from tests/isa/

# All .S files in isa/
ALL_SPIRIT_ISA_TEST_NAMES := $(basename $(notdir $(wildcard tests/isa/*.S)))

# Enabled: all discovered minus skip lists
SPIRIT_ISA_TEST_NAMES := $(filter-out $(BROKEN_SPIRIT) $(QUIRKS_SPIRIT),$(ALL_SPIRIT_ISA_TEST_NAMES))
