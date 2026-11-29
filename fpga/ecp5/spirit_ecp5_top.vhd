-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- RV64IMA MCU on ECP5-5G Evaluation Board — Flash XIP
-- VHDL-2008
--
-- CPU boots from SPI flash via qspi_xip (execute-in-place).
-- AXI address demux routes flash reads to qspi_xip, everything else
-- to boot_rom (BRAM + CLINT + GPIO).
--
-- PLL (12 MHz -> 24 MHz) added by Yosys (spirit_pll_top.v).
--
-- Board: Lattice ECP5-5G-EVN (LFE5UM5G-85F-8CABGA381)
-- Config: RV64IMA MCU, flash XIP + 4KB BRAM, GPIO, CLINT timer
--
-- LED Debug Map (active-low):
--   LED7 (D12):        Heartbeat (~1.4 Hz blink, ~0.7 s period; proves PLL + fabric alive)
--   LED6..0 (D11..D5): GPIO[6:0] — 7-bit test status code
--
-- Memory Map:
--   0x20000000:              Flash XIP (maps to flash offset 0x200000, read-only)
--   0x80000000 - 0x80000FFF: 4KB BRAM (read/write scratch RAM)
--   0xA0000030:              GPIO output register (8 bits)
--   0x02000000 area:         CLINT (mtime, mtimecmp)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.axi4_pkg.all;

entity spirit_ecp5_top is
    generic (
        G_NUM_CORES : natural range 1 to 4 := 1
    );
    port (
        sys_clk  : in  std_logic;                      -- 24 MHz from PLL
        pll_lock : in  std_logic;                      -- PLL lock indicator
        led_o    : out std_logic_vector(7 downto 0);   -- Active-low LEDs

        -- SPI flash interface
        spi_sclk : out std_logic;
        spi_cs_n : out std_logic;
        spi_io_o : out std_logic_vector(3 downto 0);
        spi_io_i : in  std_logic_vector(3 downto 0);
        spi_io_t : out std_logic_vector(3 downto 0)
    );
end entity spirit_ecp5_top;

architecture rtl of spirit_ecp5_top is

    -- Reset
    signal rst       : std_logic := '1';
    signal rst_n     : std_logic := '0';
    signal rst_sync  : std_logic_vector(1 downto 0) := "00";
    signal rst_cnt   : unsigned(4 downto 0) := (others => '0');

    -- AXI4 bus: CPU master
    signal cpu_m2s : axi4_m2s_t;
    signal cpu_s2m : axi4_s2m_t;

    -- AXI4 bus: demux → flash XIP (slave 0)
    signal flash_m2s : axi4_m2s_t;
    signal flash_s2m : axi4_s2m_t;

    -- AXI4 bus: demux → boot_rom (slave 1)
    signal bram_m2s : axi4_m2s_t;
    signal bram_s2m : axi4_s2m_t;

    -- Timer interrupt
    signal mtip : std_logic := '0';

    -- Software interrupt
    signal msip : std_logic := '0';

    -- GPIO from boot ROM peripheral
    signal gpio_out : std_logic_vector(7 downto 0);

    -- Heartbeat
    signal heartbeat_cnt : unsigned(23 downto 0) := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- Reset synchronizer: hold reset until PLL lock + 16-cycle delay
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            rst_sync <= rst_sync(0) & pll_lock;

            if rst_sync(1) = '0' then
                rst_cnt <= (others => '0');
                rst <= '1';
            elsif rst_cnt(4) = '0' then
                rst_cnt <= rst_cnt + 1;
                rst <= '1';
            else
                rst <= '0';
            end if;
        end if;
    end process;

    rst_n <= not rst;

    ---------------------------------------------------------------------------
    -- Heartbeat counter: bit 23 at 24 MHz (~1.4 Hz blink, ~0.7 s period)
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            heartbeat_cnt <= heartbeat_cnt + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- SPIRIT SoC — boots from flash at 0x20000000
    ---------------------------------------------------------------------------
    u_soc : entity work.spirit_soc_top
        generic map (
            G_NUM_CORES => G_NUM_CORES,
            G_RESET_PC  => x"0000000020000000"
        )
        port map (
            clk      => sys_clk,
            rst      => rst,
            axi_m2s  => cpu_m2s,
            axi_s2m  => cpu_s2m,
            mtip_in(0) => mtip,
            mtip_in(3 downto 1) => "000",
            msip_in(0) => msip,
            msip_in(3 downto 1) => "000",
            pc_out   => open,
            halted   => open
        );

    ---------------------------------------------------------------------------
    -- AXI Address Demux: CPU → {flash, boot_rom}
    ---------------------------------------------------------------------------
    u_demux : entity work.spirit_axi_demux
        port map (
            m_axi_m2s  => cpu_m2s,
            m_axi_s2m  => cpu_s2m,
            s0_axi_m2s => flash_m2s,
            s0_axi_s2m => flash_s2m,
            s1_axi_m2s => bram_m2s,
            s1_axi_s2m => bram_s2m
        );

    ---------------------------------------------------------------------------
    -- QSPI XIP Flash Controller
    -- x1 mode, CLK_DIV=2 → 24MHz/4 = 6MHz SPI clock
    -- Flash offset 0x200000: AXI addr 0x20000000 → flash addr 0x200000
    ---------------------------------------------------------------------------
    u_flash : entity work.qspi_xip
        generic map (
            G_CLK_DIV      => 2,
            G_READ_CMD     => x"0B",            -- Fast Read (1-1-1)
            G_DUMMY_CYCLES => 8,
            G_ADDR_BYTES   => 3,
            G_DATA_WIDTH   => 1,                 -- x1 SPI mode
            G_FLASH_OFFSET => 16#200000#
        )
        port map (
            clk           => sys_clk,
            rst_n         => rst_n,
            axi_in        => flash_m2s,
            axi_out       => flash_s2m,
            dbg_rd_toggle => open,
            spi_sclk      => spi_sclk,
            spi_cs_n      => spi_cs_n,
            spi_io_o      => spi_io_o,
            spi_io_i      => spi_io_i,
            spi_io_t      => spi_io_t
        );

    ---------------------------------------------------------------------------
    -- AXI4 BRAM + CLINT + GPIO (generated by gen_boot_rom.py)
    ---------------------------------------------------------------------------
    u_bram : entity work.spirit_boot_rom
        port map (
            clk      => sys_clk,
            rst      => rst,
            axi_m2s  => bram_m2s,
            axi_s2m  => bram_s2m,
            gpio_out => gpio_out,
            mtip_out => mtip,
            msip_out => msip
        );

    ---------------------------------------------------------------------------
    -- LED Output (active-low: '0' = LED ON)
    --   LED7: Heartbeat (~1.4 Hz blink, ~0.7 s period)
    --   LED6..0: GPIO[6:0] — 7-bit test status code
    ---------------------------------------------------------------------------
    led_o(7) <= not heartbeat_cnt(23);
    led_o(6 downto 0) <= not gpio_out(6 downto 0);

end architecture rtl;
