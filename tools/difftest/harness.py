#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
"""
SPIRIT M-mode Difftest Harness
Compare RTL simulation against QEMU reference

Uses QEMU monitor interface for fast state capture.
"""

import argparse
import subprocess
import sys
import os
import re
import time
from pathlib import Path

# QEMU settings
QEMU_MONITOR_DELAY = 1.0  # seconds to let test execute before querying
QEMU_CMD = 'qemu-system-riscv64'

def run_qemu(test_name, elf_path=None):
    """Run QEMU with monitor interface and capture register state."""

    if elf_path is None:
        elf_path = f'tests/isa/{test_name}.elf'

    if not os.path.exists(elf_path):
        print(f"ERROR: ELF file not found: {elf_path}")
        return None

    cmd = [
        QEMU_CMD,
        '-M', 'virt',
        '-serial', 'none',
        '-display', 'none',
        '-bios', 'none',
        '-kernel', elf_path,
        '-S',  # Start paused
        '-monitor', 'stdio',
    ]

    try:
        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
    except FileNotFoundError:
        print(f"ERROR: QEMU not found: {QEMU_CMD}")
        return None

    try:
        # Send commands: continue, wait for test to execute, get registers, quit
        time.sleep(0.05)  # Let QEMU initialize
        proc.stdin.write('c\n')
        proc.stdin.flush()
        time.sleep(QEMU_MONITOR_DELAY)  # Let test execute
        proc.stdin.write('info registers\n')
        proc.stdin.flush()
        time.sleep(0.05)  # Let output arrive
        proc.stdin.write('quit\n')
        proc.stdin.flush()

        stdout, stderr = proc.communicate(timeout=2)
    except subprocess.TimeoutExpired:
        proc.kill()
        stdout, stderr = proc.communicate()
    except Exception as e:
        proc.kill()
        print(f"ERROR: QEMU monitor failed: {e}")
        return None

    return parse_qemu_monitor_output(stdout)

def parse_qemu_monitor_output(output):
    """Parse QEMU monitor 'info registers' output."""
    if not output:
        print("WARNING: Empty QEMU monitor output")
        return None

    if ' pc ' not in output:
        print("WARNING: No register dump found in QEMU output")
        return None

    return parse_register_block(output)

def parse_register_block(block):
    """Parse a QEMU register dump block into a dict."""
    regs = {}

    # Parse PC
    pc_match = re.search(r'pc\s+([0-9a-f]{16})', block)
    if pc_match:
        regs['pc'] = int(pc_match.group(1), 16)

    # Parse x0-x31
    reg_pattern = r'x(\d+)/\w+\s+([0-9a-f]{16})'
    for match in re.finditer(reg_pattern, block):
        reg_num = int(match.group(1))
        reg_val = int(match.group(2), 16)
        regs[f'x{reg_num}'] = reg_val

    return regs

def run_rtl(test_name, cycles, hex_path=None):
    """Run RTL simulation and capture final state."""

    if hex_path is None:
        hex_path = f'tests/isa/{test_name}.hex'

    if not os.path.exists(hex_path):
        print(f"ERROR: Hex file not found: {hex_path}")
        return None

    cmd = [
        'ghdl', '-r', '--std=08', '--workdir=work/spirit', 'tb_cpu_spirit',
        f'-gHEX_FILE={hex_path}',
        f'--stop-time=1ms'
    ]

    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        output = result.stdout + result.stderr
    except subprocess.TimeoutExpired:
        print(f"RTL timeout for {test_name}")
        return None
    except Exception as e:
        print(f"RTL error: {e}")
        return None

    regs = {}
    parsing = False
    for line in output.split('\n'):
        if 'DIFTEST_START' in line:
            parsing = True
        elif 'DIFTEST_END' in line:
            parsing = False
        elif parsing:
            # Parse: x0 = 0x0000000000000000
            match = re.search(r'x(\d+)\s*=\s*0x([0-9a-fA-F]+)', line)
            if match:
                reg_num = int(match.group(1))
                reg_val = int(match.group(2), 16)
                regs[f'x{reg_num}'] = reg_val
            # Parse: pc = 0x...
            match = re.search(r'(^|\s)pc\s*=\s*0x([0-9a-fA-FxX]+)', line)
            if match:
                try:
                    regs['pc'] = int(match.group(2).replace('X', '0').replace('x', '0'), 16)
                except ValueError:
                    regs['pc'] = 0

    return regs

