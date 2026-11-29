<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# FPGA Validation: SPIRIT Instruction Testing on ECP5

> Note: this is the validation log from the g6 monorepo. The per-instruction
> `fpga_test_*` programs it mentions are no longer in the repository; the
> current firmware is `fpga/ecp5/spirit_megatest.S` (all ISA tests) and
> `spirit_smp_test.S`. Commands below use the current target names.

Systematic validation of every SPIRIT instruction on ECP5 hardware.
No trace buffer — LEDs are the ONLY diagnostic output.

## Hardware Setup

- **Board:** ECP5-5G-EVN (LFE5UM5G-85F), 24 MHz PLL
- **Memory:** 4KB boot ROM at 0xFFFF0000, 1KB DRAM at 0x0000
- **GPIO:** 8-bit register at 0xA000_0030
- **Output:** LEDs only (no UART trace, no debug probe)

## LED Protocol

| LED | Signal | Meaning |
|-----|--------|---------|
| LED7 (D12) | heartbeat | FPGA fabric alive (blink ~0.75Hz) |
| LED6..LED0 (D11..D5) | GPIO[6:0] | 7-bit test status code |

### Diagnostic Patterns

| Heartbeat | Data LEDs | Diagnosis |
|-----------|-----------|-----------|
| blinking | knight rider sweep | ALL PASS |
| blinking | blinking a number | Test N failed (wrong result) |
| blinking | stuck on number | CPU hung executing test N |
| blinking | all OFF | CPU never reached test code (boot/AXI bug) |
| NOT blinking | any | FPGA clock/PLL failure |

### Software Convention

- `0x00` = boot reached (all data LEDs off)
- `0x01..0x7E` = currently running test N
- Knight rider sweep across 7 LEDs = ALL PASS
- Blinking between test# and 0x00 = test N FAILED
- Frozen at test# (no blink) = CPU HUNG on test N

## Build Flow

```bash
# Clean + synthesize in Docker (ALWAYS use Docker — OOM protection):
make docker-synth-spirit-ecp5 SPIRIT_BOOT_PROG=fpga_test_branch

# Program FPGA:
make program-spirit-ecp5
```

For M-extension tests, pass `-march` in `gen_flash_bin.sh`:
```bash
./gen_flash_bin.sh fpga_test_mext.S fpga_test_mext.bin rv64ima_zicsr
```

### Forcing a clean rebuild

If `make` says "Nothing to be done", the bitstream is cached. Force a rebuild:
```bash
# Clean all ECP5 artifacts:
make clean

# Then rebuild:
make docker-synth-spirit-ecp5 SPIRIT_BOOT_PROG=fpga_test_branch
```

## Known Pitfalls

### DO NOT patch .bram_init sections in the config file

nextpnr writes `.bram_init` sections with all-zero data due to a known bug.
**Do NOT** try to post-process the config file (`patch_bram_init.py`) —
the patched config produces an identical bitstream because ecppack gets
BRAM init data from the tile configuration, not `.bram_init` sections.
The all-zeros `.bram_init` sections are a red herring.  A clean synthesis
from scratch is the correct fix.

### Docker file ownership

The Docker targets run the container as the invoking user
(`ECP5_DOCKER_RUN` in rtl-build), so generated files (`.json`, `.config`,
`.bit`, `spirit_boot_rom_synth.vhd`) are owned by you and `make clean`
removes them. (Older g6 builds ran as root; delete any leftover root-owned
files with sudo.)

### Switching boot programs

When changing `SPIRIT_BOOT_PROG`, `make` may skip the rebuild if the bitstream
is newer than sources.  Always `make clean` before switching programs.

## Debugging Commands

