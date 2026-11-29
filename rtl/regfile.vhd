-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Register File (Synchronous Read)
-- VHDL-2008
-- 32x64-bit, 2R/1W, write-first, x0 hardwired to zero

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.safe_numeric_pkg.all;

entity spirit_regfile is
    port (
        clk       : in  std_logic;
        rd_en     : in  std_logic;

        -- Read port A (rs1)
        rd_addr_a : in  reg_addr_t;
        rd_data_a : out word_t;

        -- Read port B (rs2)
        rd_addr_b : in  reg_addr_t;
        rd_data_b : out word_t;

        -- Write port
        wr_en     : in  std_logic;
        wr_addr   : in  reg_addr_t;
        wr_data   : in  word_t;

        -- Debug port (read-only, for testbench register dump)
        dbg_addr  : in  reg_addr_t;
        dbg_data  : out word_t
    );
end entity spirit_regfile;

architecture rtl of spirit_regfile is

    signal regs : gpr_array_t := (others => (others => '0'));
    signal rd_data_a_reg : word_t := (others => '0');
    signal rd_data_b_reg : word_t := (others => '0');

begin

    rd_data_a <= rd_data_a_reg;
    rd_data_b <= rd_data_b_reg;

    -- Debug port: combinational read
    dbg_data <= regs(safe_to_nat(dbg_addr));

    -- Single clocked process: write-first, then synchronous read.
    -- x0 write guard keeps slot 0 at zero.
    -- x0 read bypass handled externally in cpu_top.
    process(clk)
    begin
        if rising_edge(clk) then
            if wr_en = '1' and wr_addr /= 0 then
                regs(safe_to_nat(wr_addr)) <= wr_data;
            end if;

            if rd_en = '1' then
                rd_data_a_reg <= regs(safe_to_nat(rd_addr_a));
                rd_data_b_reg <= regs(safe_to_nat(rd_addr_b));
            end if;
        end if;
    end process;

end architecture rtl;
