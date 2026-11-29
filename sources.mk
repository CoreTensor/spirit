# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RV64IMA M-mode MCU source aggregation
# Defines compile order for GHDL

# Package files (must be compiled first)
ifndef SPIRIT_SOURCES_MK
SPIRIT_SOURCES_MK := 1
# Self-locating: paths below are relative to this file's directory,
# so an integration repo can include it from a submodule.
SPIRIT_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

SPIRIT_PKGS := $(SPIRIT_DIR)/rtl/spirit_pkg.vhd \
             $(SPIRIT_DIR)/rtl/spirit_isa_pkg.vhd

# RTL files (in dependency order)
SPIRIT_RTL := $(SPIRIT_DIR)/rtl/regfile.vhd \
            $(SPIRIT_DIR)/rtl/alu.vhd \
            $(SPIRIT_DIR)/rtl/mul.vhd \
            $(SPIRIT_DIR)/rtl/div.vhd \
            $(SPIRIT_DIR)/rtl/immgen.vhd \
            $(SPIRIT_DIR)/rtl/hazard.vhd \
            $(SPIRIT_DIR)/rtl/csr.vhd \
            $(SPIRIT_DIR)/rtl/decode.vhd \
            $(SPIRIT_DIR)/rtl/fetch.vhd \
            $(SPIRIT_DIR)/rtl/if_id_reg.vhd \
            $(SPIRIT_DIR)/rtl/id_ex_reg.vhd \
            $(SPIRIT_DIR)/rtl/execute.vhd \
            $(SPIRIT_DIR)/rtl/ex_mem_reg.vhd \
            $(SPIRIT_DIR)/rtl/memory.vhd \
            $(SPIRIT_DIR)/rtl/mem_wb_reg.vhd \
            $(SPIRIT_DIR)/rtl/writeback.vhd \
            $(SPIRIT_DIR)/rtl/mem_iface.vhd \
            $(SPIRIT_DIR)/rtl/bram.vhd \
            $(SPIRIT_DIR)/rtl/spirit_cache.vhd \
            $(SPIRIT_DIR)/rtl/spirit_mem_cached.vhd \
            $(SPIRIT_DIR)/rtl/cpu_top.vhd

# Simulation testbench
SPIRIT_SIM := $(SPIRIT_DIR)/sim/tb_cpu.vhd

# Multi-core wrapper (N x spirit_cpu_top); used by the ECP5 top.
# Formerly rtl/soc/spirit_soc_top.vhd in g6.
SPIRIT_SOC_RTL := $(SPIRIT_DIR)/rtl/spirit_soc_top.vhd

# All SPIRIT sources in compile order
SPIRIT_ALL := $(SPIRIT_PKGS) $(SPIRIT_RTL)
endif
