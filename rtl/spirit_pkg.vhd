-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- RV64IMA M-mode MCU Core Types Package
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package spirit_pkg is

    -- Core data types (64-bit XLEN)
    subtype word_t is std_logic_vector(63 downto 0);
    subtype halfword_t is std_logic_vector(31 downto 0);
    subtype byte_t is std_logic_vector(7 downto 0);

    -- Register file
    subtype reg_addr_t is unsigned(4 downto 0);  -- 0-31 registers

    -- Memory access size encoding (funct3 for load/store)
    subtype mem_size_t is std_logic_vector(2 downto 0);

    -- Exception code (internal pipeline encoding)
    subtype exc_code_t is std_logic_vector(3 downto 0);

    -- CSR types
    subtype csr_addr_t is std_logic_vector(11 downto 0);

    -- GPR array
    type gpr_array_t is array (0 to 31) of word_t;

    -- NOP instruction (ADDI x0, x0, 0)
    constant NOP_INSTR : std_logic_vector(31 downto 0) := x"00000013";

    -- Exception causes (M-mode only)
    -- Values match RISC-V mcause codes directly
    constant EXC_NONE              : exc_code_t := "1111";  -- sentinel, not a spec code
    constant EXC_INST_MISALIGN     : exc_code_t := "0000";  -- mcause 0
    constant EXC_INST_ACCESS_FAULT : exc_code_t := "0001";  -- mcause 1
    constant EXC_ILLEGAL_INSTR     : exc_code_t := "0010";  -- mcause 2
    constant EXC_BREAKPOINT        : exc_code_t := "0011";  -- mcause 3
    constant EXC_LOAD_MISALIGN     : exc_code_t := "0100";  -- mcause 4
    constant EXC_LOAD_ACCESS_FAULT : exc_code_t := "0101";  -- mcause 5
    constant EXC_STORE_MISALIGN    : exc_code_t := "0110";  -- mcause 6
    constant EXC_STORE_ACCESS_FAULT: exc_code_t := "0111";  -- mcause 7
    constant EXC_ECALL_MMODE       : exc_code_t := "1011";  -- mcause 11

    -- Register zero constant (x0)
    constant REG_ZERO : std_logic_vector(4 downto 0) := "00000";

end package spirit_pkg;
