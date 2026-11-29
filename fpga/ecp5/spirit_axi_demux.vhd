-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- spirit_axi_demux.vhd
-- Standard: VHDL-2008
-- AXI4 address demux: 1 master → 2 slaves
--
-- Address decode (combinational on AR/AW address):
--   addr[31:28] = 0x2 → slave 0 (flash XIP)
--   everything else   → slave 1 (boot_rom: BRAM/CLINT/GPIO)
--
-- Assumes single outstanding transaction (guaranteed by spirit mem_iface).
-- No buffering, purely combinational steering.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4_pkg.all;

entity spirit_axi_demux is
    port (
        -- Master interface (from CPU)
        m_axi_m2s : in  axi4_m2s_t;
        m_axi_s2m : out axi4_s2m_t;

        -- Slave 0: flash XIP (addr[31:28] = 0x2)
        s0_axi_m2s : out axi4_m2s_t;
        s0_axi_s2m : in  axi4_s2m_t;

        -- Slave 1: boot_rom (everything else)
        s1_axi_m2s : out axi4_m2s_t;
        s1_axi_s2m : in  axi4_s2m_t
    );
end entity spirit_axi_demux;

architecture rtl of spirit_axi_demux is

    -- Address decode: '1' when addr[31:28] = 0x2 (flash region)
    signal ar_sel_flash : std_logic;
    signal aw_sel_flash : std_logic;

