<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Known bugs

Open bugs only. The commit that fixes a bug deletes its entry; git history
records the fix.

## Difftest list misses generated tests on a fresh clone

- **Symptom:** on a fresh clone, `make check` (and therefore CI) runs only
  the 20 hand-written ISA difftests instead of all 119.
- **Repro:** fresh clone; `$(words $(SPIRIT_ISA_TEST_NAMES))` is 20; after
  `make gen-tests-spirit` it is 119.
- **Cause:** `SPIRIT_ISA_TEST_NAMES` is a `$(wildcard tests/isa/*.S)` list
  expanded when make parses the makefiles, before the `gen-tests-spirit`
  prerequisite generates the other ~100 tests. A second run sees them.
- **Origin:** g6.

## Decoder generator lacks the LW sign-extension fix

- **Symptom:** `make check-decode-spirit` reports drift between the committed
  `rtl/decode.vhd` and `tools/gen_spirit_decode.py` output.
- **Cause:** the committed decoder sign-extends LW (correct for RV64); the
  generator does not emit that line. Regenerating drops the fix, and then the
  `amoswap_neg` difftest fails against QEMU (it passes with the committed
  decoder).
- **Workaround:** builds use the committed decoder; do not run
  `make gen-decode-spirit` until the generator is fixed.
- **Origin:** g6 (g6 regenerated the decoder implicitly on fresh clones,
  silently losing the fix).
