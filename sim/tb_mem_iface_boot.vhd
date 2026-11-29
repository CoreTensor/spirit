-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Theory B/C Test: mem_iface <-> boot_rom handshake timing
-- VHDL-2008
--
-- Connects spirit_mem_iface directly to spirit_boot_rom (no CPU).
-- Drives i_req/i_addr and d_req/d_addr/d_wdata signals as the CPU would.
-- Monitors EXACT cycle-by-cycle AXI signal transitions.
--
-- THEORY B: After reset, boot ROM has arready='0' (from AXI4_S2M_INIT).
-- If the first arvalid arrives before arready='1', the handshake stalls.
-- This test verifies the reset timing by counting exact cycles.
--
-- THEORY C: The port_a process uses (base mod 4) for alignment.
-- This test verifies the first instruction fetch returns correct data
-- by checking the exact value of i_data after i_valid pulses.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.axi4_pkg.all;

entity tb_mem_iface_boot is
end entity tb_mem_iface_boot;

architecture sim of tb_mem_iface_boot is

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    constant CLK_PERIOD : time := 10 ns;

    -- mem_iface instruction port
    signal i_addr   : word_t := x"0000000080000000";
    signal i_req    : std_logic := '0';
    signal i_ack    : std_logic;
    signal i_data   : std_logic_vector(31 downto 0);
    signal i_valid  : std_logic;
    signal i_fault  : std_logic;

    -- mem_iface data port
    signal d_addr   : word_t := (others => '0');
    signal d_wdata  : word_t := (others => '0');
    signal d_wstrb  : std_logic_vector(7 downto 0) := (others => '0');
    signal d_req    : std_logic := '0';
    signal d_write  : std_logic := '0';
    signal d_size   : std_logic_vector(2 downto 0) := "010";  -- word
    signal d_rdata  : word_t;
    signal d_valid  : std_logic;
    signal d_fault  : std_logic;

    -- AMO lock (unused)
    signal d_amo_lock    : std_logic := '0';
    signal bus_lock_hold : std_logic;

    -- AXI4 bus (between mem_iface and boot_rom)
    signal axi_m2s : axi4_m2s_t;
    signal axi_s2m : axi4_s2m_t;

    -- Boot ROM outputs
    signal gpio_out : std_logic_vector(7 downto 0);
    signal mtip_out : std_logic;

    -- Cycle counter for timing verification
    signal cycle_cnt : natural := 0;

    signal test_count : natural := 0;
    signal pass_count : natural := 0;
    signal fail_count : natural := 0;

