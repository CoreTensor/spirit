# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# spirit FPGA targets for the Lattice ECP5-5G Evaluation Board.
# Extracted from g6 boards/ecp5/Makefile.inc.  Shared board files
# (constraints, common PLL wrappers, scripts) come from
# $(ECP5_BOARD) = rtl-build/boards/ecp5; this core's tops,
# firmware and PLLs live in $(ECP5) = fpga/ecp5.

ECP5 := fpga/ecp5
include $(RTL_BUILD_DIR)/mk/ecp5.mk

# ---------------------------------------------------------------------------
# Flash XIP diagnostic (standalone qspi_xip test, no CPU)
# Reads one cache line from flash at 0x200000, shows first byte on LEDs.
# Usage:
#   make docker-flash-diag-ecp5    — synth in Docker
#   make program-flash-diag        — program FPGA
# ---------------------------------------------------------------------------
FLASH_DIAG_SRCS := $(COMMON_DIR)/rtl/safe_numeric_pkg.vhd $(COMMON_DIR)/rtl/axi4_pkg.vhd \
    $(FLASH_DIR)/rtl/qspi_pkg.vhd $(FLASH_DIR)/rtl/qspi_phy.vhd $(FLASH_DIR)/rtl/qspi_xip.vhd \
    $(ECP5)/spirit_flash_diag.vhd

flash-diag-ecp5: $(ECP5)/flash_diag.bit

$(ECP5)/flash_diag.json: $(FLASH_DIAG_SRCS) $(ECP5_BOARD)/pll_top.v
	cd $(ECP5) && $(ECP5_GHDL_PFX) yosys -m ghdl -p \
	  "ghdl --std=08 $(abspath $(FLASH_DIAG_SRCS)) -e spirit_flash_diag; \
	   rename spirit_flash_diag spirit_ecp5_core; \
	   read_verilog $(ECP5_BOARD)/pll_top.v; \
	   hierarchy -top spirit_ecp5_top; \
	   synth_ecp5 -top spirit_ecp5_top; \
	   write_json flash_diag.json"

$(ECP5)/flash_diag.config: $(ECP5)/flash_diag.json $(ECP5_BOARD)/spirit_ecp5.lpf
	nextpnr-ecp5 $(ECP5_DEV) --package $(ECP5_PKG) \
	  --freq 24 --json $< --lpf $(ECP5_BOARD)/spirit_ecp5.lpf --textcfg $@

$(ECP5)/flash_diag.bit: $(ECP5)/flash_diag.config
	ecppack $< $@

program-flash-diag: $(ECP5)/flash_diag.bit
	openFPGALoader -b $(ECP5_BRD) $<

docker-flash-diag-ecp5:
	$(ECP5_DOCKER_RUN) make flash-diag-ecp5 $(ECP5_DOCKER_VARS)

# ---------------------------------------------------------------------------
# SPIRIT MCU — Flash XIP boot + BRAM scratch (M-mode only, no MMU)
#
# CPU boots from SPI flash at 0x20000000 (qspi_xip maps to flash 0x200000).
# BRAM at 0x80000000 for stack/data. Bitstream and firmware are built separately:
#   - Bitstream: make docker-synth-spirit-ecp5 (boot ROM BRAM is initialized
#     from $(SPIRIT_BOOT_PROG).bin, default spirit_megatest)
#   - Firmware:  make spirit-flash-write FIRMWARE=path/to/foo.bin
# ---------------------------------------------------------------------------
SPIRIT_ECP5_SRCS := $(COMMON_DIR)/rtl/safe_numeric_pkg.vhd $(COMMON_DIR)/rtl/axi4_pkg.vhd $(SPIRIT_PKGS) $(SPIRIT_RTL) \
    $(SPIRIT_SOC_RTL) \
    $(FLASH_DIR)/rtl/qspi_pkg.vhd $(FLASH_DIR)/rtl/qspi_phy.vhd $(FLASH_DIR)/rtl/qspi_xip.vhd \
    $(ECP5)/spirit_boot_rom_synth.vhd \
    $(ECP5)/spirit_axi_demux.vhd \
    $(ECP5)/spirit_ecp5_top.vhd

