<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# spirit

SPIRIT is a RISC-V RV64IMA microcontroller CPU in VHDL-2008: a 5-stage
in-order pipeline, machine mode only (no MMU), with an AXI4 memory
interface, direct-mapped write-through I/D caches, and a multi-core wrapper
(1–4 cores). The instruction decoder, immediate generator and ISA package
are generated from `rtl/isadata.toml`.

Architecture and FPGA validation procedure: [DESIGN.md](DESIGN.md).
Planned work: [ROADMAP.md](ROADMAP.md).

## Blocks (`rtl/`)

| File | Entity / package | Purpose |
|---|---|---|
| `cpu_top.vhd` | `spirit_cpu_top` | CPU top: fetch, decode, execute, memory, writeback; AXI4 master; interrupts |
| `spirit_soc_top.vhd` | `spirit_soc_top` | Multi-core wrapper (N x `spirit_cpu_top`, shared AXI output); drop-in for `spirit_cpu_top` |
| `fetch.vhd` | fetch | PC register and instruction-bus read |
| `decode.vhd`, `immgen.vhd`, `spirit_isa_pkg.vhd` | generated, committed | Decoder, immediate generator and ISA constants produced by `tools/gen_spirit_decode.py` from `isadata.toml`; the committed files are what builds use (`make gen-decode-spirit` regenerates, `make check-decode-spirit` reports drift) |
| `execute.vhd`, `alu.vhd` | execute | Forwarding, branch evaluation, JALR misalignment check; 64-bit ALU with W-variant sign extension |
| `mul.vhd`, `div.vhd` | RV64M | 3-stall pipelined multiplier; iterative restoring divider (66 / 34 cycles) |
| `memory.vhd`, `writeback.vhd` | MEM/WB | Load alignment and sign extension, store byte enables, misalignment detection; writeback mux |
| `regfile.vhd` | `regfile` | 32x64 register file, 2R/1W, write-first |
| `hazard.vhd` | `hazard` | Load-use and AMO stall detection |
| `csr.vhd` | `csr` | Machine-mode CSRs (mstatus, misa, mtvec, mepc, mcause, mtval, mscratch, counters) |
| `if_id_reg.vhd`, `id_ex_reg.vhd`, `ex_mem_reg.vhd`, `mem_wb_reg.vhd` | pipeline registers | Stage registers with reset/flush/stall priority |
| `spirit_cache.vhd`, `spirit_mem_cached.vhd` | cache | Direct-mapped, write-through cache; I/D-cache memory subsystem and AXI4 bridge instantiated by `spirit_cpu_top` |
| `mem_iface.vhd` | `spirit_mem_iface` | Uncached instruction/data arbiter to AXI4; not instantiated by `spirit_cpu_top` (used only by `sim/tb_mem_iface_boot.vhd`) |
| `bram.vhd` | `bram` | Simple dual-port block RAM |
| `spirit_pkg.vhd` | `spirit_pkg` | Core types |
| `isadata.toml` | data | ISA description for the generator |

## Simulation, tools and FPGA

| Path | Purpose |
|---|---|
| `sim/tb_cpu.vhd` | CPU testbench (`tb_cpu_spirit`) loading a hex program; used by the difftests |
| `sim/tb_spirit_axi_demux.vhd` | Bench test for the ECP5 AXI demux (`make test-spirit-axi-demux`) |
| `sim/tb_boot_*.vhd`, `tb_mem_iface_boot.vhd` | Boot-path testbenches (not run by any make target) |
| `tests/isa/*.S`, `tests/testdata.toml` | ISA difftest programs: 22 hand-written, the rest generated from `testdata.toml` by `tools/gen_spirit_tests.py` |
| `tools/asm2hex.py`, `tools/difftest/harness.py` | Assemble tests; run RTL vs `qemu-system-riscv64` and compare state |
| `tools/gen_spirit_decode.py` | Generate decoder/immgen/ISA package from `rtl/isadata.toml` |
| `tools/gen_spirit_megatest.py` | Generator for `fpga/ecp5/spirit_megatest.S`; currently unusable because its inputs (`fpga/ecp5/spirit_fpga_test_*.S`) are missing (see BUGS.md) |
| `fpga/ecp5/` | ECP5 top (flash XIP boot + BRAM), AXI demux, flash diagnostic, PLL, linker scripts, megatest and SMP firmware, `ecp5.mk` |

`sources.mk` exports `SPIRIT_PKGS`, `SPIRIT_RTL`, `SPIRIT_SIM`,
`SPIRIT_SOC_RTL` and `SPIRIT_ALL` (compile order, prefixed with
`$(SPIRIT_DIR)`). Dependencies: `common` (`safe_numeric_pkg`, `axi4_pkg`)
and, for the FPGA build only, `flash` (`qspi_xip` boot flash).

## Quick start

Requirements beyond GHDL: Python 3, `riscv64-unknown-elf` binutils,
`qemu-system-riscv64`.

```sh
git clone https://github.com/CoreTensor/spirit.git
cd spirit
make setup
make fast                       # elaborate + one difftest
make check                      # lint + all difftests
make difftest-spirit TEST=add
```

Live dependency checkouts:
`make check RTL_BUILD=../rtl-build COMMON=../common FLASH=../flash`.

FPGA (ECP5-5G EVN): `make docker-synth-spirit-ecp5`, then
`make program-spirit-ecp5`. Firmware boots from SPI flash:
`make spirit-flash-test SPIRIT_FLASH_PROG=spirit_megatest`.
`make docker-synth-spirit-ecp5-smp SPIRIT_SMP_CORES=2` builds a multi-core
bitstream (it temporarily edits generics in the sources, then restores them).

## Validation status

- Simulation: `make check` passes all 119 ISA difftests against QEMU
  (121 tests, minus the 2 QUIRKS in `tests/skip.mk`) once the generated
  tests exist.
- Known bugs: [BUGS.md](BUGS.md).
- FPGA: validated on the ECP5-5G EVN (procedure in DESIGN.md, coverage
  gaps in ROADMAP.md).
- Not silicon-validated.

## License

Copyright 2026 CoreTensor Inc.

This source describes Open Hardware and is licensed under the CERN-OHL-S v2
(CERN Open Hardware Licence Version 2 - Strongly Reciprocal). You may
redistribute and modify this source and make products using it under the
terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl). This source is
distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING OF
MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
Please see the CERN-OHL-S v2 for applicable conditions.

Source location: https://github.com/CoreTensor/spirit

CoreTensor Inc. also offers alternative commercial licensing for
proprietary integration.

See [LICENSE](LICENSE).
