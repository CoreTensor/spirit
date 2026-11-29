-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Fetch Stage
-- VHDL-2008
-- PC register + instruction bus read, async memory (MCU)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;

entity spirit_fetch is
    generic (
        G_RESET_PC : word_t := x"0000000080000000"
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- Pipeline control
        stall       : in  std_logic;
        flush       : in  std_logic;

        -- PC redirection
        pc_src      : in  std_logic;
        pc_target   : in  word_t;

        -- Instruction bus (async read)
        ibus_addr   : out word_t;
        ibus_rdata  : in  std_logic_vector(31 downto 0);

        -- Outputs to IF/ID register
        fetch_pc    : out word_t;
        fetch_instr : out std_logic_vector(31 downto 0)
    );
end entity spirit_fetch;

architecture rtl of spirit_fetch is

    signal pc_r : word_t := G_RESET_PC;

begin

    -- Drive instruction bus address from current PC
    ibus_addr <= pc_r;

    -- Output current PC
    fetch_pc <= pc_r;

    -- On flush, inject NOP; otherwise pass through bus data
    fetch_instr <= NOP_INSTR when flush = '1' else ibus_rdata;

    -- PC register update
    -- pc_src (trap/branch/jump redirect) has priority over stall:
    -- redirects must latch immediately even if front-end is stalled
    -- waiting for an instruction fetch, otherwise the redirect is lost
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                pc_r <= G_RESET_PC;
            elsif pc_src = '1' then
                pc_r <= pc_target;
            elsif stall = '0' then
                pc_r <= std_logic_vector(unsigned(pc_r) + 4);
            end if;
        end if;
    end process;

end architecture rtl;
