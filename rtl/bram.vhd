-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Simple Dual-Port Block RAM
-- VHDL-2008
-- One write port, one read port (registered output)
-- Canonical pattern for ECP5 DP16KD inference via Yosys

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity bram is
    generic (
        G_ADDR_BITS : natural := 9;
        G_DATA_BITS : natural := 64
    );
    port (
        clk   : in  std_logic;

        -- Write port
        we    : in  std_logic;
        waddr : in  unsigned(G_ADDR_BITS - 1 downto 0);
        wdata : in  std_logic_vector(G_DATA_BITS - 1 downto 0);

        -- Read port (registered output, 1-cycle latency)
        raddr : in  unsigned(G_ADDR_BITS - 1 downto 0);
        rdata : out std_logic_vector(G_DATA_BITS - 1 downto 0)
    );
end entity bram;

architecture rtl of bram is
    type mem_t is array (0 to 2 ** G_ADDR_BITS - 1) of
        std_logic_vector(G_DATA_BITS - 1 downto 0);
    signal mem : mem_t := (others => (others => '0'));
begin

    process(clk)
    begin
        if rising_edge(clk) then
            if we = '1' then
                mem(to_integer(waddr)) <= wdata;
            end if;
            rdata <= mem(to_integer(raddr));
        end if;
    end process;

end architecture rtl;