begin

    -- Read address decode
    ar_sel_flash <= '1' when m_axi_m2s.araddr(31 downto 28) = x"2" else '0';

    -- Write address decode
    aw_sel_flash <= '1' when m_axi_m2s.awaddr(31 downto 28) = x"2" else '0';

    ---------------------------------------------------------------------------
    -- Read address channel: steer AR to selected slave
    ---------------------------------------------------------------------------
    -- Slave 0 (flash): gets AR when flash selected
    s0_axi_m2s.arid    <= m_axi_m2s.arid;
    s0_axi_m2s.araddr  <= m_axi_m2s.araddr;
    s0_axi_m2s.arlen   <= m_axi_m2s.arlen;
    s0_axi_m2s.arsize  <= m_axi_m2s.arsize;
    s0_axi_m2s.arburst <= m_axi_m2s.arburst;
    s0_axi_m2s.arlock  <= m_axi_m2s.arlock;
    s0_axi_m2s.arcache <= m_axi_m2s.arcache;
    s0_axi_m2s.arprot  <= m_axi_m2s.arprot;
    s0_axi_m2s.arqos   <= m_axi_m2s.arqos;
    s0_axi_m2s.arvalid <= m_axi_m2s.arvalid and ar_sel_flash;

    -- Slave 1 (boot_rom): gets AR when NOT flash
    s1_axi_m2s.arid    <= m_axi_m2s.arid;
    s1_axi_m2s.araddr  <= m_axi_m2s.araddr;
    s1_axi_m2s.arlen   <= m_axi_m2s.arlen;
    s1_axi_m2s.arsize  <= m_axi_m2s.arsize;
    s1_axi_m2s.arburst <= m_axi_m2s.arburst;
    s1_axi_m2s.arlock  <= m_axi_m2s.arlock;
    s1_axi_m2s.arcache <= m_axi_m2s.arcache;
    s1_axi_m2s.arprot  <= m_axi_m2s.arprot;
    s1_axi_m2s.arqos   <= m_axi_m2s.arqos;
    s1_axi_m2s.arvalid <= m_axi_m2s.arvalid and not ar_sel_flash;

    -- AR ready: mux from selected slave
    m_axi_s2m.arready <= s0_axi_s2m.arready when ar_sel_flash = '1'
                         else s1_axi_s2m.arready;

    ---------------------------------------------------------------------------
    -- Read data channel: mux R from selected slave
    -- Use rvalid to detect which slave is responding (single outstanding)
    ---------------------------------------------------------------------------
    m_axi_s2m.rid   <= s0_axi_s2m.rid   when s0_axi_s2m.rvalid = '1'
                       else s1_axi_s2m.rid;
    m_axi_s2m.rdata <= s0_axi_s2m.rdata when s0_axi_s2m.rvalid = '1'
                       else s1_axi_s2m.rdata;
    m_axi_s2m.rresp <= s0_axi_s2m.rresp when s0_axi_s2m.rvalid = '1'
                       else s1_axi_s2m.rresp;
    m_axi_s2m.rlast <= s0_axi_s2m.rlast when s0_axi_s2m.rvalid = '1'
                       else s1_axi_s2m.rlast;
    m_axi_s2m.rvalid <= s0_axi_s2m.rvalid or s1_axi_s2m.rvalid;

    -- R ready: broadcast to both (only one has rvalid, so safe)
    s0_axi_m2s.rready <= m_axi_m2s.rready;
    s1_axi_m2s.rready <= m_axi_m2s.rready;

    ---------------------------------------------------------------------------
    -- Write address channel: steer AW to selected slave
    ---------------------------------------------------------------------------
    s0_axi_m2s.awid    <= m_axi_m2s.awid;
    s0_axi_m2s.awaddr  <= m_axi_m2s.awaddr;
    s0_axi_m2s.awlen   <= m_axi_m2s.awlen;
    s0_axi_m2s.awsize  <= m_axi_m2s.awsize;
    s0_axi_m2s.awburst <= m_axi_m2s.awburst;
    s0_axi_m2s.awlock  <= m_axi_m2s.awlock;
    s0_axi_m2s.awcache <= m_axi_m2s.awcache;
    s0_axi_m2s.awprot  <= m_axi_m2s.awprot;
    s0_axi_m2s.awqos   <= m_axi_m2s.awqos;
    s0_axi_m2s.awvalid <= m_axi_m2s.awvalid and aw_sel_flash;

    s1_axi_m2s.awid    <= m_axi_m2s.awid;
    s1_axi_m2s.awaddr  <= m_axi_m2s.awaddr;
    s1_axi_m2s.awlen   <= m_axi_m2s.awlen;
    s1_axi_m2s.awsize  <= m_axi_m2s.awsize;
    s1_axi_m2s.awburst <= m_axi_m2s.awburst;
    s1_axi_m2s.awlock  <= m_axi_m2s.awlock;
    s1_axi_m2s.awcache <= m_axi_m2s.awcache;
    s1_axi_m2s.awprot  <= m_axi_m2s.awprot;
    s1_axi_m2s.awqos   <= m_axi_m2s.awqos;
    s1_axi_m2s.awvalid <= m_axi_m2s.awvalid and not aw_sel_flash;

    m_axi_s2m.awready <= s0_axi_s2m.awready when aw_sel_flash = '1'
                         else s1_axi_s2m.awready;

    ---------------------------------------------------------------------------
    -- Write data channel: broadcast W to both (only addressed slave accepts)
    ---------------------------------------------------------------------------
    s0_axi_m2s.wdata  <= m_axi_m2s.wdata;
    s0_axi_m2s.wstrb  <= m_axi_m2s.wstrb;
    s0_axi_m2s.wlast  <= m_axi_m2s.wlast;
    s0_axi_m2s.wvalid <= m_axi_m2s.wvalid;

    s1_axi_m2s.wdata  <= m_axi_m2s.wdata;
    s1_axi_m2s.wstrb  <= m_axi_m2s.wstrb;
    s1_axi_m2s.wlast  <= m_axi_m2s.wlast;
    s1_axi_m2s.wvalid <= m_axi_m2s.wvalid;

    m_axi_s2m.wready <= s0_axi_s2m.wready when aw_sel_flash = '1'
                        else s1_axi_s2m.wready;

    ---------------------------------------------------------------------------
    -- Write response channel: mux B from responding slave
    ---------------------------------------------------------------------------
    s0_axi_m2s.bready <= m_axi_m2s.bready;
    s1_axi_m2s.bready <= m_axi_m2s.bready;

    m_axi_s2m.bid    <= s0_axi_s2m.bid   when s0_axi_s2m.bvalid = '1'
                        else s1_axi_s2m.bid;
    m_axi_s2m.bresp  <= s0_axi_s2m.bresp when s0_axi_s2m.bvalid = '1'
                        else s1_axi_s2m.bresp;
    m_axi_s2m.bvalid <= s0_axi_s2m.bvalid or s1_axi_s2m.bvalid;

end architecture rtl;