```bash
# Check synthesis container status:
docker ps --filter ancestor=coretensor-ecp5-synth
docker logs --tail 5 <container_id>

# Verify boot ROM binary content:
riscv64-unknown-elf-objdump -d fpga/ecp5/fpga_test_branch.elf | head -40

# Verify boot ROM VHDL was generated from correct binary:
head -3 fpga/ecp5/spirit_boot_rom_synth.vhd
# Should show: "Source: fpga/ecp5/<your_test>.bin"

# Check BRAM utilization in nextpnr output:
docker logs <container_id> 2>&1 | grep -i "DP16KD\|BRAM\|EBR"

# Verify binary matches ROM VHDL data:
xxd fpga/ecp5/fpga_test_branch.bin | head -5
# Compare with rom_0(0), rom_1(0), etc. in boot_rom_synth.vhd
```

## Test Program Template

```asm
.section .text
.globl _start
_start:
    # GPIO base in s1 (persists across all tests)
    lui   s1, 0xA0
    slli  s1, s1, 12        # s1 = 0xA000_0000

    # Boot signal
    sw    zero, 0x30(s1)     # GPIO = 0x00

    # --- Test N ---
    li    a0, N              # pre-load test# BEFORE instruction under test
    li    t1, <operand1>
    li    t2, <operand2>
    <instruction> t3, t1, t2
    li    t4, <expected>
    bne   t3, t4, fail

    # ALL PASS — knight rider sweep
    j     pass_sweep

fail:
    # Blink error code on/off
    sw    a0, 0x30(s1)
    li    t0, 3000000
.d1: addi t0, t0, -1
    bnez  t0, .d1
    sw    zero, 0x30(s1)
    li    t0, 3000000
.d2: addi t0, t0, -1
    bnez  t0, .d2
    sw    a0, 0x30(s1)
    j     fail+4             # back to .d1 equivalent
```

Key: `li a0, N` appears BEFORE the tested instruction. If that instruction
hangs the CPU, GPIO already shows which test caused it (frozen, no blink).

## Test Batches

| Batch | File | -march | Instructions | Count |
|-------|------|--------|-------------|-------|
| 1 | fpga_test_alu.S | rv64i_zicsr | ALU reg + imm + W-variant + upper-imm | 34 |
| 2 | fpga_test_branch.S | rv64i_zicsr | BEQ..BGEU, JAL, JALR | 8 |
| 3 | fpga_test_mem.S | rv64i_zicsr | LB..LWU, SB..SD | 11 |
| 4 | fpga_test_mext.S | rv64ima_zicsr | MUL..REMUW | 13 |
| 5 | fpga_test_amo.S | rv64ima_zicsr | LR/SC, AMO*.W/D | 22 |
| 6 | fpga_test_csr.S | rv64i_zicsr | CSRRW..CSRRCI | 6 |
| 7 | fpga_test_system.S | rv64i_zicsr | ECALL, MRET, WFI, FENCE, etc | 8 |

## Full Instruction Checklist

### RV64I — ALU Register (10)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| ADD | 1 | 1-3 | PASS |
| SUB | 1 | 4-6 | PASS |
| AND | 1 | 7-9 | PASS |
| OR | 1 | 10-12 | PASS |
| XOR | 1 | 13-15 | PASS |
| SLT | 1 | 16-18 | PASS |
| SLTU | 1 | 19-21 | PASS |
| SLL | 1 | 22-24 | PASS |
| SRL | 1 | 25-27 | PASS |
| SRA | 1 | 28-30 | PASS |

### RV64I — ALU Immediate (9)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| ADDI | 1 | 31-32 | PASS |
| ANDI | 1 | 33-34 | PASS |
| ORI | 1 | 35-36 | PASS |
| XORI | 1 | 37-38 | PASS |
| SLTI | 1 | 39-40 | PASS |
| SLTIU | 1 | 41-42 | PASS |
| SLLI | 1 | 43-44 | PASS |
| SRLI | 1 | 45-46 | PASS |
| SRAI | 1 | 47-48 | PASS |

