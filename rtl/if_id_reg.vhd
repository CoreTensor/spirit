-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT IF/ID Pipeline Register
-- VHDL-2008
-- Priority: rst > flush > stall > normal

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;

entity spirit_if_id_reg is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        flush : in  std_logic;
        stall : in  std_logic;

        -- Inputs from fetch
        in_pc    : in  word_t;
        in_instr : in  std_logic_vector(31 downto 0);
        in_exc   : in  exc_code_t;

        -- Outputs to decode
        out_pc    : out word_t;
        out_instr : out std_logic_vector(31 downto 0);
        out_exc   : out exc_code_t
    );
end entity spirit_if_id_reg;

architecture rtl of spirit_if_id_reg is
begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                out_pc    <= (others => '0');
                out_instr <= NOP_INSTR;
                out_exc   <= EXC_NONE;
            elsif flush = '1' then
                out_pc    <= (others => '0');
                out_instr <= NOP_INSTR;
                out_exc   <= EXC_NONE;
            elsif stall = '0' then
                out_pc    <= in_pc;
                out_instr <= in_instr;
                out_exc   <= in_exc;
            end if;
        end if;
    end process;

end architecture rtl;
