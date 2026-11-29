-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- spirit_flash_diag.vhd
-- Standalone flash XIP diagnostic — no CPU, no demux
-- Reads one 16-byte line from flash via qspi_xip, shows on LEDs.
--
-- LED encoding (active-low, ON = lit):
--   LED7:     Heartbeat
--   LED6..0:  captured(6:0) — should be STATIC 0x5D after read

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4_pkg.all;

entity spirit_flash_diag is
    port (
        sys_clk  : in  std_logic;
        pll_lock : in  std_logic;
        led_o    : out std_logic_vector(7 downto 0);

        spi_sclk : out std_logic;
        spi_cs_n : out std_logic;
        spi_io_o : out std_logic_vector(3 downto 0);
        spi_io_i : in  std_logic_vector(3 downto 0);
        spi_io_t : out std_logic_vector(3 downto 0)
    );
end entity spirit_flash_diag;

architecture rtl of spirit_flash_diag is

    -- Reset
    signal rst_n     : std_logic := '0';
    signal rst_sync  : std_logic_vector(1 downto 0) := "00";
    signal rst_cnt   : unsigned(4 downto 0) := (others => '0');

    -- AXI to qspi_xip
    signal axi_m2s : axi4_m2s_t := AXI4_M2S_INIT;
    signal axi_s2m : axi4_s2m_t;

    -- Debug toggle from qspi_xip
    signal dbg_toggle : std_logic;

    -- FSM
    type state_t is (S_WAIT_RST, S_AR, S_AR_WAIT, S_R_WAIT, S_DONE, S_TIMEOUT);
    signal state : state_t := S_WAIT_RST;

    -- Captured data — in its OWN process to avoid GHDL synthesis issues
    signal captured : std_logic_vector(7 downto 0) := (others => '0');
    signal do_capture : std_logic := '0';

    -- Heartbeat
    signal heartbeat_cnt : unsigned(23 downto 0) := (others => '0');

    -- Timeout counter
    signal timeout_cnt : unsigned(23 downto 0) := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- Reset synchronizer
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            rst_sync <= rst_sync(0) & pll_lock;
            if rst_sync(1) = '0' then
                rst_cnt <= (others => '0');
                rst_n <= '0';
            elsif rst_cnt(4) = '0' then
                rst_cnt <= rst_cnt + 1;
                rst_n <= '0';
            else
                rst_n <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Heartbeat
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            heartbeat_cnt <= heartbeat_cnt + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- QSPI XIP
    ---------------------------------------------------------------------------
    u_flash : entity work.qspi_xip
        generic map (
            G_CLK_DIV      => 2,
            G_READ_CMD     => x"0B",
            G_DUMMY_CYCLES => 8,
            G_ADDR_BYTES   => 3,
            G_DATA_WIDTH   => 1,
            G_FLASH_OFFSET => 16#200000#
        )
        port map (
            clk           => sys_clk,
            rst_n         => rst_n,
            axi_in        => axi_m2s,
            axi_out       => axi_s2m,
            dbg_rd_toggle => dbg_toggle,
            spi_sclk      => spi_sclk,
            spi_cs_n      => spi_cs_n,
            spi_io_o      => spi_io_o,
            spi_io_i      => spi_io_i,
            spi_io_t      => spi_io_t
        );

    ---------------------------------------------------------------------------
    -- FSM — drives ONLY state, axi_m2s, timeout_cnt, do_capture
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst_n = '0' then
                state       <= S_WAIT_RST;
                axi_m2s     <= AXI4_M2S_INIT;
                timeout_cnt <= (others => '0');
                do_capture  <= '0';
            else
                do_capture <= '0';  -- pulse

                case state is
                    when S_WAIT_RST =>
                        timeout_cnt <= timeout_cnt + 1;
                        if timeout_cnt(4) = '1' then
                            timeout_cnt <= (others => '0');
                            state <= S_AR;
                        end if;

                    when S_AR =>
                        axi_m2s.araddr  <= x"0000000020000000";
                        axi_m2s.arsize  <= AXI_SIZE_16;
                        axi_m2s.arlen   <= AXI_LEN_1;
                        axi_m2s.arburst <= AXI_BURST_INCR;
                        axi_m2s.arvalid <= '1';
                        axi_m2s.rready  <= '1';
                        state <= S_AR_WAIT;

                    when S_AR_WAIT =>
                        timeout_cnt <= timeout_cnt + 1;
                        if axi_s2m.arready = '1' then
                            axi_m2s.arvalid <= '0';
                            timeout_cnt <= (others => '0');
                            state <= S_R_WAIT;
                        elsif timeout_cnt = x"FFFFFF" then
                            state <= S_TIMEOUT;
                        end if;

                    when S_R_WAIT =>
                        timeout_cnt <= timeout_cnt + 1;
                        if axi_s2m.rvalid = '1' then
                            do_capture <= '1';
                            axi_m2s.rready <= '0';
                            state <= S_DONE;
                        elsif timeout_cnt = x"FFFFFF" then
                            state <= S_TIMEOUT;
                        end if;

                    when S_DONE =>
                        null;

                    when S_TIMEOUT =>
                        null;
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Capture process — SEPARATE from FSM to isolate from AXI record
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if do_capture = '1' then
                captured <= axi_s2m.rdata(7 downto 0);
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- LED output (active-low: '0' = ON)
    ---------------------------------------------------------------------------
    -- All 8 LEDs show byte 0 from flash (no heartbeat this time)
    led_o <= not captured;

end architecture rtl;
