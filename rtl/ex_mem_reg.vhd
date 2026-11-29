-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT EX/MEM Pipeline Register
-- VHDL-2008
-- Priority: rst > flush > stall > normal

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_ex_mem_reg is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        flush : in  std_logic;
        stall : in  std_logic;

        -- Inputs
        in_pc            : in  word_t;
        in_alu_result    : in  word_t;
        in_branch_target : in  word_t;
        in_rs2_val       : in  word_t;
        in_rd            : in  reg_addr_t;
        in_reg_write     : in  std_logic;
        in_mem_read      : in  std_logic;
        in_mem_write     : in  std_logic;
        in_mem_size      : in  std_logic_vector(2 downto 0);
        in_mem_sign_ext  : in  std_logic;
        in_amo_op        : in  amo_op_t;
        in_next_pc       : in  word_t;
        in_exc           : in  exc_code_t;

        -- Outputs
        out_pc            : out word_t;
        out_alu_result    : out word_t;
        out_branch_target : out word_t;
        out_rs2_val       : out word_t;
        out_rd            : out reg_addr_t;
        out_reg_write     : out std_logic;
        out_mem_read      : out std_logic;
        out_mem_write     : out std_logic;
        out_mem_size      : out std_logic_vector(2 downto 0);
        out_mem_sign_ext  : out std_logic;
        out_amo_op        : out amo_op_t;
        out_next_pc       : out word_t;
        out_exc           : out exc_code_t
    );
end entity spirit_ex_mem_reg;

architecture rtl of spirit_ex_mem_reg is
begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or flush = '1' then
                out_pc            <= (others => '0');
                out_alu_result    <= (others => '0');
                out_branch_target <= (others => '0');
                out_rs2_val       <= (others => '0');
                out_rd            <= (others => '0');
                out_reg_write     <= '0';
                out_mem_read      <= '0';
                out_mem_write     <= '0';
                out_mem_size      <= (others => '0');
                out_mem_sign_ext  <= '0';
                out_amo_op        <= AMO_NONE;
                out_next_pc       <= (others => '0');
                out_exc           <= EXC_NONE;
            elsif stall = '0' then
                out_pc            <= in_pc;
                out_alu_result    <= in_alu_result;
                out_branch_target <= in_branch_target;
                out_rs2_val       <= in_rs2_val;
                out_rd            <= in_rd;
                out_reg_write     <= in_reg_write;
                out_mem_read      <= in_mem_read;
                out_mem_write     <= in_mem_write;
                out_mem_size      <= in_mem_size;
                out_mem_sign_ext  <= in_mem_sign_ext;
                out_amo_op        <= in_amo_op;
                out_next_pc       <= in_next_pc;
                out_exc           <= in_exc;
            end if;
        end if;
    end process;

end architecture rtl;
