-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Memory Interface (I/D Arbiter -> AXI4 Master)
-- VHDL-2008
-- MCU-style: no cache, direct bus access
-- 64-bit data placed in 128-bit AXI data lanes (addr[3] selects half)
-- D-port has priority over I-port

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.axi4_pkg.all;

entity spirit_mem_iface is
    port (
        clk             : in  std_logic;
        rst             : in  std_logic;

        -- Instruction port (from fetch)
        i_addr          : in  word_t;
        i_req           : in  std_logic;
        i_ack           : out std_logic;   -- pulsed when i_req accepted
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

        -- AXI4 master
        axi_m2s         : out axi4_m2s_t;
        axi_s2m         : in  axi4_s2m_t
    );
end entity spirit_mem_iface;

architecture rtl of spirit_mem_iface is

    type state_t is (
        IDLE,
        IFETCH_AR,
        IFETCH_R,
        DREAD_AR,
        DREAD_R,
        DWRITE_AW_W,
        DWRITE_B
    );
    signal state : state_t := IDLE;

    -- Registered address for lane selection
    signal addr_r   : word_t := (others => '0');
    signal d_size_r : std_logic_vector(2 downto 0) := (others => '0');

    -- AXI size encoding from d_size
    -- d_size: 000=byte, 001=half, 010=word, 011=dword
    function encode_axi_size(s : std_logic_vector(2 downto 0))
        return std_logic_vector is
    begin
        case s(1 downto 0) is
            when "00"   => return AXI_SIZE_1;   -- byte
            when "01"   => return AXI_SIZE_2;   -- halfword
            when "10"   => return AXI_SIZE_4;   -- word
            when others => return AXI_SIZE_8;   -- doubleword
        end case;
    end function;

    -- Extract 64-bit lane from 128-bit AXI data based on addr[3]
    function get_lane(rdata : std_logic_vector(127 downto 0);
                      addr3 : std_logic) return std_logic_vector is
    begin
        if addr3 = '1' then
            return rdata(127 downto 64);
        else
            return rdata(63 downto 0);
        end if;
    end function;

    -- Place 64-bit write data into correct 128-bit lane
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

    -- Place 8-bit write strobe into correct 16-byte lane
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

    -- 16-byte align helper: mask low 4 bits of address
    function align16(addr : std_logic_vector) return std_logic_vector is
        variable result : std_logic_vector(addr'range);
    begin
        result := addr;
        result(3 downto 0) := "0000";
        return result;
    end function;

    -- AMO lock register
    signal amo_lock_r : std_logic := '0';

    -- Output registers
    signal m2s_r : axi4_m2s_t := AXI4_M2S_INIT;

begin

    axi_m2s <= m2s_r;

    bus_lock_hold <= amo_lock_r;

    process(clk)
        variable lane64 : std_logic_vector(63 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state     <= IDLE;
                addr_r    <= (others => '0');
                d_size_r  <= (others => '0');
                i_data    <= (others => '0');
                i_ack     <= '0';
                i_valid   <= '0';
                i_fault   <= '0';
                d_rdata   <= (others => '0');
                d_valid   <= '0';
                d_fault   <= '0';
                amo_lock_r <= '0';
                m2s_r     <= AXI4_M2S_INIT;
            else
                -- Default: deassert handshake signals
                i_ack   <= '0';
                i_valid <= '0';
                i_fault <= '0';
                d_valid <= '0';
                d_fault <= '0';

                -- Track AMO lock
                if d_amo_lock = '1' then
                    amo_lock_r <= '1';
                elsif d_amo_lock = '0' and state = IDLE then
                    amo_lock_r <= '0';
                end if;

                case state is
                    when IDLE =>
                        -- Deassert all valid signals
                        m2s_r.arvalid <= '0';
                        m2s_r.awvalid <= '0';
                        m2s_r.wvalid  <= '0';
                        m2s_r.bready  <= '0';
                        m2s_r.rready  <= '0';

                        -- D-port priority > I-port
                        if d_req = '1' then
                            addr_r   <= d_addr;
                            d_size_r <= d_size;

                            if d_write = '1' then
                                -- Data write: issue AW + W simultaneously
                                m2s_r.awaddr  <= align16(d_addr);
                                m2s_r.awsize  <= encode_axi_size(d_size);
                                m2s_r.awlen   <= AXI_LEN_1;
                                m2s_r.awburst <= AXI_BURST_INCR;
                                m2s_r.awlock  <= '0';
                                m2s_r.awvalid <= '1';
                                m2s_r.wdata   <= put_lane(d_wdata, d_addr(3));
                                m2s_r.wstrb   <= put_strb(d_wstrb, d_addr(3));
                                m2s_r.wlast   <= '1';
                                m2s_r.wvalid  <= '1';
                                m2s_r.bready  <= '1';
                                state <= DWRITE_AW_W;
                            else
                                -- Data read
                                m2s_r.araddr  <= align16(d_addr);
                                m2s_r.arsize  <= encode_axi_size(d_size);
                                m2s_r.arlen   <= AXI_LEN_1;
                                m2s_r.arburst <= AXI_BURST_INCR;
                                m2s_r.arlock  <= '0';
                                m2s_r.arvalid <= '1';
                                m2s_r.rready  <= '1';
                                state <= DREAD_AR;
                            end if;

                        elsif i_req = '1' and amo_lock_r = '0' then
                            -- Instruction fetch: 32-bit read
                            i_ack  <= '1';
                            addr_r <= i_addr;
                            m2s_r.araddr  <= align16(i_addr);
                            m2s_r.arsize  <= AXI_SIZE_4;  -- 4 bytes
                            m2s_r.arlen   <= AXI_LEN_1;
                            m2s_r.arburst <= AXI_BURST_INCR;
                            m2s_r.arlock  <= '0';
                            m2s_r.arvalid <= '1';
                            m2s_r.rready  <= '1';
                            state <= IFETCH_AR;
                        end if;

                    -------------------------------------------------------
                    -- Instruction fetch path
                    -------------------------------------------------------
                    when IFETCH_AR =>
                        if axi_s2m.arready = '1' then
                            m2s_r.arvalid <= '0';
                            state <= IFETCH_R;
                        end if;

                    when IFETCH_R =>
                        if axi_s2m.rvalid = '1' then
                            m2s_r.rready <= '0';
                            lane64 := get_lane(axi_s2m.rdata, addr_r(3));
                            -- Select 32-bit word within 64-bit lane based on addr[2]
                            if addr_r(2) = '1' then
                                i_data <= lane64(63 downto 32);
                            else
                                i_data <= lane64(31 downto 0);
                            end if;
                            if axi_s2m.rresp = AXI_RESP_OKAY or
                               axi_s2m.rresp = AXI_RESP_EXOKAY then
                                i_valid <= '1';
                            else
                                i_fault <= '1';
                            end if;
                            state <= IDLE;
                        end if;

                    -------------------------------------------------------
                    -- Data read path
                    -------------------------------------------------------
                    when DREAD_AR =>
                        if axi_s2m.arready = '1' then
                            m2s_r.arvalid <= '0';
                            state <= DREAD_R;
                        end if;

                    when DREAD_R =>
                        if axi_s2m.rvalid = '1' then
                            m2s_r.rready <= '0';
                            lane64 := get_lane(axi_s2m.rdata, addr_r(3));
                            d_rdata <= lane64;
                            if axi_s2m.rresp = AXI_RESP_OKAY or
                               axi_s2m.rresp = AXI_RESP_EXOKAY then
                                d_valid <= '1';
                            else
                                d_fault <= '1';
                            end if;
                            state <= IDLE;
                        end if;

                    -------------------------------------------------------
                    -- Data write path (AW + W issued together)
                    -------------------------------------------------------
                    when DWRITE_AW_W =>
                        -- Deassert AW/W channels individually as accepted
                        if axi_s2m.awready = '1' then
                            m2s_r.awvalid <= '0';
                        end if;
                        if axi_s2m.wready = '1' then
                            m2s_r.wvalid <= '0';
                        end if;
                        -- Move to B wait when both accepted
                        if (m2s_r.awvalid = '0' or axi_s2m.awready = '1') and
                           (m2s_r.wvalid = '0' or axi_s2m.wready = '1') then
                            m2s_r.awvalid <= '0';
                            m2s_r.wvalid  <= '0';
                            state <= DWRITE_B;
                        end if;

                    when DWRITE_B =>
                        if axi_s2m.bvalid = '1' then
                            m2s_r.bready <= '0';
                            if axi_s2m.bresp = AXI_RESP_OKAY or
                               axi_s2m.bresp = AXI_RESP_EXOKAY then
                                d_valid <= '1';
                            else
                                d_fault <= '1';
                            end if;
                            state <= IDLE;
                        end if;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;