SPIRIT_ECP5_ABS := $(abspath $(SPIRIT_ECP5_SRCS))

# Firmware to embed in SPIRIT boot ROM (BRAM only — no code, just init data)
SPIRIT_BOOT_PROG ?= spirit_megatest
SPIRIT_ECP5_GENERICS ?=

spirit-ecp5: $(ECP5)/spirit_ecp5_top.bit

# Build SPIRIT firmware binary for BRAM boot (legacy, still used for boot ROM init)
$(ECP5)/spirit_%.bin: $(ECP5)/spirit_%.S $(ECP5)/spirit_boot.ld
	cd $(ECP5) && ./gen_spirit_bin.sh spirit_$*.S spirit_$*.bin

# Build SPIRIT firmware binary for flash XIP (.text at 0x20000000)
$(ECP5)/spirit_%_flash.bin: $(ECP5)/spirit_%.S $(ECP5)/spirit_flash_boot.ld
	cd $(ECP5) && ./gen_spirit_bin.sh --flash spirit_$*.S spirit_$*_flash.bin

# Generate SPIRIT boot ROM VHDL with embedded firmware binary
$(ECP5)/spirit_boot_rom_synth.vhd: $(ECP5)/$(SPIRIT_BOOT_PROG).bin $(ECP5_BOARD)/gen_boot_rom.py
	python3 $(ECP5_BOARD)/gen_boot_rom.py --arch spirit $< $@ 4096

$(ECP5)/spirit_ecp5_top.json: $(SPIRIT_ECP5_SRCS) $(ECP5)/spirit_pll_top.v
	cd $(ECP5) && $(ECP5_GHDL_PFX) yosys -m ghdl -p \
	  "ghdl --std=08 $(SPIRIT_ECP5_ABS) $(SPIRIT_ECP5_GENERICS) -e spirit_ecp5_top; \
	   rename spirit_ecp5_top spirit_ecp5_core; \
	   read_verilog spirit_pll_top.v; \
	   hierarchy -top spirit_ecp5_top; \
	   $(call ECP5_DSP_FLOW,spirit_ecp5_top,-abc9,share,scratchpad -set abc9.D 20833;) \
	   write_json spirit_ecp5_top.json"

SPIRIT_ECP5_NEXTPNR_EXTRA ?=
SPIRIT_ECP5_FREQ ?= 24

$(ECP5)/spirit_ecp5_top.config: $(ECP5)/spirit_ecp5_top.json $(ECP5_BOARD)/spirit_ecp5.lpf
	nextpnr-ecp5 $(ECP5_DEV) --package $(ECP5_PKG) \
	  --freq $(SPIRIT_ECP5_FREQ) $(SPIRIT_ECP5_NEXTPNR_EXTRA) \
	  --json $< --lpf $(ECP5_BOARD)/spirit_ecp5.lpf --textcfg $@

$(ECP5)/spirit_ecp5_top.bit: $(ECP5)/spirit_ecp5_top.config
	ecppack $< $@

program-spirit-ecp5: $(ECP5)/spirit_ecp5_top.bit
	openFPGALoader -b $(ECP5_BRD) $<

docker-synth-spirit-ecp5:
	$(ECP5_DOCKER_RUN) make spirit-ecp5 $(ECP5_DOCKER_VARS) SPIRIT_BOOT_PROG=$(SPIRIT_BOOT_PROG)

SPIRIT_SMP_CORES ?= 2
SPIRIT_SMP_CACHE_LINES ?= 64

