#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
"""
SPIRIT Assembly to Hex Converter
Convert .S assembly files to .hex format for simulation
"""

import argparse
import subprocess
import sys
from pathlib import Path

def assemble_to_hex(input_file, output_file=None):
    """Convert RISC-V assembly to hex format"""
    if not output_file:
        output_file = input_file.with_suffix('.hex')

    obj_file = input_file.with_suffix('.o')
    elf_file = input_file.with_suffix('.elf')
    bin_file = input_file.with_suffix('.bin')

    try:
        # Assemble (RV64IMA + Zicsr)
        subprocess.run([
            'riscv64-unknown-elf-as',
            '-march=rv64ima_zicsr_zifencei', '-mabi=lp64',
            '-o', str(obj_file),
            str(input_file)
        ], check=True)

        # Link to binary
        subprocess.run([
            'riscv64-unknown-elf-ld',
            '-o', str(elf_file),
            '-Ttext', '0x80000000',  # virt machine RAM base
            str(obj_file)
        ], check=True)

        # Extract binary
        subprocess.run([
            'riscv64-unknown-elf-objcopy',
            '-O', 'binary',
            str(elf_file),
            str(bin_file)
        ], check=True)

        # Convert to hex (one 32-bit word per line)
        with open(bin_file, 'rb') as f, open(output_file, 'w') as out:
            while True:
                data = f.read(4)  # 32-bit words (instructions are 32-bit)
                if not data:
                    break
                # Pad if needed
                data = data.ljust(4, b'\0')
                word = int.from_bytes(data, byteorder='little')
                out.write(f'{word:08x}\n')

    except subprocess.CalledProcessError as e:
        print(f"Assembly failed: {e}")
        return False
    finally:
        # Clean up intermediate files (but keep .elf for QEMU difftest)
        for f in [obj_file, bin_file]:
            f.unlink(missing_ok=True)

    return True

def main():
    parser = argparse.ArgumentParser(description='SPIRIT Assembly to Hex Converter')
    parser.add_argument('input', help='Input .S file')
    parser.add_argument('-o', '--output', help='Output .hex file')

    args = parser.parse_args()

    input_file = Path(args.input)
    output_file = Path(args.output) if args.output else None

    if not input_file.exists():
        print(f"Input file {input_file} not found")
        return 1

    if assemble_to_hex(input_file, output_file):
        return 0
    else:
        return 1

if __name__ == '__main__':
    sys.exit(main())