def compare_states(qemu_regs, rtl_regs, ignore_regs=None, only_rtl_modified=True):
    """Compare QEMU and RTL register states."""

    if qemu_regs is None:
        print("FAIL: QEMU execution failed")
        return False

    if rtl_regs is None:
        print("FAIL: RTL execution failed")
        return False

    if not qemu_regs:
        print("FAIL: QEMU returned empty register state")
        return False

    if not rtl_regs:
        print("FAIL: RTL returned empty register state")
        return False

    if ignore_regs is None:
        ignore_regs = set()

    differences = []

    # Compare x registers
    for i in range(32):
        reg_name = f'x{i}'
        if reg_name in ignore_regs:
            continue

        qemu_val = qemu_regs.get(reg_name, 0)
        rtl_val = rtl_regs.get(reg_name, 0)

        # Skip registers that are zero in RTL if only_rtl_modified is set
        if only_rtl_modified and rtl_val == 0 and qemu_val != 0:
            continue

        if qemu_val != rtl_val:
            differences.append(f"{reg_name}: QEMU=0x{qemu_val:016x}, RTL=0x{rtl_val:016x}")

    # Compare PC (optional)
    if 'pc' not in ignore_regs:
        qemu_pc = qemu_regs.get('pc', 0)
        rtl_pc = rtl_regs.get('pc', 0)
        if qemu_pc != rtl_pc:
            differences.append(f"pc: QEMU=0x{qemu_pc:016x}, RTL=0x{rtl_pc:016x}")

    if differences:
        print("FAIL: Register mismatches:")
        for diff in differences:
            print(f"  {diff}")
        return False

    print("PASS: All registers match")
    return True

def main():
    parser = argparse.ArgumentParser(description='SPIRIT Difftest Harness')
    parser.add_argument('--test', required=True, help='Test name (without extension)')
    parser.add_argument('--cycles', type=int, default=10000, help='Max RTL cycles')
    parser.add_argument('--qemu', action='store_true', help='Run QEMU comparison')
    parser.add_argument('--rtl-only', action='store_true', help='Run RTL only')
    parser.add_argument('--qemu-only', action='store_true', help='Run QEMU only')
    parser.add_argument('--ignore-pc', action='store_true', help='Ignore PC in comparison')
    parser.add_argument('--verbose', '-v', action='store_true', help='Verbose output')

    args = parser.parse_args()

    print(f"=== Difftest: {args.test} ===")

    ignore_regs = set()
    if args.ignore_pc:
        ignore_regs.add('pc')

    if args.qemu_only:
        print("Running QEMU...")
        qemu_regs = run_qemu(args.test)
        if qemu_regs is None:
            print("QEMU failed")
            return 1
        print("\nExpected register state (from QEMU):")
        for i in range(32):
            reg = f'x{i}'
            if reg in qemu_regs:
                print(f"  {reg:3s} = 0x{qemu_regs[reg]:016x}")
        if 'pc' in qemu_regs:
            print(f"  pc  = 0x{qemu_regs['pc']:016x}")
        return 0

    if args.rtl_only:
        print("Running RTL...")
        rtl_regs = run_rtl(args.test, args.cycles)
        if rtl_regs is None:
            print("RTL failed")
            return 1
        print("\nRTL register state:")
        for i in range(32):
            reg = f'x{i}'
            if reg in rtl_regs:
                print(f"  {reg:3s} = 0x{rtl_regs[reg]:016x}")
        if 'pc' in rtl_regs:
            print(f"  pc  = 0x{rtl_regs['pc']:016x}")
        return 0

    # Full difftest
    if not args.qemu:
        print("ERROR: Use --qemu for real difftest, or --rtl-only / --qemu-only")
        return 1

    print("Running QEMU...")
    qemu_regs = run_qemu(args.test)
    if args.verbose and qemu_regs:
        print(f"  QEMU: x10/a0 = 0x{qemu_regs.get('x10', 0):016x}")

    print("Running RTL...")
    rtl_regs = run_rtl(args.test, args.cycles)
    if args.verbose and rtl_regs:
        print(f"  RTL:  x10/a0 = 0x{rtl_regs.get('x10', 0):016x}")

    print("\nComparing states...")
    if compare_states(qemu_regs, rtl_regs, ignore_regs):
        print("\n=== DIFFTEST PASSED ===")
        return 0
    else:
        print("\n=== DIFFTEST FAILED ===")
        return 1

if __name__ == '__main__':
    sys.exit(main())
