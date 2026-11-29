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

## check-spirit's unit-test stage runs nothing

- **Symptom:** `make check` prints `ALL UNIT TESTS PASSED: spirit` without
  running any testbench.
- **Cause:** `SPIRIT_UNIT_TESTS_ALL` is a wildcard over
  `tests/vunit/tb_*.vhd`, which does not exist; spirit's testbenches are in
  `sim/` (`tb_cpu`, `tb_boot_*`, `tb_mem_iface_boot`, `tb_spirit_axi_demux`)
  and are not run by `check` (CI runs `tb_spirit_axi_demux` separately).
- **Origin:** g6.

## Misaligned stores write memory before trapping

- **Cause:** `dbus_req` in `rtl/cpu_top.vhd` is gated by `ex_mem_exc`, the
  exception code before the MEM stage; store misalignment is detected in
  `rtl/memory.vhd` (MEM). A misaligned store therefore issues a bus write
  (shifted, truncated byte enables) and then traps. `misalign_store` is a
  QUIRK in `tests/skip.mk`, so no difftest covers it.

## AMO*.W at addr[2]=1 computes on the wrong word

- **Cause:** the AMO FSM in `rtl/cpu_top.vhd` captures the unshifted 64-bit
  `dbus_rdata` into `amo_rd_data` and uses `amo_rd_data(31 downto 0)` for
  .W operations, so ADD/AND/OR/XOR/MIN/MAX/MINU/MAXU at an address with
  bit 2 set combine rs2 with the neighbouring word. The value returned in rd
  is correct (it goes through `memory.vhd`). The .W difftests use address 0
  and do not check memory.

## -smp cache shrink breaks the cache index

- **Cause:** `docker-synth-spirit-ecp5-smp` seds `G_NUM_LINES` to 64, but
  `rtl/spirit_cache.vhd` fixes `INDEX_BITS := 7` and
  `RAM_ADDR_BITS := INDEX_BITS + 2`, so a 7-bit index addresses 64-entry
  arrays (out of range in simulation, aliasing in synthesis). Derive the
  constants from `G_NUM_LINES`. (The `TAG_BITS` comment, 52, is also wrong;
  the width is 20.)

## Access faults are never raised

- **Cause:** `rtl/spirit_mem_cached.vhd` ties `d_fault` and `i_fault` to
  '0' and ignores AXI `rresp`/`bresp`.

## Megatest generator inputs are missing

- **Cause:** `tools/gen_spirit_megatest.py` reads
  `fpga/ecp5/spirit_fpga_test_*.S`, which are not in the repository, so the
  committed megatest cannot be regenerated.
- **Origin:** g6.

## Suspected (found by code reading, not yet confirmed)

- **Multi-core AMOs may not be atomic:** the read half of an RMW AMO uses
  the normal (non-coherent) D-cache path before `amo_lock`/`bus_lock_hold`
  are asserted; the lock covers only the write.
- **Hazards rely on fetch spacing:** fetch keeps one request outstanding
  (about one instruction per 5 cycles). At a higher issue rate several paths
  would break: `mul`/`div` take unforwarded `id_ex_rs*_val`; MRET flushes
  MEM/WB (killing an older instruction in MEM); CSR writes commit in EX
  before older exceptions; `id_ex_flush` includes `hazard_stall` without
  `pipeline_stall` gating.
- **CSR deviations:** unknown CSRs read 0 without an illegal-instruction
  trap; `mcycleh`/`minstreth` exist on RV64; SYSTEM funct3=100 decodes as a
  CSR op; `mstatus.MPP` reads 0 (M-only hart should read 3); `mepc` clears
  only bit 0.
- **Difftest harness blind spots:** `tools/difftest/harness.py` skips
  registers that are 0 in RTL but nonzero in QEMU, and never compares
  memory.
