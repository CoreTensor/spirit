# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RV64IMA M-mode MCU build and test rules

CT_GROUP := spirit

# Single-test knobs (from the g6 top-level Makefile)
TEST      ?= add
CYCLES    ?= 10000

-include $(COMMON)/sources.mk
-include $(FLASH)/sources.mk
include sources.mk
include tests/skip.mk
include tests/tests.mk

# Decoder, immediate generator and ISA package are generated from TOML, but
# the generated VHDL is committed and is the source of truth for builds.
# Regenerate explicitly; builds never regenerate them implicitly.  (g6 had
# an mtime-based rule, so a fresh clone silently regenerated decode.vhd and
# dropped a hand fix: AMO*.W sign extension.  check-decode-spirit reports such
# drift between the generator and the committed files.)
SPIRIT_GEN := rtl/spirit_isa_pkg.vhd rtl/decode.vhd rtl/immgen.vhd

gen-decode-spirit:
	python3 tools/gen_spirit_decode.py rtl/isadata.toml $(SPIRIT_GEN)

check-decode-spirit:
	@mkdir -p work/gen
	@python3 tools/gen_spirit_decode.py rtl/isadata.toml work/gen/spirit_isa_pkg.vhd work/gen/decode.vhd work/gen/immgen.vhd >/dev/null
	@rc=0; for f in $(SPIRIT_GEN); do \
		if ! diff -q -I '^--' $$f work/gen/$$(basename $$f) >/dev/null; then \
			echo "DRIFT: $$f differs from generator output:"; \
			diff -I '^--' $$f work/gen/$$(basename $$f); rc=1; \
		fi; \
	done; \
	if [ $$rc = 0 ]; then echo "check-decode-spirit: committed decoder matches generator"; fi; \
	exit $$rc

# Generated test .S files from TOML
SPIRIT_TEST_TOML := tests/testdata.toml
gen-tests-spirit: $(SPIRIT_TEST_TOML) tools/gen_spirit_tests.py
	@python3 tools/gen_spirit_tests.py $(SPIRIT_TEST_TOML) tests/isa/

SPIRIT_VHDL_ALL := $(COMMON_PKGS) $(SPIRIT_PKGS) $(SPIRIT_RTL) $(SPIRIT_SOC_RTL) $(SPIRIT_SIM)

# ===========================================================================
# SPIRIT Standalone Targets
# ===========================================================================