begin

    clk <= not clk after CLK_PERIOD / 2;

    -- Cycle counter
    process(clk)
    begin
        if rising_edge(clk) then
            cycle_cnt <= cycle_cnt + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- AXI master: spirit_mem_iface
    ---------------------------------------------------------------------------
    u_mem : entity work.spirit_mem_iface
        port map (
            clk           => clk,
            rst           => rst,
            i_addr        => i_addr,
            i_req         => i_req,
            i_ack         => i_ack,
            i_data        => i_data,
            i_valid       => i_valid,
            i_fault       => i_fault,
            d_addr        => d_addr,
            d_wdata       => d_wdata,
            d_wstrb       => d_wstrb,
            d_req         => d_req,
            d_write       => d_write,
            d_size        => d_size,
            d_rdata       => d_rdata,
            d_valid       => d_valid,
            d_fault       => d_fault,
            d_amo_lock    => d_amo_lock,
            bus_lock_hold => bus_lock_hold,
            axi_m2s       => axi_m2s,
            axi_s2m       => axi_s2m
        );

    ---------------------------------------------------------------------------
    -- AXI slave: spirit_boot_rom
    ---------------------------------------------------------------------------
    u_rom : entity work.spirit_boot_rom
        port map (
            clk      => clk,
            rst      => rst,
            axi_m2s  => axi_m2s,
            axi_s2m  => axi_s2m,
            gpio_out => gpio_out,
            mtip_out => mtip_out
        );

    ---------------------------------------------------------------------------
    -- Signal tracing (synthesis translate_off)
    ---------------------------------------------------------------------------
    -- synthesis translate_off
    process(clk)
    begin
        if rising_edge(clk) then
            if cycle_cnt <= 40 or i_valid = '1' or d_valid = '1' then
                report "CYC=" & integer'image(cycle_cnt)
                    & " rst=" & std_logic'image(rst)
                    & " i_req=" & std_logic'image(i_req)
                    & " i_ack=" & std_logic'image(i_ack)
                    & " i_valid=" & std_logic'image(i_valid)
                    & " i_data=0x" & to_hstring(i_data)
                    & " arvalid=" & std_logic'image(axi_m2s.arvalid)
                    & " arready=" & std_logic'image(axi_s2m.arready)
                    & " rvalid=" & std_logic'image(axi_s2m.rvalid)
                    & " rready=" & std_logic'image(axi_m2s.rready)
                    severity note;
            end if;
        end if;
    end process;
    -- synthesis translate_on

    ---------------------------------------------------------------------------
    -- Stimulus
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

        variable fetch_start_cycle : natural;
        variable fetch_end_cycle   : natural;

    begin
        -- Hold reset
        rst <= '1';
        i_req <= '0';
        wait for CLK_PERIOD * 5;
        wait until rising_edge(clk);
        rst <= '0';

        report "===========================================================";
        report "THEORY B/C: mem_iface <-> boot_rom handshake timing test";
        report "===========================================================";

        -- Wait a couple cycles for boot ROM to reach AXI_IDLE
        wait until rising_edge(clk);
        wait until rising_edge(clk);

        ---------------------------------------------------------------
        -- Test 1: Verify arready is asserted after reset
        ---------------------------------------------------------------
        report "";
        report "--- Test 1: Boot ROM arready after reset ---";
        check(axi_s2m.arready = '1',
              "arready='1' in AXI_IDLE after reset");

        ---------------------------------------------------------------
        -- Test 2: First instruction fetch (0x80000000)
        ---------------------------------------------------------------
        report "";
        report "--- Test 2: First instruction fetch ---";
        fetch_start_cycle := cycle_cnt;

        wait until rising_edge(clk);
        i_addr <= x"0000000080000000";
        i_req  <= '1';

        -- Wait for i_ack (mem_iface registers, so ack comes 1 cycle later)
        loop
            wait until rising_edge(clk);
            if i_ack = '1' then
                i_req <= '0';
                exit;
            end if;
        end loop;
        check(true, "i_ack pulsed on first request");

        -- Wait for i_valid
        loop
            wait until rising_edge(clk);
            exit when i_valid = '1' or i_fault = '1';
            check(cycle_cnt - fetch_start_cycle < 20,
                  "fetch completes within 20 cycles (no deadlock)");
            if cycle_cnt - fetch_start_cycle >= 20 then
                report "DEADLOCK: fetch not completing" severity failure;
                std.env.stop(1);
            end if;
        end loop;

        fetch_end_cycle := cycle_cnt;
        report "  Fetch completed in "
            & integer'image(fetch_end_cycle - fetch_start_cycle)
            & " cycles";

        check(i_valid = '1', "i_valid asserted (not i_fault)");
        check(i_fault = '0', "no fetch fault");

        -- Verify instruction data (knight firmware word 0: lui t0,0xa0000)
        report "  i_data = 0x" & to_hstring(i_data);
        check(i_data = x"A00002B7",
              "first instr = 0xA00002B7 (lui t0,0xa0000)");

        ---------------------------------------------------------------
        -- Test 3: Second instruction fetch (0x80000004)
        ---------------------------------------------------------------
        report "";
        report "--- Test 3: Second instruction fetch ---";

        wait until rising_edge(clk);
        i_addr <= x"0000000080000004";
        i_req  <= '1';

        wait until rising_edge(clk);
        i_req <= '0';

        loop
            wait until rising_edge(clk);
            exit when i_valid = '1' or i_fault = '1';
        end loop;

        report "  i_data = 0x" & to_hstring(i_data);
        check(i_valid = '1', "second fetch valid");
        -- Second instruction: addi t0,t0,48 = 0x03028293
        check(i_data = x"03028293",
              "second instr = 0x03028293 (addi t0,t0,48)");

        ---------------------------------------------------------------
        -- Test 4: Third instruction fetch (0x80000008)
        -- This is word 2, still in same 128-bit line
        ---------------------------------------------------------------
        report "";
        report "--- Test 4: Third instruction fetch (same AXI line) ---";

        wait until rising_edge(clk);
        i_addr <= x"0000000080000008";
        i_req  <= '1';

        wait until rising_edge(clk);
        i_req <= '0';

        loop
            wait until rising_edge(clk);
            exit when i_valid = '1' or i_fault = '1';
        end loop;

        report "  i_data = 0x" & to_hstring(i_data);
        check(i_valid = '1', "third fetch valid");
        -- Third instruction: lui t2,0x51 = 0x000513B7
        check(i_data = x"000513B7",
              "third instr = 0x000513B7 (lui t2,0x51)");

        ---------------------------------------------------------------
        -- Test 5: Fetch from second 128-bit line (0x80000010)
        ---------------------------------------------------------------
        report "";
        report "--- Test 5: Fetch from second AXI line ---";

        wait until rising_edge(clk);
        i_addr <= x"0000000080000010";
        i_req  <= '1';

        wait until rising_edge(clk);
        i_req <= '0';

        loop
            wait until rising_edge(clk);
            exit when i_valid = '1' or i_fault = '1';
        end loop;

        report "  i_data = 0x" & to_hstring(i_data);
        check(i_valid = '1', "fetch from line 1 valid");
        -- Word at 0x10: li t1,0 = 0x00000313
        check(i_data = x"00000313",
              "instr @0x10 = 0x00000313 (li t1,0)");

        ---------------------------------------------------------------
        -- Test 6: Data write to GPIO, then read back
        ---------------------------------------------------------------
        report "";
        report "--- Test 6: Data write to GPIO ---";

        wait until rising_edge(clk);
        d_addr  <= x"00000000A0000030";
        d_wdata <= x"0000000000000055";
        d_wstrb <= x"01";
        d_req   <= '1';
        d_write <= '1';
        d_size  <= "000";  -- byte

        -- Wait for completion
        loop
            wait until rising_edge(clk);
            d_req <= '0';
            exit when d_valid = '1' or d_fault = '1';
        end loop;

        check(d_valid = '1', "GPIO write completes");
        check(gpio_out = x"55", "GPIO output = 0x55");

        ---------------------------------------------------------------
        -- Summary
        ---------------------------------------------------------------
        report "";
        report "===========================================================";
        if fail_count = 0 then
            report "ALL " & integer'image(test_count)
                & " TESTS PASSED" severity note;
        else
            report integer'image(fail_count) & " of "
                & integer'image(test_count) & " TESTS FAILED"
                severity error;
        end if;
        report "===========================================================";

        if fail_count = 0 then
            std.env.stop(0);
        else
            std.env.stop(1);
        end if;
    end process;

end architecture sim;
