<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# CLAUDE.md

## Project Overview

spirit: RV64IMA M-mode microcontroller CPU (5-stage pipeline, I/D
caches, 1–4 core wrapper). Decoder/immgen/ISA package are generated from
`rtl/isadata.toml`. See README.md; architecture and FPGA validation
procedure in DESIGN.md.

**Language constraint:** VHDL-2008 only (Verilog only for ECP5 PLL wrappers).

## Layout

```
README.md DESIGN.md BUGS.md ROADMAP.md CONTRIBUTING.md   top-level docs
rtl/            CPU sources + isadata.toml (decode/immgen/spirit_isa_pkg generated, committed)
sim/            tb_cpu_spirit (difftests) and bench testbenches
tests/isa/      difftest programs generated from tests/testdata.toml
tools/          asm2hex, difftest harness, decode/test/megatest generators
fpga/ecp5/      ECP5 top, AXI demux, flash diag, firmware, ecp5.mk
spirit.mk       project rules; sources.mk manifest; Makefile thin entry point
rtl-build/ common/ flash/   pinned submodules (flash: FPGA build only)
```

## Build

```bash
make fast                       # quick gate during development
make check                      # full validation before commit
make difftest-spirit TEST=add   # RTL vs qemu-system-riscv64
make gen-tests-spirit           # regenerate tests/isa from testdata.toml
make check RTL_BUILD=../rtl-build COMMON=../common FLASH=../flash   # live dependency checkouts
```

Run make from the repository root (harness paths are repository-relative).
The decoder VHDL (`decode.vhd`, `immgen.vhd`, `spirit_isa_pkg.vhd`) is
generated from `rtl/isadata.toml` but committed; builds use the committed
files. Change the TOML/generator, run `make gen-decode-spirit`, and keep
`make check-decode-spirit` clean.

## ECP5 FPGA Synthesis

**Always use Docker**: `make docker-synth-spirit-ecp5` (or `-smp`), never
`make spirit-ecp5` on the host. Run in the background and poll every 60s.
After synthesis report Fmax, LUTs, FFs, BRAMs, bitstream path and SHA256.

## Policies

- Known bugs are listed in BUGS.md. Record a bug you find but do not fix
  there; the commit that fixes a bug deletes its entry.
- If the test is correct, fix the RTL.
- Never commit code that breaks `make fast`; run `make check` before committing.
- New files carry the SPDX header (copyright CoreTensor Inc.,
  license CERN-OHL-S-2.0).
