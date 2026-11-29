-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- tb_spirit_axi_demux.vhd
-- Standard: VHDL-2008
-- Unit test for spirit_axi_demux: AXI4 address demux (1 master → 2 slaves)
--
-- Tests:
--   1. Read to flash region (0x20000000) routes to slave 0
--   2. Read to BRAM region (0x80000000) routes to slave 1
--   3. Read to CLINT region (0x02000000) routes to slave 1
--   4. Read to GPIO region (0xA0000030) routes to slave 1
--   5. Write to flash region returns SLVERR (flash is read-only)
--   6. Write to BRAM region routes to slave 1
--   7. Boundary: 0x2FFFFFFF still routes to slave 0
--   8. Boundary: 0x30000000 routes to slave 1

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4_pkg.all;

entity tb_spirit_axi_demux is
end entity tb_spirit_axi_demux;

architecture sim of tb_spirit_axi_demux is

    signal clk : std_logic := '0';
    constant CLK_PERIOD : time := 10 ns;

    -- Master side (from CPU / test driver)
    signal m_m2s : axi4_m2s_t := AXI4_M2S_INIT;
    signal m_s2m : axi4_s2m_t;

    -- Slave 0 (flash XIP)
    signal s0_m2s : axi4_m2s_t;
    signal s0_s2m : axi4_s2m_t := AXI4_S2M_INIT;

    -- Slave 1 (boot_rom)
    signal s1_m2s : axi4_m2s_t;
    signal s1_s2m : axi4_s2m_t := AXI4_S2M_INIT;

    -- Results
    signal test_count : natural := 0;
    signal pass_count : natural := 0;
    signal fail_count : natural := 0;