# GHDL yosys plugin ignores -g generics, so we sed the VHDL default before synthesis
docker-synth-spirit-ecp5-smp: ECP5_DOCKER_MEM := 55g
docker-synth-spirit-ecp5-smp: ECP5_DOCKER_SWAP := 62g
docker-synth-spirit-ecp5-smp:
	rm -f $(ECP5)/spirit_ecp5_top.json $(ECP5)/spirit_ecp5_top.config $(ECP5)/spirit_ecp5_top.bit
	cp $(ECP5)/spirit_ecp5_top.vhd $(ECP5)/spirit_ecp5_top.vhd.smp_bak
	cp rtl/spirit_mem_cached.vhd rtl/spirit_mem_cached.vhd.smp_bak
	sed -i 's/G_NUM_CORES : natural range 1 to 4 := 1/G_NUM_CORES : natural range 1 to 4 := $(SPIRIT_SMP_CORES)/' \
	  $(ECP5)/spirit_ecp5_top.vhd
	sed -i 's/G_NUM_LINES => 128/G_NUM_LINES => $(SPIRIT_SMP_CACHE_LINES)/g' \
	  rtl/spirit_mem_cached.vhd
	$(ECP5_DOCKER_RUN) make spirit-ecp5 $(ECP5_DOCKER_VARS) SPIRIT_BOOT_PROG=$(SPIRIT_BOOT_PROG) \
	    SPIRIT_ECP5_NEXTPNR_EXTRA="$(SPIRIT_ECP5_NEXTPNR_EXTRA)" \
	    SPIRIT_ECP5_FREQ=$(SPIRIT_ECP5_FREQ) ; \
	  rc=$$? ; mv $(ECP5)/spirit_ecp5_top.vhd.smp_bak $(ECP5)/spirit_ecp5_top.vhd ; \
	  mv rtl/spirit_mem_cached.vhd.smp_bak rtl/spirit_mem_cached.vhd ; exit $$rc

# Convenience: build + program SPIRIT FPGA test (legacy BRAM boot)
# Usage: make spirit-fpga-test SPIRIT_BOOT_PROG=spirit_megatest
spirit-fpga-test:
	$(MAKE) docker-synth-spirit-ecp5 SPIRIT_BOOT_PROG=$(SPIRIT_BOOT_PROG)
	$(MAKE) program-spirit-ecp5

# ---------------------------------------------------------------------------
# SPIRIT Flash XIP workflow: write firmware to flash, program bitstream
# Usage:
#   make spirit-flash-write FIRMWARE=fpga/ecp5/spirit_megatest_flash.bin
#   make spirit-flash-test SPIRIT_FLASH_PROG=spirit_megatest
# ---------------------------------------------------------------------------
SPIRIT_FLASH_PROG ?= spirit_megatest

# Write arbitrary firmware binary to SPI flash at offset 0x200000
spirit-flash-write:
	$(MAKE) flash-prog FIRMWARE=$(FIRMWARE)

# End-to-end: build flash binary, write to flash, program bitstream
spirit-flash-test: $(ECP5)/$(SPIRIT_FLASH_PROG)_flash.bin
	$(MAKE) flash-prog FIRMWARE=$(ECP5)/$(SPIRIT_FLASH_PROG)_flash.bin
	$(MAKE) program-spirit-ecp5


# ---------------------------------------------------------------------------
# ECP5 Board-Level Unit Tests
# ---------------------------------------------------------------------------
ECP5_TEST_WORKDIR := work/ecp5_test

test-spirit-axi-demux: $(ECP5_TEST_WORKDIR)
	@echo "--- Testing: spirit_axi_demux ---"
	@$(GHDL) -a $(GHDL_STD) --workdir=$(ECP5_TEST_WORKDIR) $(COMMON_DIR)/rtl/safe_numeric_pkg.vhd $(COMMON_DIR)/rtl/axi4_pkg.vhd
	@$(GHDL) -a $(GHDL_STD) --workdir=$(ECP5_TEST_WORKDIR) $(ECP5)/spirit_axi_demux.vhd
	@$(GHDL) -a $(GHDL_STD) --workdir=$(ECP5_TEST_WORKDIR) sim/tb_spirit_axi_demux.vhd
	@$(GHDL) -e $(GHDL_STD) --workdir=$(ECP5_TEST_WORKDIR) tb_spirit_axi_demux
	@$(GHDL) -r $(GHDL_STD) --workdir=$(ECP5_TEST_WORKDIR) tb_spirit_axi_demux --stop-time=10ms 2>&1 | tee $(LOGDIR)/tb_spirit_axi_demux.log
	@if grep -q 'ALL.*PASSED' $(LOGDIR)/tb_spirit_axi_demux.log; then \
		echo "--- spirit_axi_demux: PASSED ---"; \
	else \
		echo "--- spirit_axi_demux: FAILED ---"; exit 1; \
	fi

$(ECP5_TEST_WORKDIR):
	mkdir -p $@

