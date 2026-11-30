<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Spirit RV64 microarchitecture

Spirit provides a physical-address, machine-mode RV64 pipeline for
embedded firmware. A cache and bridge layer converts local instruction
and data requests to a single AXI4 master. The multicore wrapper
arbitrates that interface across harts and propagates reservation
invalidations. The FPGA platform connects the same memory contract
to boot and peripheral devices.

```mermaid
flowchart TB
    FETCH["Fetch and decode"] --> EX["Integer execute and CSR"]
    EX --> MEM["Load/store and AMO sequencer"]
    MEM --> WB["Register writeback and traps"]
    FCTRL["Instruction cache"] <--> FETCH
    DCTRL["Data cache and write-through path"] <--> MEM
    FCTRL & DCTRL <--> AXI["Per-core AXI4 bridge"]
    AXI <--> SHARE["Optional multicore AXI arbiter"]
    SHARE <--> SOC["Memory and boot fabric"]
    WB -->|Trap redirect| FETCH
```

## Integration and execution contract

| Boundary | Current behavior |
| --- | --- |
| Core and wrapper | `spirit_cpu_top` is one core. `spirit_soc_top` connects one to four harts to the same AXI port shape. |
| ISA and privilege | RV64IMA plus Zicsr and Zifencei. M-mode only, with no MMU. |
| Clock/reset | Single clock, synchronous active-high reset, and a configurable initial PC. |
| Memory | 64-bit AXI4 addresses and 128-bit data. The per-core bridge translates narrower transfers into single-beat accesses. |
| Shared memory | Write-through caches with explicit software invalidation. The multicore wrapper masks other requests during the lock interval and broadcasts write addresses for reservation invalidation. |