### RV64I — ALU W-Variants (9)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| ADDW | 1 | 49-50 | PASS |
| SUBW | 1 | 51-52 | PASS |
| ADDIW | 1 | 53-54 | PASS |
| SLLW | 1 | 55-56 | PASS |
| SRLW | 1 | 57-58 | PASS |
| SRAW | 1 | 59-60 | PASS |
| SLLIW | 1 | 61-62 | PASS |
| SRLIW | 1 | 63-64 | PASS |
| SRAIW | 1 | 65-66 | PASS |

### RV64I — Upper Immediate (2)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| LUI | 1 | 67-68, 71-72 | PASS |
| AUIPC | 1 | 69-70 | PASS |

### RV64I — Jumps (2)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| JAL | 2 | 19-21 | untested |
| JALR | 2 | 22-24 | untested |

### RV64I — Branches (6)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| BEQ | 2 | 1-3 | untested |
| BNE | 2 | 4-6 | untested |
| BLT | 2 | 7-9 | untested |
| BGE | 2 | 10-12 | untested |
| BLTU | 2 | 13-15 | untested |
| BGEU | 2 | 16-18 | untested |

### RV64I — Loads (7)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| LB | 3 | — | untested |
| LBU | 3 | — | untested |
| LH | 3 | — | untested |
| LHU | 3 | — | untested |
| LW | 3 | — | untested |
| LWU | 3 | — | untested |
| LD | 3 | — | untested |

### RV64I — Stores (4)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| SB | 3 | — | untested |
| SH | 3 | — | untested |
| SW | 3 | — | untested |
| SD | 3 | — | untested |

### RV64I — System (1)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| FENCE | 7 | — | untested |

### SPIRITM — Multiply/Divide (8)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| MUL | 4 | — | untested |
| MULH | 4 | — | untested |
| MULHSU | 4 | — | untested |
| MULHU | 4 | — | untested |
| DIV | 4 | — | untested |
| DIVU | 4 | — | untested |
| REM | 4 | — | untested |
| REMU | 4 | — | untested |

### SPIRITM — W-Variants (5)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| MULW | 4 | — | untested |
| DIVW | 4 | — | untested |
| DIVUW | 4 | — | untested |
| REMW | 4 | — | untested |
| REMUW | 4 | — | untested |

### SPIRITA — Atomic (22)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| LR.W | 5 | — | untested |
| SC.W | 5 | — | untested |
| LR.D | 5 | — | untested |
| SC.D | 5 | — | untested |
| AMOSWAP.W | 5 | — | untested |
| AMOADD.W | 5 | — | untested |
| AMOAND.W | 5 | — | untested |
| AMOOR.W | 5 | — | untested |
| AMOXOR.W | 5 | — | untested |
| AMOMAX.W | 5 | — | untested |
| AMOMAXU.W | 5 | — | untested |
| AMOMIN.W | 5 | — | untested |
| AMOMINU.W | 5 | — | untested |
| AMOSWAP.D | 5 | — | untested |
| AMOADD.D | 5 | — | untested |
| AMOAND.D | 5 | — | untested |
| AMOOR.D | 5 | — | untested |
| AMOXOR.D | 5 | — | untested |
| AMOMAX.D | 5 | — | untested |
| AMOMAXU.D | 5 | — | untested |
| AMOMIN.D | 5 | — | untested |
| AMOMINU.D | 5 | — | untested |

### Zicsr (6)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| CSRRW | 6 | — | untested |
| CSRRS | 6 | — | untested |
| CSRRC | 6 | — | untested |
| CSRRWI | 6 | — | untested |
| CSRRSI | 6 | — | untested |
| CSRRCI | 6 | — | untested |

### Zifencei (1)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| FENCE.I | 7 | — | untested |

### Privileged (6)

| Instruction | Batch | Tests | FPGA Status |
|-------------|-------|-------|-------------|
| ECALL | 7 | — | untested |
| EBREAK | 7 | — | untested |
| MRET | 7 | — | untested |
| SRET | 7 | — | untested |
| WFI | 7 | — | untested |
| SFENCE.VMA | 7 | — | untested |
