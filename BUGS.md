<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Known bugs

Open bugs only. The commit that fixes a bug deletes its entry; git history
records the fix.

## Difftest list misses generated tests on a fresh clone

- **Symptom:** on a fresh clone, `make check` (and therefore CI) runs only
  20 ISA difftests (the 22 committed hand-written tests minus the 2 QUIRKS)
  instead of all 119.
- **Repro:** fresh clone; `$(words $(SPIRIT_ISA_TEST_NAMES))` is 20; after
  `make gen-tests-spirit` it is 119.
- **Cause:** `tests/tests.mk:8` builds the list with `:=` and
  `$(wildcard tests/isa/*.S)`, so it is expanded when make parses the
  makefiles, before the `gen-tests-spirit` prerequisite of `check-spirit`
  (`spirit.mk:135`) generates the other 99 tests (git-ignored by
  `tests/isa/.gitignore`). A second run sees them.
- **Origin:** g6.

## Decoder generator lacks the AMO*.W sign-extension fix

- **Symptom:** `make check-decode-spirit` reports drift between the committed
  `rtl/decode.vhd` and `tools/gen_spirit_decode.py` output.
- **Cause:** in the AMO opcode case, the committed decoder sets
  `mem_sign_ext <= '1'` for funct3 `010` (`rtl/decode.vhd:296`), so the
  value an AMO*.W returns in rd is sign-extended (correct for RV64). The
  generator emits only `mem_size <= "010"` there (`tools/gen_spirit_decode.py:605`).
  Regenerating drops the fix, and then the `amoswap_neg` difftest fails
  against QEMU (it passes with the committed decoder).
- **Workaround:** builds use the committed decoder; do not run
  `make gen-decode-spirit` until the generator is fixed.
- **Origin:** g6 (g6 regenerated the decoder implicitly on fresh clones,
  silently losing the fix).

## check-spirit's unit-test stage runs nothing

- **Symptom:** `make check` prints `ALL UNIT TESTS PASSED: spirit` without
  running any testbench.
- **Cause:** `SPIRIT_UNIT_TESTS_ALL` (`spirit.mk:83`) is a wildcard over
  `tests/vunit/tb_*.vhd`, which does not exist; spirit's testbenches are in
  `sim/` (`tb_cpu`, `tb_boot_*`, `tb_mem_iface_boot`, `tb_spirit_axi_demux`)
  and are not run by `check` (CI runs `tb_spirit_axi_demux` separately).
- **Origin:** g6.

## Misaligned stores write memory before trapping

- **Cause:** `dbus_req` (`rtl/cpu_top.vhd:827`) is gated by `ex_mem_exc`,
  the exception code before the MEM stage; store misalignment is detected
  in `rtl/memory.vhd` (MEM, into `exc_out`), and `dbus_we` there is plain
  `mem_write` (`rtl/memory.vhd:56`). A misaligned store therefore issues a
  bus write (shifted, truncated byte enables) and then traps.
  `misalign_store` is a QUIRK in `tests/skip.mk`, so no difftest covers it.

## AMO*.W at addr[2]=1 computes on the wrong word

- **Cause:** the AMO FSM in `rtl/cpu_top.vhd` captures the unshifted 64-bit
  `dbus_rdata` into `amo_rd_data` (line 1356) and uses
  its low half for .W operations (`a32_*`, lines 1212-1215; AND/OR/XOR,
  lines 1230-1234, reach memory through the low-half replication at line
  1379), so
  ADD/AND/OR/XOR/MIN/MAX/MINU/MAXU at an address with bit 2 set combine rs2
  with the neighbouring word. The value returned in rd is correct (it goes
  through `memory.vhd`). The .W difftests use address 0 and do not check
  memory.

## LR/SC use the wrong access size

- **Cause:** the decoder gives LR/SC special `mem_size` codes
  (`rtl/decode.vhd:307-308`, `317-318`, from `rtl/isadata.toml`): LR.W
  `100`, LR.D `110`, SC.W `101`, SC.D `111`. Only the low two bits are
  used downstream (`size_bits(1 downto 0)` in `rtl/memory.vhd`,
  `encode_axi_size` in `rtl/spirit_mem_cached.vhd`), so LR.W is a
  sign-extended byte load, LR.D a zero-extended word load, and SC.W a
  halfword store; only SC.D has the right size. The `lr_sc_w`/`lr_sc_d`
  difftests use address 0 and do not detect this.

## Multi-core RMW AMOs are not atomic

- **Cause:** the read half of an RMW AMO goes through the normal D-cache
  path while the AMO FSM is still `AMO_IDLE` (`rtl/cpu_top.vhd:1348-1357`).
  `amo_lock` is asserted only once the FSM leaves `AMO_IDLE`
  (`rtl/cpu_top.vhd:1192`), and `bus_lock_hold` follows it one cycle later
  (`amo_lock_r`, `rtl/spirit_mem_cached.vhd:215`, `336`). The lock
  therefore covers only the write; another core can write the location
  between the read and the write, and the read can hit a stale D-cache
  line.

## -smp cache shrink breaks the cache index

- **Cause:** `docker-synth-spirit-ecp5-smp` seds `G_NUM_LINES` to 64
  (`fpga/ecp5/ecp5.mk:122`), but `rtl/spirit_cache.vhd:59` fixes
  `INDEX_BITS := 7`, so the 7-bit index (values up to 127) is used on the
  64-entry `tags`/`valid` arrays and the `v_index` variable
  (`natural range 0 to G_NUM_LINES - 1`, line 196). Derive the geometry
  constants from `G_NUM_LINES`.

## Access faults are never raised

- **Cause:** `rtl/spirit_mem_cached.vhd` ties `d_fault` to '0' (line 280),
  only ever assigns `i_fault` '0' (lines 294, 299), and ignores AXI
  `rresp`/`bresp`.

## CSR deviations from the privileged spec

- **Cause:** `rtl/csr.vhd` has no illegal-instruction path: unknown CSR
  addresses read 0 and ignore writes (line 147, and `when others => null`
  in the write case), writes to read-only `mhartid` are ignored, and
  `mcycleh`/`minstreth` (0xB80/0xB82) exist although they are RV32-only
  (lines 144-145). SYSTEM funct3 `100` (reserved) decodes as a CSR op
  (`rtl/decode.vhd:281`, the `else` branch). `mstatus.MPP` reads 0
  (`mstatus_val`, line 120) instead of 3 for an M-only hart. A `mepc`
  write clears only bit 0 (line 270), so bit 1 can read back as 1 with
  IALIGN=32.

## Difftest harness blind spots

- **Cause:** `compare_states` in `tools/difftest/harness.py` skips any
  register that is 0 in the RTL but nonzero in QEMU (line 194), so an RTL
  result wrongly zeroed passes, and it never compares memory.

## Megatest generator inputs are missing

- **Cause:** `tools/gen_spirit_megatest.py` reads
  `fpga/ecp5/spirit_fpga_test_*.S`, which are not in the repository, so the
  committed megatest cannot be regenerated.
- **Origin:** g6.

## Suspected (found by code reading, not yet confirmed)

- **Hazards rely on fetch spacing:** fetch keeps one request outstanding
  (about one instruction per 5 cycles). At a higher issue rate several paths
  would break: `mul`/`div` take unforwarded `id_ex_rs*_val`; MRET flushes
  MEM/WB (killing an older instruction in MEM); CSR writes commit in EX
  before older exceptions; `id_ex_flush` includes `hazard_stall` without
  `pipeline_stall` gating.