Fetch has one request outstanding and currently issues instructions
more slowly than the execution pipeline could consume them. The spacing
affects forwarding assumptions, CSR visibility and reset/return
sequencing. See [instruction supply](#instruction-supply-and-issue-rate)
before changing the fetch path.

A hart handles aligned data operations through the data cache and
forms trap state in writeback. The current RTL does not propagate AXI
response errors as access faults, and a misaligned store can reach
the bus before trapping. The multicore AMO lock leaves the read half
outside the lock interval. See [BUGS.md](BUGS.md) for those semantics
and the current LR/SC limitations.

## Pipeline

| Stage | Entity | Work |
|---|---|---|
| IF | `spirit_fetch` | PC register (`G_RESET_PC`), drives the instruction port, injects a NOP on flush |
| ID | `spirit_decode`, `spirit_immgen`, `spirit_regfile`, `spirit_hazard` | Decode, immediate, register read with WB bypass, load-use detection |
| EX | `spirit_execute` (`spirit_alu`), `spirit_mul`, `spirit_div`, `spirit_csr` | Forwarding, ALU, branch/jump resolution, CSR read/write, mul/div start |
| MEM | `spirit_memory` + AMO FSM in `cpu_top` | Byte enables, store lane replication, load alignment and sign extension, misalignment detection |
| WB | `spirit_writeback` | Selects load data or ALU result; traps are taken here |

The pipeline registers (`if_id_reg`, `id_ex_reg`, `ex_mem_reg`,
`mem_wb_reg`) all use the priority reset > flush > stall > load. Each
stage also has a valid bit kept in `cpu_top`.

### Instruction supply and issue rate

The front end has one instruction fetch outstanding at a time.
`ibus_req` is not asserted again until the previous response has been
consumed (`ifetch_pending`, `ifetch_data_valid`). An I-cache hit returns
through a registered accept, the cache tag check and a registered response,
so instructions enter IF/ID roughly every five cycles at best. The cycles
between them become bubbles (IF/ID is flushed while `ifetch_stall` is
high). As a result, two dependent instructions are never in adjacent stages
in practice. Several paths rely on that spacing:

- `spirit_mul` and `spirit_div` take their operands from the ID/EX register
  (`id_ex_rs1_val`, `id_ex_rs2_val`), not from the EX forwarding mux.
- MRET flushes EX/MEM and MEM/WB (`ex_mem_flush`), which assumes no older
  instruction is still in MEM.
- CSR writes commit in EX, before older instructions have reached WB.

Raising the fetch rate (prefetch, a fetch buffer) requires revisiting these
paths.

### Stall and flush control

- `pipeline_stall` = halted, WFI waiting, data-bus wait (`dbus_stall`),
  multiplier busy, divider busy, or AMO FSM active. It freezes every
  pipeline register.
- `front_stall` = `pipeline_stall`, fetch in progress, a load-use hazard,
  or the post-reset fill (`pipeline_valid` = 0). It freezes the PC.
- `flush` (IF/ID) = trap entry, MRET, FENCE.I in EX, a taken branch, or a
  jump. `id_ex_flush` adds the hazard bubble. `ex_mem_flush` (EX/MEM and
  MEM/WB) is trap entry or MRET only.
- A PC redirect (`pc_src`) takes priority over a front-end stall, so a
  redirect issued while a fetch is outstanding is not lost. The outstanding
  fetch is discarded.

### Hazards and forwarding

- **EX forwarding:** for rs1 and rs2, EX/MEM `alu_result` has priority,
  then the WB result (`rf_wr_data`, which includes the AMO/SC override),
  then the ID/EX register value. x0 is never forwarded. The forwarded rs2
  is the store data; the forwarded rs1 is the CSR write source and the
  JALR base.
- **ID bypass:** the register file has a synchronous read addressed from
  the instruction in IF (`fetch_instr`), so the data is valid in ID. In ID,
  x0 reads zero, then the current WB write is bypassed, then the WB write
  from the previous cycle (`wb_*_d1`), then the RAM output.
- **Load-use:** `spirit_hazard` stalls when the instruction in EX is a load
  (or an AMO, since AMOs set `mem_read`) whose rd matches rs1 or rs2 in ID.
  It also asserts while the AMO FSM is busy.
- **Control flow:** there is no branch prediction. Branches, JAL and JALR
  all resolve in EX (target = PC + imm, or (rs1 + imm) & ~1), then redirect
  the PC and flush IF/ID and ID/EX. A taken branch or jump whose target has
  bit 1 set does not redirect. Instead it carries an instruction-misaligned
  exception, with the target as `mtval`.

## Decoder generation

`rtl/isadata.toml` is the single source for the ISA tables: opcodes,
funct3/funct5/funct7 values, immediate formats per opcode, the `alu_op` and
`amo_op` enums, reusable `profile` entries, `[[instr]]` entries and
`[[expand]]` templates that stamp out instruction families.
`tools/gen_spirit_decode.py` turns it into three committed files:

- `spirit_isa_pkg.vhd`: opcode and funct constants, `alu_op_t`, `amo_op_t`,
  and the immediate extraction functions.
- `decode.vhd`: a combinational decoder. Its outputs are register fields,
  `reg_write`, `alu_op`, `mem_read`/`mem_write`/`mem_size`/`mem_sign_ext`,
  `branch`/`branch_op`, `jump`/`is_jalr`, CSR controls, `amo_op`, and the
  `illegal_instr`, `ecall`, `ebreak`, `mret`, `wfi`, `fence`, `fence_i`
  flags.
- `immgen.vhd`: the I/S/B/U/J immediate selected by opcode.

Builds use the committed files and never regenerate them implicitly.
`make gen-decode-spirit` regenerates them. `make check-decode-spirit`
diffs the generator output against the committed files (ignoring comment
lines). `alu_src` (immediate or rs2) is decided in `cpu_top` from the
opcode, not in the generated decoder.

## Execution units

- **ALU** (`alu.vhd`, combinational): add, sub, logic, slt/sltu, and shifts
  using a 6-bit shift amount. W variants operate on the low 32 bits (5-bit
  shift amount) and sign-extend the result. LUI passes the immediate; AUIPC
  computes PC + imm; JAL and JALR produce PC + 4. MUL/DIV/CSR operations
  return 0 from the ALU. The EX result mux picks multiplier, then divider,
  then CSR read data (any `csr_op` /= 0), then the ALU.
- **Multiplier** (`mul.vhd`): registers 65-bit sign- or zero-extended
  operands, then forms a combinational 65x65 product for DSP inference. The
  FSM runs IDLE -> CYCLE1 -> CYCLE2 -> DONE, so `busy` stalls the pipeline
  for 3 cycles and the result is valid in DONE. MUL returns `prod[63:0]`,
  MULH/MULHSU/MULHU return `prod[127:64]`, and MULW sign-extends the low 32
  bits of the 32x32 product.
- **Divider** (`div.vhd`): an iterative restoring divider on magnitudes,
  one quotient bit per cycle, with sign correction at the end. It takes 66
  cycles for 64-bit operations and 34 for W variants (start, 64 or 32
  iterations, DONE); `busy` stalls the pipeline for all but the DONE cycle.
  Division by zero and signed overflow are detected at start, go straight
  to DONE and give the spec-defined results. The divider does not start
  while the multiplier is busy.

## Memory stage

`spirit_memory` replicates store data across lanes (byte x8, half x4,
word x2), shifts the byte-enable mask by `addr[2:0]`, and right-aligns and
sign- or zero-extends loads from the 64-bit data word. It raises a load or
store misaligned exception for a half, word or doubleword access that is
not naturally aligned, and an access fault when `dbus_error` is set. The
data request (`dbus_req`) is driven from EX/MEM while the AMO FSM is idle
and EX/MEM carries no exception. `dbus_stall` holds the pipeline until the
memory subsystem returns `d_valid` or `d_fault`.

## Atomics (A extension)

The decoder accepts the AMO opcode with funct3 `010` (.W) or `011` (.D).
The address is rs1 + 0, through the ALU with a zero immediate.

- **LR:** a normal load. When it leaves MEM it sets the reservation
  (`lr_valid`, `lr_addr` = the full address). LR/SC carry special
  `mem_size` encodings whose low two bits select the wrong access size
  (see BUGS.md).
- **SC:** succeeds if the reservation is valid, the address matches exactly,
  and no external invalidation for the same 16-byte block arrives in the
  same cycle. On success the AMO FSM issues the store (state
  `AMO_WRITE_WAIT`) and rd gets 0; on failure there is no bus write and rd
  gets 1. Either way the reservation is cleared. The rd value goes through
  the `amo_result_r` override on the WB path.
- **RMW AMOs** (SWAP/ADD/AND/OR/XOR/MIN/MAX/MINU/MAXU): the read happens on
  the normal load path (`mif_d_write` is forced low for AMOs), and rd gets
  the loaded value through WB. When the read completes, the FSM captures
  the read data, rs2, op and size, then computes the new value
  (`AMO_WRITE_ISSUE`) and holds the write request until it is accepted
  (`AMO_WRITE_WAIT`). Word writes replicate the 32-bit result into both
  halves and use strobes `0x0F` or `0xF0` according to `addr[2]`. An RMW
  AMO clears the reservation.
- The reservation is also cleared by trap entry and by `ext_inv_valid` with
  an address in the same 16-byte block. The block granularity matches the
  16-byte-aligned AXI `awaddr`.
- While the FSM is not idle, `amo_stall` stalls the pipeline and `amo_lock`
  goes to `spirit_mem_cached`. There it blocks new instruction fetches and
  drives `bus_lock_hold`. When the lock drops, the D-cache is invalidated.

## CSRs, traps and interrupts

`spirit_csr` implements:

| CSR | Address | Notes |
|---|---|---|
| `mstatus` | 0x300 | Only MIE (bit 3) and MPIE (bit 7) are stored; all other bits read 0 |
| `misa` | 0x301 | Constant, writes ignored |
| `mie` | 0x304 | Full 64-bit register; bits 3, 7, 11 are used |
| `mtvec` | 0x305 | Full 64-bit register; traps use BASE = bits [63:2], bit 0 = 1 selects vectored mode |
| `mscratch`, `mcause`, `mtval` | 0x340, 0x342, 0x343 | Plain read/write |
| `mepc` | 0x341 | Bit 0 forced to 0 on write |
| `mip` | 0x344 | Read-only: MSIP (3), MTIP (7), MEIP (11) straight from the input pins |
| `mcycle`, `minstret` | 0xB00, 0xB02 | 64-bit, writable; `minstret` counts committed instructions |
| `mcycleh`, `minstreth` | 0xB80, 0xB82 | Read as 0 |
| `mhartid` | 0xF14 | `G_HART_ID` |
| sim halt | 0x7C0 | Any write latches `sim_halt` |

Any other CSR address reads 0 and ignores writes. CSR access executes in
EX. CSRRS/CSRRC with rs1 = x0, and CSRRSI/CSRRCI with uimm = 0, do not
write. In the CSR module, trap entry has priority over MRET, and MRET over
a CSR write.

**Exceptions** are recorded as an internal 4-bit code that travels with the
instruction. Codes equal the mcause values; `EXC_NONE` = `0xF`. Fetch
access fault is set in IF. Illegal instruction, breakpoint and ECALL are
set in ID, in that priority order. Instruction misaligned is set in EX;
load/store misaligned and access faults are set in MEM. An earlier code is
never overwritten.

**Trap entry** happens at WB, when MEM/WB holds a valid instruction, the
pipeline is not stalled and no MRET is pending, and either that instruction
carries an exception or an interrupt is pending. For exceptions,
`mepc` = the faulting PC and the register write is suppressed. For
interrupts, the WB instruction completes and `mepc` = its next PC (the
branch/jump target when one was taken). `mtval` = the target for
instruction-misaligned, the effective address for load/store misaligned or
access faults, and 0 otherwise. Trap entry sets MPIE = MIE and MIE = 0,
flushes the whole pipeline and redirects to `mtvec`: BASE for exceptions,
and BASE + 4 x cause for interrupts in vectored mode.

**Interrupts:** a pending interrupt is `mip & mie` gated by `mstatus.MIE`,
with priority MEI (11) > MSI (3) > MTI (7). The inputs are level signals:
`mtip_in`, `msip_in` and `meip_in` on `spirit_cpu_top`, and per-core
vectors on `spirit_soc_top`.

**MRET** executes in EX. It redirects to `mepc`, sets MIE = MPIE and
MPIE = 1, and flushes the pipeline.

**WFI** sets `wfi_active` when it leaves EX. The pipeline then stalls until
`(mip & mie) /= 0`, regardless of `mstatus.MIE`. Interrupt entry is held
off while `wfi_active` is set, so the WFI reaches WB first and `mepc`
points after it.

**FENCE** invalidates the D-cache. **FENCE.I** invalidates the I-cache and
flushes IF/ID and ID/EX.

**Halt:** a write to CSR 0x7C0 sets `sim_halt`. It passes through a 3-bit
shift register (`halt_delay`) that advances only on non-stalled cycles, so
`halted` latches on the fourth non-stalled cycle after the write. Fetch, the pipeline and register writes stop,
and register-file read port A follows `dbg_gpr_addr`. The testbench uses
this to end a test. The `dbg_gpr_addr`/`dbg_gpr_data` port reads the
register file combinationally at any time.

## Memory subsystem

`spirit_cpu_top` always instantiates `spirit_mem_cached`. It contains two
`spirit_cache` instances and one arbiter/AXI bridge. `spirit_mem_iface`
(an uncached I/D arbiter with the same CPU-side ports) is still in
`sources.mk`, but only `sim/tb_mem_iface_boot.vhd` uses it.

- **Caches** (`spirit_cache`): direct-mapped, 128 lines x 32 bytes (4 KB
  each). Data is in a `bram` instance (64-bit words, for DP16KD
  inference); tags and valid bits are in LUTs. Tags cover address bits
  [31:12]. The index width is fixed at 7 bits, so `G_NUM_LINES` is not a
  free parameter. A read miss fills the line with four 64-bit beats. The
  D-cache is write-through and no-write-allocate: a cacheable store
  invalidates the line if it is present. The address, data and strobes of
  the last cacheable store are kept; if the strobes were `0xFF`, the next
  cacheable load from the same doubleword returns that data instead of
  reading the cache. The `invalidate` input clears all valid bits.
- **Cacheability:** only addresses whose bits [31:28] are `0x2` (flash) or
  `0x8` (RAM) are cached. Everything else is a pass-through single access.
- **Instruction port:** a request is accepted (`i_ack`) when no AMO lock is
  held. The 32-bit word is selected from the 64-bit cache data by
  `addr[2]`.
- **Arbiter / AXI bridge:** the D-cache has priority. Every transaction is
  a single-beat INCR (`len` = 0), with the address aligned to 16 bytes and
  the 64-bit data placed in the 128-bit lane selected by `addr[3]`. Reads
  are always 8 bytes wide; writes use the access size and byte strobes.
  `arlock`/`awlock` are 0, and the response codes are not checked
  (`d_fault` and `i_fault` are tied low).

## Multicore wrapper

`spirit_soc_top` (`G_NUM_CORES` 1..4, `G_RESET_PC`) has the same AXI port
as `spirit_cpu_top`. Core `i` gets `G_HART_ID` = i. All cores share the
clock, the reset and the reset PC; software uses `mhartid` to tell them
apart.

- **Bus lock gating:** while any core holds `bus_lock_hold`, `arvalid` and
  `awvalid` of every other core are masked.
- **Arbiter:** round-robin over the gated masters. A grant lasts until the
  read response (`rvalid` and `rlast`) or the write response (`bvalid`).
  Valids are suppressed in the idle cycle so that no handshake reaches the
  wrong core. Responses go only to the granted core.
- **Reservation invalidation:** when core j completes an AW handshake, its
  `awaddr` is broadcast to every other core as `ext_inv_valid`/`ext_inv_addr`.
- **Coherence:** there is no snooping. The D-caches are write-through, and
  software makes other cores' writes visible with FENCE, which invalidates
  the local D-cache. The SMP firmware does this.
- **Debug outputs:** `halted(3:0)` per core; `pc_out` comes from core 0.
  With `G_NUM_CORES` = 1 the gating and broadcast logic optimizes away.

## Clocking, reset and generics

One clock and one synchronous active-high reset. After reset the core
counts down 5 cycles (`reset_count`), then sets `pipeline_valid` and starts
fetching. The register file is not
reset; its contents are initialized to zero at elaboration. On the ECP5
board top, reset is held until the PLL locks, then for 16 more cycles.

| Generic | Entity | Default | Meaning |
|---|---|---|---|
| `G_RESET_PC` | `spirit_cpu_top`, `spirit_soc_top`, `spirit_fetch` | `0x80000000` | Reset PC (the ECP5 top uses `0x20000000`, flash) |
| `G_HART_ID` | `spirit_cpu_top`, `spirit_csr` | 0 | `mhartid` value |
| `G_NUM_CORES` | `spirit_soc_top`, `spirit_ecp5_top` | 1 | Number of cores (1..4) |
| `G_LINE_BITS`, `G_NUM_LINES`, `G_WRITABLE` | `spirit_cache` | 5, 128, false | Line size, line count, D-cache write support (set per instance in `spirit_mem_cached`) |

## Verification

- **Lint:** `make check` analyzes the `common` packages, the `rtl/`
  sources, `spirit_soc_top` and `sim/tb_cpu.vhd` with GHDL `--warn-error`.
- **Unit tests:** `check` runs any `tests/vunit/tb_*.vhd`. There are none,
  so the step is empty.
- **ISA difftests:** each `tests/isa/<name>.S` program is assembled by
  `tools/asm2hex.py` (`-march=rv64ima_zicsr_zifencei`, `.text` at
  `0x80000000`). It runs on `tb_cpu_spirit` (`sim/tb_cpu.vhd`: a
  `spirit_cpu_top`, a 64 KB AXI4 memory at `0x80000000`, a CLINT stub at
  `0x0200xxxx`). The program ends by writing CSR 0x7C0, and the testbench
  then dumps the registers between `DIFTEST_START` and `DIFTEST_END`.
  `tools/difftest/harness.py` runs the same ELF on
  `qemu-system-riscv64 -M virt -bios none`, reads the registers through
  the QEMU monitor after a fixed delay (1 s), and compares x0..x31. It skips any
  register that is 0 in the RTL but nonzero in QEMU, does not compare
  memory, and is run with `--ignore-pc`.
- **Test sources:** most tests are generated from `tests/testdata.toml` by
  `tools/gen_spirit_tests.py` (`make gen-tests-spirit`; the generated files
  are git-ignored via `tests/isa/.gitignore`). 22 are hand-written (CSR
  ops, counters, traps, interrupts, MRET, WFI, LR/SC, misalignment,
  fences). `tests/skip.mk` holds `BROKEN_SPIRIT`
  (RTL bugs) and `QUIRKS_SPIRIT`. `misalign_load` and `misalign_store` are
  QUIRKS because QEMU may handle misaligned accesses instead of trapping.
- **`make fast`** elaborates the design and runs the `slli` difftest.
- **Other benches:** `make test-spirit-axi-demux` tests the ECP5 AXI demux.
  The boot-path benches in `sim/tb_boot_*.vhd` and `tb_mem_iface_boot.vhd`
  are not run by any target.
- **Decoder drift:** `make check-decode-spirit`.
- **FPGA:** see below.

## FPGA boot and validation

Validation on the board uses firmware that runs instruction tests and
reports through LEDs. There is no UART trace and no debug probe.

### Platform (`fpga/ecp5/spirit_ecp5_top.vhd`)

- Lattice ECP5-5G-EVN (LFE5UM5G-85F). A PLL turns 12 MHz into 24 MHz
  (`spirit_pll_top.v`).
- `spirit_soc_top` with `G_RESET_PC` = `0x20000000`. Core 0 receives MTIP
  and MSIP; MEIP is not connected.
- `spirit_axi_demux`: addresses with bits [31:28] = `0x2` go to `qspi_xip`
  (from `flash`); everything else goes to `spirit_boot_rom`, which is
  generated by `rtl-build/boards/ecp5/gen_boot_rom.py`.

| Address | Device |
|---|---|
| `0x20000000` | SPI flash XIP, read-only; flash offset `0x200000`, x1 Fast Read, 6 MHz SCLK |
| `0x80000000`-`0x80000FFF` | 4 KB BRAM (data, stack); initialized from `$(SPIRIT_BOOT_PROG).bin` |
| `0xA0000030` | 8-bit GPIO output register |
| `0x02000000` / `0x02004000` / `0x0200BFF8` | CLINT `msip` / `mtimecmp` / `mtime` |

### LED protocol

The LEDs are active-low. LED7 (D12) is a heartbeat from bit 23 of a 24 MHz
counter (period about 0.7 s), independent of the CPU. LED6..LED0 (D11..D5)
show GPIO[6:0].

| Heartbeat | Data LEDs | Meaning |
|---|---|---|
| blinking | knight-rider sweep | All tests passed |
| blinking | a number blinking on/off | That test failed |
| blinking | a steady number or pattern | CPU hung after the last GPIO write |
| blinking | all off | CPU never wrote GPIO (boot or bus problem) |
| not blinking | any | Clock or PLL failure |

Firmware convention: write `0x7F` (all data LEDs on) at boot. Keep the test
number in `a0`, loaded before the instruction under test. Jump to a fail
loop that blinks `a0`, or to the sweep when everything passes. Only 7 bits
are shown, so test numbers above 127 appear modulo 128 (the megatest has
231 tests). Tests that also write `a0` to GPIO before running show which
test hung when the display freezes.

### Test program template

```asm
    .section .text
    .globl _start
_start:
    lui   s1, 0xA0
    slli  s1, s1, 12            # s1 = 0xA000_0000 (GPIO base, kept in s1)
    li    a0, 0x7F
    sw    a0, 0x30(s1)          # boot signal
    lui   t0, 0x2004            # 0x0200_4000 = mtimecmp
    li    t1, -1
    sd    t1, 0(t0)             # keep the timer quiet

    # --- test N ---
    li    a0, N                 # test number first, so a hang is attributable
    li    t1, <op1>
    li    t2, <op2>
    <insn> t3, t1, t2
    li    t4, <expected>
    bne   t3, t4, fail
    # ... more tests ...
    j     pass_sweep            # knight-rider loop writing 0x01..0x40

fail:
    sw    a0, 0x30(s1)
1:  li    t0, 500000            # delay
2:  addi  t0, t0, -1
    bnez  t0, 2b
    sw    zero, 0x30(s1)
    li    t0, 500000
3:  addi  t0, t0, -1
    bnez  t0, 3b
    sw    a0, 0x30(s1)
    j     1b
```

### Firmware

- `fpga/ecp5/spirit_megatest.S`: single-core suite, 231 tests in batches
  alu, ldst, branch, mul, div, csr, exc, timer, wfi, mtvec_vec, counters
  and negative. It is committed. Its header names
  `tools/gen_spirit_megatest.py` as the generator, but the generator's
  inputs (`fpga/ecp5/spirit_fpga_test_*.S`) are not in the repository, so
  edit the committed file directly.
- `fpga/ecp5/spirit_smp_test.S`: 2-core test (`mhartid`, shared memory,
  LR.D/SC.D cross-core invalidation, AMOADD.D, AMOSWAP.D). It shows test
  progress on the LEDs.

`fpga/ecp5/gen_spirit_bin.sh [--flash] <src.S> [out.bin]` assembles with
`rv64ima_zicsr_zifencei` and links with `spirit_flash_boot.ld` (`.text` at
`0x20000000`, data and stack in BRAM) or `spirit_boot.ld` (`.text` at
`0x80000000`). It also prints the disassembly.

### Build flow

Always synthesize in Docker (the targets bound memory; host synthesis can
run out of memory):

```sh
make docker-synth-spirit-ecp5                 # bitstream (BRAM init = $(SPIRIT_BOOT_PROG), default spirit_megatest)
make program-spirit-ecp5                      # load bitstream (openFPGALoader)
make spirit-flash-test SPIRIT_FLASH_PROG=spirit_megatest   # build *_flash.bin, write flash at 0x200000, program
make spirit-flash-write FIRMWARE=fpga/ecp5/foo_flash.bin   # write any flash image
make docker-synth-spirit-ecp5-smp SPIRIT_SMP_CORES=2       # multi-core bitstream
make docker-flash-diag-ecp5 && make program-flash-diag     # flash XIP check without a CPU
```

The `-smp` target cannot pass generics through the GHDL yosys plugin, so it
edits the sources with `sed`. It sets the default of `G_NUM_CORES` in
`spirit_ecp5_top.vhd` and changes `G_NUM_LINES` in `spirit_mem_cached.vhd`
to `SPIRIT_SMP_CACHE_LINES`, which defaults to 64 (this breaks the cache
index; see BUGS.md). It restores both files
from `*.smp_bak` afterwards. If the build is interrupted, restore the
`.smp_bak` files by hand.

### Pitfalls

- **Stale bitstreams:** `make` rebuilds only from timestamps. Changing
  `SPIRIT_BOOT_PROG` to an older binary does not trigger a rebuild. Run
  `make clean` (it removes the ECP5 JSON, config, bitstream, generated boot
  ROM and firmware objects) before switching programs, or whenever `make`
  says there is nothing to do but you expect a change.
- **All-zero `.bram_init` sections:** nextpnr writes `.bram_init` sections
  with all-zero data in the text config. They are a red herring: ecppack
  takes BRAM contents from the tile configuration. Do not post-process the
  config. If BRAM contents look wrong, do a clean synthesis.
- **File ownership:** the Docker targets run as the invoking user
  (`ECP5_DOCKER_RUN` in rtl-build), so `make clean` can remove the outputs.
  Files left over from older root-run builds need `sudo rm`.

### Debugging commands

```sh
docker ps --filter ancestor=coretensor-ecp5-synth          # synthesis running?
docker logs --tail 5 <container>                           # progress
docker logs <container> 2>&1 | grep -i 'DP16KD\|EBR'       # BRAM use
riscv64-unknown-elf-objdump -d fpga/ecp5/spirit_megatest.elf | head -40
head -3 fpga/ecp5/spirit_boot_rom_synth.vhd                # "-- Source: <bin>" names the embedded binary
xxd fpga/ecp5/spirit_megatest.bin | head -5                # compare with the ROM init data
```


## Source entry points

Start at [CPU top](rtl/cpu_top.vhd), [cached memory interface](rtl/spirit_mem_cached.vhd)
and [multicore wrapper](rtl/spirit_soc_top.vhd). The compile-order
groups are in [sources.mk](sources.mk). Run `make gen-tests-spirit`
separately before `make check` when validating a fresh checkout,
so make discovers the generated ISA programs.
