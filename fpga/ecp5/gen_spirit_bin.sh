#!/bin/bash
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Build SPIRIT MCU test program
# Output: raw binary suitable for gen_boot_rom.py or flash programming
#
# Usage: ./gen_spirit_bin.sh [--flash] <source.S> [output.bin]
#   --flash: link .text at 0x20000000 (flash XIP) instead of 0x80000000 (BRAM)
#   Default output: same basename as source with .bin extension
set -euo pipefail

cd "$(dirname "$0")"

# Parse --flash flag
LINKER_SCRIPT="spirit_boot.ld"
TEXT_ADDR="0x80000000"
if [[ "${1:-}" == "--flash" ]]; then
    LINKER_SCRIPT="spirit_flash_boot.ld"
    TEXT_ADDR="0x20000000"
    shift
fi

SRC="${1:?Usage: gen_spirit_bin.sh [--flash] <source.S> [output.bin]}"
BASE="${SRC%.S}"
OUT="${2:-${BASE}.bin}"

echo "=== Assembling ${SRC} (RV64IMA) ==="
riscv64-unknown-elf-as -march=rv64ima_zicsr_zifencei -mabi=lp64 -o "${BASE}.o" "${SRC}"

echo "=== Linking (.text at ${TEXT_ADDR}) ==="
riscv64-unknown-elf-ld -o "${BASE}.elf" -T "${LINKER_SCRIPT}" "${BASE}.o"

echo "=== Extracting binary ==="
riscv64-unknown-elf-objcopy -O binary "${BASE}.elf" "${OUT}"

echo "=== Disassembly ==="
riscv64-unknown-elf-objdump -d "${BASE}.elf"

echo "=== Done ==="
ls -la "${OUT}"
