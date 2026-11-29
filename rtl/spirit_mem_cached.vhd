-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Cached Memory Subsystem
-- VHDL-2008
-- Drop-in replacement for spirit_mem_iface.
-- Instantiates I-cache + D-cache + merged arbiter/AXI bridge.
-- Same port interface as spirit_mem_iface + icache_inv.
-- GHDL record workaround: individual AXI signals + concurrent aggregation.
-- Registered response with DONE states to prevent stale mo_req re-capture.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.axi4_pkg.all;

entity spirit_mem_cached is
    port (
        clk             : in  std_logic;
        rst             : in  std_logic;

        -- Instruction port (from fetch)
        i_addr          : in  word_t;
        i_req           : in  std_logic;
        i_ack           : out std_logic;
        i_data          : out std_logic_vector(31 downto 0);
        i_valid         : out std_logic;
        i_fault         : out std_logic;

        -- Data port (from memory stage)
        d_addr          : in  word_t;
        d_wdata         : in  word_t;
        d_wstrb         : in  std_logic_vector(7 downto 0);
        d_req           : in  std_logic;
        d_write         : in  std_logic;
        d_size          : in  std_logic_vector(2 downto 0);
        d_rdata         : out word_t;
        d_valid         : out std_logic;
        d_fault         : out std_logic;

        -- AMO lock
        d_amo_lock      : in  std_logic;
        bus_lock_hold   : out std_logic;

        -- I-cache invalidate (FENCE.I)
        icache_inv      : in  std_logic;

        -- D-cache invalidate (FENCE — ensures cross-core coherency)
        dcache_inv      : in  std_logic;

        -- AXI4 master
        axi_m2s         : out axi4_m2s_t;
        axi_s2m         : in  axi4_s2m_t
    );
end entity spirit_mem_cached;