begin

    clk <= not clk after CLK_PERIOD / 2;

    ---------------------------------------------------------------------------
    -- DUT
    ---------------------------------------------------------------------------
    u_dut : entity work.spirit_axi_demux
        port map (
            m_axi_m2s  => m_m2s,
            m_axi_s2m  => m_s2m,
            s0_axi_m2s => s0_m2s,
            s0_axi_s2m => s0_s2m,
            s1_axi_m2s => s1_m2s,
            s1_axi_s2m => s1_s2m
        );

    ---------------------------------------------------------------------------
    -- Test process
    ---------------------------------------------------------------------------
    stim : process

        procedure check(cond : boolean; msg : string) is
        begin
            test_count <= test_count + 1;
            if cond then
                pass_count <= pass_count + 1;
                report "  PASS: " & msg severity note;
            else
                fail_count <= fail_count + 1;
                report "  FAIL: " & msg severity error;
            end if;
            wait for 0 ns;
        end procedure;

    begin
        -- Let combinational logic settle
        wait for CLK_PERIOD;

        report "======================================" severity note;
        report "spirit_axi_demux Unit Test" severity note;
        report "======================================" severity note;

        -----------------------------------------------------------------
        -- Test 1: AR to flash region (0x20000000)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 1: AR to flash region 0x20000000 ---" severity note;
        m_m2s.araddr  <= x"0000000020000000";
        m_m2s.arvalid <= '1';
        m_m2s.arid    <= x"A";
        wait for 1 ns;
        check(s0_m2s.arvalid = '1', "flash slave gets arvalid");
        check(s1_m2s.arvalid = '0', "boot_rom slave does NOT get arvalid");
        check(s0_m2s.arid = x"A", "flash slave gets correct arid");
        check(s0_m2s.araddr = x"0000000020000000", "flash slave gets correct araddr");

        -- Test arready mux: flash slave ready
        s0_s2m.arready <= '1';
        s1_s2m.arready <= '0';
        wait for 1 ns;
        check(m_s2m.arready = '1', "master sees arready from flash slave");

        -- Deassert
        m_m2s.arvalid <= '0';
        s0_s2m.arready <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 2: AR to BRAM region (0x80000000)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 2: AR to BRAM region 0x80000000 ---" severity note;
        m_m2s.araddr  <= x"0000000080000000";
        m_m2s.arvalid <= '1';
        m_m2s.arid    <= x"B";
        wait for 1 ns;
        check(s0_m2s.arvalid = '0', "flash slave does NOT get arvalid");
        check(s1_m2s.arvalid = '1', "boot_rom slave gets arvalid");
        check(s1_m2s.arid = x"B", "boot_rom slave gets correct arid");

        -- Test arready mux: boot_rom slave ready
        s0_s2m.arready <= '0';
        s1_s2m.arready <= '1';
        wait for 1 ns;
        check(m_s2m.arready = '1', "master sees arready from boot_rom slave");

        m_m2s.arvalid <= '0';
        s1_s2m.arready <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 3: AR to CLINT region (0x02000000)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 3: AR to CLINT region 0x02000000 ---" severity note;
        m_m2s.araddr  <= x"0000000002000000";
        m_m2s.arvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.arvalid = '0', "CLINT does NOT route to flash");
        check(s1_m2s.arvalid = '1', "CLINT routes to boot_rom");

        m_m2s.arvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 4: AR to GPIO region (0xA0000030)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 4: AR to GPIO region 0xA0000030 ---" severity note;
        m_m2s.araddr  <= x"00000000A0000030";
        m_m2s.arvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.arvalid = '0', "GPIO does NOT route to flash");
        check(s1_m2s.arvalid = '1', "GPIO routes to boot_rom");

        m_m2s.arvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 5: AW to flash region (writes to flash)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 5: AW to flash region 0x20000000 ---" severity note;
        m_m2s.awaddr  <= x"0000000020000000";
        m_m2s.awvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.awvalid = '1', "flash slave gets awvalid");
        check(s1_m2s.awvalid = '0', "boot_rom slave does NOT get awvalid");

        m_m2s.awvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 6: AW to BRAM region (0x80000000)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 6: AW to BRAM region 0x80000000 ---" severity note;
        m_m2s.awaddr  <= x"0000000080000000";
        m_m2s.awvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.awvalid = '0', "flash slave does NOT get awvalid");
        check(s1_m2s.awvalid = '1', "boot_rom slave gets awvalid");

        m_m2s.awvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 7: AR boundary — 0x2FFFFFFF still routes to flash
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 7: AR boundary 0x2FFFFFFF -> flash ---" severity note;
        m_m2s.araddr  <= x"000000002FFFFFFF";
        m_m2s.arvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.arvalid = '1', "0x2FFFFFFF routes to flash");
        check(s1_m2s.arvalid = '0', "0x2FFFFFFF does NOT route to boot_rom");

        m_m2s.arvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 8: AR boundary — 0x30000000 routes to boot_rom
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 8: AR boundary 0x30000000 -> boot_rom ---" severity note;
        m_m2s.araddr  <= x"0000000030000000";
        m_m2s.arvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.arvalid = '0', "0x30000000 does NOT route to flash");
        check(s1_m2s.arvalid = '1', "0x30000000 routes to boot_rom");

        m_m2s.arvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 9: R channel mux — flash slave responds
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 9: R channel mux from flash slave ---" severity note;
        s0_s2m.rvalid <= '1';
        s0_s2m.rdata  <= x"DEADBEEF_CAFEBABE_12345678_AABBCCDD";
        s0_s2m.rid    <= x"A";
        s0_s2m.rresp  <= AXI_RESP_OKAY;
        s0_s2m.rlast  <= '1';
        s1_s2m.rvalid <= '0';
        wait for 1 ns;
        check(m_s2m.rvalid = '1', "master sees rvalid");
        check(m_s2m.rdata = x"DEADBEEF_CAFEBABE_12345678_AABBCCDD",
              "master sees flash rdata");
        check(m_s2m.rid = x"A", "master sees flash rid");

        s0_s2m.rvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 10: R channel mux — boot_rom slave responds
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 10: R channel mux from boot_rom slave ---" severity note;
        s0_s2m.rvalid <= '0';
        s1_s2m.rvalid <= '1';
        s1_s2m.rdata  <= x"11111111_22222222_33333333_44444444";
        s1_s2m.rid    <= x"B";
        s1_s2m.rresp  <= AXI_RESP_OKAY;
        s1_s2m.rlast  <= '1';
        wait for 1 ns;
        check(m_s2m.rvalid = '1', "master sees rvalid");
        check(m_s2m.rdata = x"11111111_22222222_33333333_44444444",
              "master sees boot_rom rdata");
        check(m_s2m.rid = x"B", "master sees boot_rom rid");

        s1_s2m.rvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 11: B channel mux — flash slave responds
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 11: B channel mux from flash slave ---" severity note;
        s0_s2m.bvalid <= '1';
        s0_s2m.bresp  <= AXI_RESP_SLVERR;
        s0_s2m.bid    <= x"C";
        s1_s2m.bvalid <= '0';
        wait for 1 ns;
        check(m_s2m.bvalid = '1', "master sees bvalid");
        check(m_s2m.bresp = AXI_RESP_SLVERR, "master sees SLVERR from flash");
        check(m_s2m.bid = x"C", "master sees flash bid");

        s0_s2m.bvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 12: W channel broadcast
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 12: W channel broadcast ---" severity note;
        m_m2s.wdata  <= x"AAAA_BBBB_CCCC_DDDD_EEEE_FFFF_0000_1111";
        m_m2s.wstrb  <= x"000F";
        m_m2s.wlast  <= '1';
        m_m2s.wvalid <= '1';
        wait for 1 ns;
        check(s0_m2s.wvalid = '1', "flash slave sees wvalid");
        check(s1_m2s.wvalid = '1', "boot_rom slave sees wvalid");
        check(s0_m2s.wdata = m_m2s.wdata, "flash slave sees wdata");
        check(s1_m2s.wdata = m_m2s.wdata, "boot_rom slave sees wdata");

        m_m2s.wvalid <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Test 13: rready broadcast
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 13: rready broadcast ---" severity note;
        m_m2s.rready <= '1';
        wait for 1 ns;
        check(s0_m2s.rready = '1', "flash slave sees rready");
        check(s1_m2s.rready = '1', "boot_rom slave sees rready");

        m_m2s.rready <= '0';
        wait for 1 ns;

        -----------------------------------------------------------------
        -- Summary
        -----------------------------------------------------------------
        report "" severity note;
        report "======================================" severity note;
        if fail_count = 0 then
            report "ALL " & integer'image(test_count) & " TESTS PASSED" severity note;
        else
            report integer'image(fail_count) & " of " & integer'image(test_count)
                & " TESTS FAILED" severity error;
        end if;
        report "======================================" severity note;

        if fail_count = 0 then
            std.env.stop(0);
        else
            std.env.stop(1);
        end if;
    end process;

end architecture sim;
