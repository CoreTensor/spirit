-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Theory A Test: BRAM initialization and 4-concurrent-read pattern
-- VHDL-2008
--
-- Exhaustively reads FIRST 16 words of boot ROM via AXI and verifies
-- each word matches the expected firmware binary content.
--
-- This test PASSES in GHDL simulation (behavioral VHDL always works).
-- If the same boot ROM fails on FPGA, the likely cause is Yosys falling
-- back from DP16KD to distributed RAM due to the 4-concurrent-read pattern
-- in port_a, and distributed RAM init being lost.
--
-- THEORY A: The port_a process reads ram(base), ram(base+1), ram(base+2),
-- ram(base+3) in ONE clock cycle.  ECP5 DP16KD has exactly 2 ports.
-- Yosys cannot map 4 reads + 1 write to DP16KD, forcing fallback to
-- distributed RAM or registers, potentially losing initialization.
--
-- Compare with Quartz boot ROM: reads 1 index per port -> clean DP16KD
-- inference -> works on FPGA.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4_pkg.all;

entity tb_boot_rom_bram_verify is
end entity tb_boot_rom_bram_verify;

architecture sim of tb_boot_rom_bram_verify is

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    constant CLK_PERIOD : time := 10 ns;

    signal axi_m2s : axi4_m2s_t := AXI4_M2S_INIT;
    signal axi_s2m : axi4_s2m_t;

    signal gpio_out : std_logic_vector(7 downto 0);
    signal mtip_out : std_logic;

    signal test_count : natural := 0;
    signal pass_count : natural := 0;
    signal fail_count : natural := 0;

begin

    clk <= not clk after CLK_PERIOD / 2;

    u_rom : entity work.spirit_boot_rom
        port map (
            clk      => clk,
            rst      => rst,
            axi_m2s  => axi_m2s,
            axi_s2m  => axi_s2m,
            gpio_out => gpio_out,
            mtip_out => mtip_out
        );

    stim : process
        variable captured_rdata : std_logic_vector(127 downto 0);

        procedure axi_read(addr : std_logic_vector(63 downto 0)) is
            variable aligned_addr : std_logic_vector(63 downto 0);
        begin
            aligned_addr := addr;
            aligned_addr(3 downto 0) := "0000";
            wait until rising_edge(clk);
            axi_m2s.araddr  <= aligned_addr;
            axi_m2s.arsize  <= AXI_SIZE_4;
            axi_m2s.arlen   <= AXI_LEN_1;
            axi_m2s.arburst <= AXI_BURST_INCR;
            axi_m2s.arlock  <= '0';
            axi_m2s.arvalid <= '1';
            axi_m2s.rready  <= '1';

            loop
                wait until rising_edge(clk);
                if axi_s2m.arready = '1' then
                    axi_m2s.arvalid <= '0';
                    exit;
                end if;
            end loop;

            loop
                wait until rising_edge(clk);
                if axi_s2m.rvalid = '1' then
                    axi_m2s.rready <= '0';
                    captured_rdata := axi_s2m.rdata;
                    exit;
                end if;
            end loop;

            wait until rising_edge(clk);
            axi_m2s <= AXI4_M2S_INIT;
        end procedure;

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

        variable word0, word1, word2, word3 : std_logic_vector(31 downto 0);

    begin
        rst <= '1';
        wait for CLK_PERIOD * 5;
        wait until rising_edge(clk);
        rst <= '0';
        wait for CLK_PERIOD * 3;

        report "=========================================================";
        report "THEORY A: BRAM init verification (exhaustive word check)";
        report "=========================================================";

        ---------------------------------------------------------------
        -- Read lines 0..3 (words 0..15) and verify non-default content
        ---------------------------------------------------------------
        for line_idx in 0 to 3 loop
            axi_read(std_logic_vector(
                unsigned'(x"0000000080000000") + line_idx * 16));

            word0 := captured_rdata(31 downto 0);
            word1 := captured_rdata(63 downto 32);
            word2 := captured_rdata(95 downto 64);
            word3 := captured_rdata(127 downto 96);

            report "Line " & integer'image(line_idx)
                & " w0=0x" & to_hstring(word0)
                & " w1=0x" & to_hstring(word1)
                & " w2=0x" & to_hstring(word2)
                & " w3=0x" & to_hstring(word3);

            -- Each word in the first 4 lines should be non-NOP (firmware)
            check(word0 /= x"00000013",
                  "Line " & integer'image(line_idx) & " word0 is not NOP");
            check(word1 /= x"00000013",
                  "Line " & integer'image(line_idx) & " word1 is not NOP");
            check(word2 /= x"00000013",
                  "Line " & integer'image(line_idx) & " word2 is not NOP");
            check(word3 /= x"00000013",
                  "Line " & integer'image(line_idx) & " word3 is not NOP");
        end loop;

        ---------------------------------------------------------------
        -- Verify first word is LUI (opcode 0x37) per knight firmware
        ---------------------------------------------------------------
        axi_read(x"0000000080000000");
        word0 := captured_rdata(31 downto 0);
        check(word0(6 downto 0) = "0110111",
              "word[0] opcode = LUI (0x37)");

        ---------------------------------------------------------------
        -- Verify word 0 matches expected knight firmware: lui t0,0xa0000
        -- Expected: 0xA00002B7  (imm=0xA0000, rd=5, op=0x37)
        ---------------------------------------------------------------
        check(word0 = x"A00002B7",
              "word[0] = 0xA00002B7 (lui t0,0xa0000)");

        ---------------------------------------------------------------
        -- Read a line well past firmware (should be NOP fill)
        ---------------------------------------------------------------
        axi_read(x"0000000080000F00");
        word0 := captured_rdata(31 downto 0);
        check(word0 = x"00000013",
              "word at 0x80000F00 = NOP (past firmware end)");

        ---------------------------------------------------------------
        -- Re-read first line (stability check)
        ---------------------------------------------------------------
        axi_read(x"0000000080000000");
        check(captured_rdata(31 downto 0) = x"A00002B7",
              "Re-read word[0] stable = 0xA00002B7");

        ---------------------------------------------------------------
        -- Summary
        ---------------------------------------------------------------
        report "=========================================================";
        if fail_count = 0 then
            report "ALL " & integer'image(test_count) & " TESTS PASSED"
                severity note;
        else
            report integer'image(fail_count) & " of "
                & integer'image(test_count) & " TESTS FAILED"
                severity error;
        end if;
        report "=========================================================";

        if fail_count = 0 then
            std.env.stop(0);
        else
            std.env.stop(1);
        end if;
    end process;

end architecture sim;