architecture rtl of spirit_mem_cached is

    -- I-cache <-> bus
    signal ic_mem_addr   : word_t;
    signal ic_mem_req    : std_logic;
    signal ic_mem_write  : std_logic;
    signal ic_mem_wdata  : std_logic_vector(63 downto 0);
    signal ic_mem_wstrb  : std_logic_vector(7 downto 0);
    signal ic_mem_rdata  : std_logic_vector(63 downto 0) := (others => '0');
    signal ic_mem_valid  : std_logic := '0';

    -- I-cache CPU side
    signal ic_cpu_rdata  : std_logic_vector(63 downto 0);
    signal ic_cpu_valid  : std_logic;

    -- D-cache <-> bus
    signal dc_mem_addr   : word_t;
    signal dc_mem_req    : std_logic;
    signal dc_mem_write  : std_logic;
    signal dc_mem_wdata  : std_logic_vector(63 downto 0);
    signal dc_mem_wstrb  : std_logic_vector(7 downto 0);
    signal dc_mem_rdata  : std_logic_vector(63 downto 0) := (others => '0');
    signal dc_mem_valid  : std_logic := '0';

    -- D-cache CPU side
    signal dc_cpu_valid  : std_logic;
    signal dc_cpu_rdata  : std_logic_vector(63 downto 0);

    -- Merged arbiter+AXI bridge state
    type bus_state_t is (
        BUS_IDLE,
        BUS_IC_AR,
        BUS_IC_R,
        BUS_IC_DONE,       -- wait for cache to deassert mo_req
        BUS_DC_AR,
        BUS_DC_R,
        BUS_DC_AW_W,
        BUS_DC_B,
        BUS_DC_DONE        -- wait for cache to deassert mo_req
    );
    signal bus_state : bus_state_t := BUS_IDLE;

    -- AXI individual signals (GHDL record workaround)
    signal mo_araddr   : std_logic_vector(63 downto 0) := (others => '0');
    signal mo_arvalid  : std_logic := '0';
    signal mo_arsize   : std_logic_vector(2 downto 0) := (others => '0');
    signal mo_arlen    : std_logic_vector(7 downto 0) := (others => '0');
    signal mo_arburst  : std_logic_vector(1 downto 0) := (others => '0');
    signal mo_arlock   : std_logic := '0';
    signal mo_rready   : std_logic := '0';
    signal mo_awaddr   : std_logic_vector(63 downto 0) := (others => '0');
    signal mo_awvalid  : std_logic := '0';
    signal mo_awsize   : std_logic_vector(2 downto 0) := (others => '0');
    signal mo_awlen    : std_logic_vector(7 downto 0) := (others => '0');
    signal mo_awburst  : std_logic_vector(1 downto 0) := (others => '0');
    signal mo_awlock   : std_logic := '0';
    signal mo_wdata    : std_logic_vector(127 downto 0) := (others => '0');
    signal mo_wstrb    : std_logic_vector(15 downto 0) := (others => '0');
    signal mo_wlast    : std_logic := '0';
    signal mo_wvalid   : std_logic := '0';
    signal mo_bready   : std_logic := '0';

    -- Latched address for lane selection
    signal axi_addr_r : word_t := (others => '0');

    -- AMO lock register
    signal amo_lock_r   : std_logic := '0';
    signal amo_lock_prev: std_logic := '0';
    signal dc_inv       : std_logic;

    -- I-fetch tracking
    signal ifetch_active : std_logic := '0';
    signal ifetch_addr_r : word_t := (others => '0');
    signal ic_start      : std_logic := '0';

    -- AXI size encoding
    function encode_axi_size(s : std_logic_vector(2 downto 0))
        return std_logic_vector is
    begin
        case s(1 downto 0) is
            when "00"   => return AXI_SIZE_1;
            when "01"   => return AXI_SIZE_2;
            when "10"   => return AXI_SIZE_4;
            when others => return AXI_SIZE_8;
        end case;
    end function;

    function get_lane(rdata : std_logic_vector(127 downto 0);
                      addr3 : std_logic) return std_logic_vector is
    begin
        if addr3 = '1' then
            return rdata(127 downto 64);
        else
            return rdata(63 downto 0);
        end if;
    end function;

    function put_lane(wdata : std_logic_vector(63 downto 0);
                      addr3 : std_logic) return std_logic_vector is
        variable result : std_logic_vector(127 downto 0);
    begin
        result := (others => '0');
        if addr3 = '1' then
            result(127 downto 64) := wdata;
        else
            result(63 downto 0) := wdata;
        end if;
        return result;
    end function;

    function put_strb(wstrb : std_logic_vector(7 downto 0);
                      addr3 : std_logic) return std_logic_vector is
        variable result : std_logic_vector(15 downto 0);
    begin
        result := (others => '0');
        if addr3 = '1' then
            result(15 downto 8) := wstrb;
        else
            result(7 downto 0) := wstrb;
        end if;
        return result;
    end function;

    function align16(addr : std_logic_vector) return std_logic_vector is
        variable result : std_logic_vector(addr'range);
    begin
        result := addr;
        result(3 downto 0) := "0000";
        return result;
    end function;

    -- D-cache stored size for AXI
    signal d_size_r : std_logic_vector(2 downto 0) := "011";

begin

    -- AXI master: aggregate individual signals (GHDL record workaround)
    axi_m2s.araddr  <= mo_araddr;
    axi_m2s.arvalid <= mo_arvalid;
    axi_m2s.arsize  <= mo_arsize;
    axi_m2s.arlen   <= mo_arlen;
    axi_m2s.arburst <= mo_arburst;
    axi_m2s.arlock  <= mo_arlock;
    axi_m2s.rready  <= mo_rready;
    axi_m2s.awaddr  <= mo_awaddr;
    axi_m2s.awvalid <= mo_awvalid;
    axi_m2s.awsize  <= mo_awsize;
    axi_m2s.awlen   <= mo_awlen;
    axi_m2s.awburst <= mo_awburst;
    axi_m2s.awlock  <= mo_awlock;
    axi_m2s.wdata   <= mo_wdata;
    axi_m2s.wstrb   <= mo_wstrb;
    axi_m2s.wlast   <= mo_wlast;
    axi_m2s.wvalid  <= mo_wvalid;
    axi_m2s.bready  <= mo_bready;

    bus_lock_hold <= amo_lock_r;

    ---------------------------------------------------------------------------
    -- I-Cache
    ---------------------------------------------------------------------------
    icache : entity work.spirit_cache
        generic map (
            G_LINE_BITS => 5,
            G_NUM_LINES => 128,
            G_WRITABLE  => false
        )
        port map (
            clk        => clk,
            rst        => rst,
            cpu_addr   => ifetch_addr_r,
            cpu_req    => ic_start,
            cpu_write  => '0',
            cpu_wdata  => (others => '0'),
            cpu_wstrb  => (others => '0'),
            cpu_rdata  => ic_cpu_rdata,
            cpu_valid  => ic_cpu_valid,
            mem_addr   => ic_mem_addr,
            mem_req    => ic_mem_req,
            mem_write  => ic_mem_write,
            mem_wdata  => ic_mem_wdata,
            mem_wstrb  => ic_mem_wstrb,
            mem_rdata  => ic_mem_rdata,
            mem_valid  => ic_mem_valid,
            invalidate => icache_inv,
            bypass     => '0'
        );

    ---------------------------------------------------------------------------
    -- D-Cache
    ---------------------------------------------------------------------------
    dcache : entity work.spirit_cache
        generic map (
            G_LINE_BITS => 5,
            G_NUM_LINES => 128,
            G_WRITABLE  => true
        )
        port map (
            clk        => clk,
            rst        => rst,
            cpu_addr   => d_addr,
            cpu_req    => d_req,
            cpu_write  => d_write,
            cpu_wdata  => d_wdata,
            cpu_wstrb  => d_wstrb,
            cpu_rdata  => dc_cpu_rdata,
            cpu_valid  => dc_cpu_valid,
            mem_addr   => dc_mem_addr,
            mem_req    => dc_mem_req,
            mem_write  => dc_mem_write,
            mem_wdata  => dc_mem_wdata,
            mem_wstrb  => dc_mem_wstrb,
            mem_rdata  => dc_mem_rdata,
            mem_valid  => dc_mem_valid,
            invalidate => dc_inv,
            bypass     => '0'
        );

    -- D-cache response to CPU
    d_rdata <= dc_cpu_rdata;
    d_valid <= dc_cpu_valid;
    d_fault <= '0';

    ---------------------------------------------------------------------------
    -- I-fetch protocol translation
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                ifetch_active <= '0';
                ifetch_addr_r <= (others => '0');
                ic_start      <= '0';
                i_ack         <= '0';
                i_valid       <= '0';
                i_fault       <= '0';
                i_data        <= (others => '0');
            else
                i_ack    <= '0';
                i_valid  <= '0';
                i_fault  <= '0';
                ic_start <= '0';

                if ifetch_active = '1' then
                    if ic_cpu_valid = '1' then
                        if ifetch_addr_r(2) = '1' then
                            i_data <= ic_cpu_rdata(63 downto 32);
                        else
                            i_data <= ic_cpu_rdata(31 downto 0);
                        end if;
                        i_valid       <= '1';
                        ifetch_active <= '0';
                    end if;
                elsif i_req = '1' and amo_lock_r = '0' then
                    ifetch_addr_r <= i_addr;
                    ifetch_active <= '1';
                    ic_start      <= '1';
                    i_ack         <= '1';
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- AMO lock tracking
    ---------------------------------------------------------------------------
    dc_inv <= (amo_lock_prev and not amo_lock_r) or dcache_inv;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                amo_lock_r    <= '0';
                amo_lock_prev <= '0';
            else
                amo_lock_prev <= amo_lock_r;
                if d_amo_lock = '1' then
                    amo_lock_r <= '1';
                elsif d_amo_lock = '0' and bus_state = BUS_IDLE then
                    amo_lock_r <= '0';
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Merged Arbiter + AXI Bridge (single process)
    -- D-cache priority. Registered response via ic/dc_mem_valid.
    -- DONE states wait one cycle for cache to deassert mo_req before
    -- returning to IDLE (prevents stale re-capture).
    -- Individual AXI signals aggregated via concurrent assignments above.
    ---------------------------------------------------------------------------
    process(clk)
        variable lane64 : std_logic_vector(63 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                bus_state    <= BUS_IDLE;
                ic_mem_valid <= '0';
                dc_mem_valid <= '0';
                ic_mem_rdata <= (others => '0');
                dc_mem_rdata <= (others => '0');
                axi_addr_r   <= (others => '0');
                d_size_r     <= "011";
                mo_arvalid   <= '0';
                mo_awvalid   <= '0';
                mo_wvalid    <= '0';
                mo_bready    <= '0';
                mo_rready    <= '0';
                mo_araddr    <= (others => '0');
                mo_arsize    <= (others => '0');
                mo_arlen     <= (others => '0');
                mo_arburst   <= (others => '0');
                mo_arlock    <= '0';
                mo_awaddr    <= (others => '0');
                mo_awsize    <= (others => '0');
                mo_awlen     <= (others => '0');
                mo_awburst   <= (others => '0');
                mo_awlock    <= '0';
                mo_wdata     <= (others => '0');
                mo_wstrb     <= (others => '0');
                mo_wlast     <= '0';
            else
                -- Defaults
                ic_mem_valid <= '0';
                dc_mem_valid <= '0';

                case bus_state is
                    when BUS_IDLE =>
                        mo_arvalid <= '0';
                        mo_awvalid <= '0';
                        mo_wvalid  <= '0';
                        mo_bready  <= '0';
                        mo_rready  <= '0';

                        -- D-cache priority
                        if dc_mem_req = '1' then
                            axi_addr_r <= dc_mem_addr;
                            d_size_r   <= d_size;

                            if dc_mem_write = '1' then
                                mo_awaddr  <= align16(dc_mem_addr);
                                mo_awsize  <= encode_axi_size(d_size);
                                mo_awlen   <= AXI_LEN_1;
                                mo_awburst <= AXI_BURST_INCR;
                                mo_awlock  <= '0';
                                mo_awvalid <= '1';
                                mo_wdata   <= put_lane(dc_mem_wdata, dc_mem_addr(3));
                                mo_wstrb   <= put_strb(dc_mem_wstrb, dc_mem_addr(3));
                                mo_wlast   <= '1';
                                mo_wvalid  <= '1';
                                mo_bready  <= '1';
                                bus_state  <= BUS_DC_AW_W;
                            else
                                mo_araddr  <= align16(dc_mem_addr);
                                mo_arsize  <= AXI_SIZE_8;
                                mo_arlen   <= AXI_LEN_1;
                                mo_arburst <= AXI_BURST_INCR;
                                mo_arlock  <= '0';
                                mo_arvalid <= '1';
                                mo_rready  <= '1';
                                bus_state  <= BUS_DC_AR;
                            end if;

                        elsif ic_mem_req = '1' then
                            axi_addr_r <= ic_mem_addr;
                            mo_araddr  <= align16(ic_mem_addr);
                            mo_arsize  <= AXI_SIZE_8;
                            mo_arlen   <= AXI_LEN_1;
                            mo_arburst <= AXI_BURST_INCR;
                            mo_arlock  <= '0';
                            mo_arvalid <= '1';
                            mo_rready  <= '1';
                            bus_state  <= BUS_IC_AR;
                        end if;

                    -------------------------------------------------------
                    -- I-cache read
                    -------------------------------------------------------
                    when BUS_IC_AR =>
                        if axi_s2m.arready = '1' then
                            mo_arvalid <= '0';
                            bus_state <= BUS_IC_R;
                        end if;

                    when BUS_IC_R =>
                        if axi_s2m.rvalid = '1' then
                            mo_rready <= '0';
                            lane64 := get_lane(axi_s2m.rdata, axi_addr_r(3));
                            ic_mem_rdata <= lane64;
                            ic_mem_valid <= '1';
                            bus_state <= BUS_IC_DONE;
                        end if;

                    when BUS_IC_DONE =>
                        -- Cache has seen ic_mem_valid, deasserted mo_req
                        bus_state <= BUS_IDLE;

                    -------------------------------------------------------
                    -- D-cache read
                    -------------------------------------------------------
                    when BUS_DC_AR =>
                        if axi_s2m.arready = '1' then
                            mo_arvalid <= '0';
                            bus_state <= BUS_DC_R;
                        end if;

                    when BUS_DC_R =>
                        if axi_s2m.rvalid = '1' then
                            mo_rready <= '0';
                            lane64 := get_lane(axi_s2m.rdata, axi_addr_r(3));
                            dc_mem_rdata <= lane64;
                            dc_mem_valid <= '1';
                            bus_state <= BUS_DC_DONE;
                        end if;

                    -------------------------------------------------------
                    -- D-cache write
                    -------------------------------------------------------
                    when BUS_DC_AW_W =>
                        if axi_s2m.awready = '1' then
                            mo_awvalid <= '0';
                        end if;
                        if axi_s2m.wready = '1' then
                            mo_wvalid <= '0';
                        end if;
                        if (mo_awvalid = '0' or axi_s2m.awready = '1') and
                           (mo_wvalid = '0' or axi_s2m.wready = '1') then
                            mo_awvalid <= '0';
                            mo_wvalid  <= '0';
                            bus_state  <= BUS_DC_B;
                        end if;

                    when BUS_DC_B =>
                        if axi_s2m.bvalid = '1' then
                            mo_bready    <= '0';
                            dc_mem_valid <= '1';
                            bus_state    <= BUS_DC_DONE;
                        end if;

                    when BUS_DC_DONE =>
                        -- Cache has seen dc_mem_valid, deasserted mo_req
                        bus_state <= BUS_IDLE;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;