lint-spirit: work/spirit
	@echo "Linting spirit..."
	@for f in $(SPIRIT_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit --warn-error $$f || exit 1; \
	done
	@echo "Lint passed."

analyze-spirit: work/spirit
	@echo "Analyzing spirit..."
	@for f in $(SPIRIT_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit $$f || exit 1; \
	done

elaborate-spirit: analyze-spirit
	$(GHDL) -e $(GHDL_STD) --workdir=work/spirit tb_cpu_spirit

fast-spirit: elaborate-spirit gen-tests-spirit
	@echo "======================================"
	@echo "Fast gate: spirit"
	@echo "======================================"
	@python3 tools/asm2hex.py tests/isa/slli.S
	@python3 tools/difftest/harness.py --test slli --qemu --ignore-pc
	@echo ""
	@echo "======================================"
	@echo "FAST GATE PASSED: spirit"
	@echo "======================================"

# ===========================================================================
# SPIRIT Unit Tests
# ===========================================================================

SPIRIT_UNIT_TESTS_ALL := $(patsubst tests/vunit/tb_%.vhd,%,$(wildcard tests/vunit/tb_*.vhd))

unit-tests-spirit: work/spirit
	@for f in $(SPIRIT_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit $$f || exit 1; \
	done
	@for mod in $(SPIRIT_UNIT_TESTS_ALL); do \
		echo "--- Testing: $$mod ---"; \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit tests/vunit/tb_$$mod.vhd || exit 1; \
		$(GHDL) -e $(GHDL_STD) --workdir=work/spirit tb_$$mod || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=work/spirit tb_$$mod --stop-time=10ms 2>&1 | tee $(LOGDIR)/tb_spirit_$$mod.log; \
		if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_spirit_$$mod.log || { grep -q 'FAILED\|FAIL' $(LOGDIR)/tb_spirit_$$mod.log && ! grep -q 'ALL.*PASSED' $(LOGDIR)/tb_spirit_$$mod.log; }; then \
			echo "--- $$mod: FAILED ---"; \
			exit 1; \
		fi; \
		echo "--- $$mod: PASSED ---"; \
	done
	@echo ""
	@echo "======================================"
	@echo "ALL UNIT TESTS PASSED: spirit"
	@echo "======================================"

# ===========================================================================
# SPIRIT Difftests
# ===========================================================================

# Single difftest
difftest-spirit: elaborate-spirit
	@python3 tools/difftest/harness.py --test $(TEST) --cycles $(CYCLES) --qemu --ignore-pc

difftests-spirit: work/spirit gen-tests-spirit
	@for f in $(SPIRIT_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit $$f || exit 1; \
	done
	@$(GHDL) -e $(GHDL_STD) --workdir=work/spirit tb_cpu_spirit
	@for t in $(SPIRIT_ISA_TEST_NAMES); do \
		python3 tools/asm2hex.py tests/isa/$$t.S || exit 1; \
		if python3 tools/difftest/harness.py --test $$t --qemu --ignore-pc 2>&1 | tail -1 | grep -q PASSED; then \
			echo "PASS: $$t"; \
		else \
			echo "FAIL: $$t"; exit 1; \
		fi; \
	done
	@echo ""
	@echo "======================================"
	@echo "ALL SPIRIT DIFFTESTS PASSED"
	@echo "======================================"

# ===========================================================================
# check-spirit: Single atomic recipe
# ===========================================================================

check-spirit: work/spirit gen-tests-spirit
	@echo ""
	@echo "================================================================"
	@echo "            VALIDATING: spirit"
	@echo "================================================================"
	@echo ""
	@echo "--- Lint ---"
	@for f in $(SPIRIT_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit --warn-error $$f || exit 1; \
	done
	@echo "Lint passed."
	@echo ""
	@echo "--- Unit Tests ---"
	@for mod in $(SPIRIT_UNIT_TESTS_ALL); do \
		echo "--- Testing: $$mod ---"; \
		$(GHDL) -a $(GHDL_STD) --workdir=work/spirit tests/vunit/tb_$$mod.vhd || exit 1; \
		$(GHDL) -e $(GHDL_STD) --workdir=work/spirit tb_$$mod || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=work/spirit tb_$$mod --stop-time=10ms 2>&1 | tee $(LOGDIR)/tb_spirit_$$mod.log; \
		if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_spirit_$$mod.log || { grep -q 'FAILED\|FAIL' $(LOGDIR)/tb_spirit_$$mod.log && ! grep -q 'ALL.*PASSED' $(LOGDIR)/tb_spirit_$$mod.log; }; then \
			echo "--- $$mod: FAILED ---"; \
			exit 1; \
		fi; \
		echo "--- $$mod: PASSED ---"; \
	done
	@echo "ALL UNIT TESTS PASSED: spirit"
	@echo ""
	@echo "--- Difftests ---"
	@$(GHDL) -e $(GHDL_STD) --workdir=work/spirit tb_cpu_spirit
	@for t in $(SPIRIT_ISA_TEST_NAMES); do \
		python3 tools/asm2hex.py tests/isa/$$t.S || exit 1; \
		if python3 tools/difftest/harness.py --test $$t --qemu --ignore-pc 2>&1 | tail -1 | grep -q PASSED; then \
			echo "PASS: $$t"; \
		else \
			echo "FAIL: $$t"; exit 1; \
		fi; \
	done
	@echo ""
	@echo "================================================================"
	@echo "            spirit VALIDATION PASSED"
	@echo "================================================================"

# ===========================================================================
# Repository aggregates
# ===========================================================================

include fpga/ecp5/ecp5.mk

check: check-spirit
fast: fast-spirit
lint: lint-spirit

clean: clean-work clean-ecp5-board
	rm -f tests/isa/*.elf tests/isa/*.hex tests/isa/*.o tests/isa/*.bin
	rm -f $(ECP5)/spirit_ecp5_top.json $(ECP5)/spirit_ecp5_top.config $(ECP5)/spirit_ecp5_top.bit
	rm -f $(ECP5)/spirit_boot_rom_synth.vhd $(ECP5)/flash_diag.json $(ECP5)/flash_diag.config $(ECP5)/flash_diag.bit
	rm -f $(ECP5)/spirit_*.o $(ECP5)/spirit_*.elf $(ECP5)/spirit_*.bin

help::
	@echo "spirit targets:"
	@echo "  check                     Lint + difftests vs qemu-system-riscv64"
	@echo "  fast                      Elaborate + one difftest"
	@echo "  lint                      Lint only"
	@echo "  difftest-spirit TEST=add  Single difftest"
	@echo "  gen-tests-spirit          Regenerate tests/isa/*.S from tests/testdata.toml"
	@echo "  gen-decode-spirit         Regenerate decoder VHDL from rtl/isadata.toml (committed files)"
	@echo "  check-decode-spirit       Report drift between committed decoder VHDL and the generator"
	@echo "  test-spirit-axi-demux     ECP5 AXI demux bench test (simulation)"
	@echo "  docker-synth-spirit-ecp5  ECP5 bitstream (Docker); -smp variant for multi-core"
	@echo "  spirit-flash-test         Build flash firmware, write it to SPI flash, program bitstream"
	@echo "  docker-flash-diag-ecp5    Standalone qspi_xip flash diagnostic"
	@echo ""

.PHONY: check fast lint clean
