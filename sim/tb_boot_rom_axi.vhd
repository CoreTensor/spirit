-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Boot ROM AXI Standalone Test
-- VHDL-2008
--
-- Drives AXI4 read/write requests to spirit_boot_rom using the EXACT same
-- signal patterns as spirit_mem_iface (registered outputs, specific timing).
--
-- Tests:
--   1. BRAM read at 0x80000000: data non-zero (BRAM initialized)
--   2. BRAM read at 0x80000000: first word opcode = LUI (0x37)
--   3. AXI handshake completes without deadlock
--   4. GPIO write via AXI then read-back
--   5. Multiple sequential reads (no stuck state)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4_pkg.all;

entity tb_boot_rom_axi is
end entity tb_boot_rom_axi;

architecture sim of tb_boot_rom_axi is

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    constant CLK_PERIOD : time := 10 ns;

    -- AXI4 bus
    signal axi_m2s : axi4_m2s_t := AXI4_M2S_INIT;
    signal axi_s2m : axi4_s2m_t;

    -- Outputs from boot ROM
    signal gpio_out : std_logic_vector(7 downto 0);
    signal mtip_out : std_logic;

    -- Results
    signal test_count  : natural := 0;
    signal pass_count  : natural := 0;
    signal fail_count  : natural := 0;

begin

    -- Clock generation
    clk <= not clk after CLK_PERIOD / 2;

    ---------------------------------------------------------------------------
    -- Boot ROM under test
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
    -- Single sequential process: drives AXI exactly like mem_iface
    -- All AXI signal assignments are registered (via wait until rising_edge)
    ---------------------------------------------------------------------------
    stim : process

        -- Captured read data
        variable captured_rdata : std_logic_vector(127 downto 0);

        -- Helper: perform AXI read (mimics mem_iface IDLE->IFETCH_AR->IFETCH_R)
        procedure axi_read(addr : std_logic_vector(63 downto 0)) is
            variable aligned_addr : std_logic_vector(63 downto 0);
        begin
            aligned_addr := addr;
            aligned_addr(3 downto 0) := "0000"; -- 16-byte align

            -- IDLE -> IFETCH_AR: assert arvalid + rready (registered)
            wait until rising_edge(clk);
            axi_m2s.araddr  <= aligned_addr;
            axi_m2s.arsize  <= AXI_SIZE_4;
            axi_m2s.arlen   <= AXI_LEN_1;
            axi_m2s.arburst <= AXI_BURST_INCR;
            axi_m2s.arlock  <= '0';
            axi_m2s.arvalid <= '1';
            axi_m2s.rready  <= '1';

            -- IFETCH_AR: wait for arready, then deassert arvalid
            loop
                wait until rising_edge(clk);
                if axi_s2m.arready = '1' then
                    axi_m2s.arvalid <= '0';
                    exit;
                end if;
            end loop;

            -- IFETCH_R: wait for rvalid, then capture data
            loop
                wait until rising_edge(clk);
                if axi_s2m.rvalid = '1' then
                    axi_m2s.rready <= '0';
                    captured_rdata := axi_s2m.rdata;
                    exit;
                end if;
            end loop;

            -- Back to IDLE
            wait until rising_edge(clk);
            axi_m2s <= AXI4_M2S_INIT;
        end procedure;

        -- Helper: perform AXI write (mimics mem_iface IDLE->DWRITE_AW_W->DWRITE_B)
        procedure axi_write(
            addr  : std_logic_vector(63 downto 0);
            wdata : std_logic_vector(127 downto 0);
            wstrb : std_logic_vector(15 downto 0)
        ) is
            variable aligned_addr : std_logic_vector(63 downto 0);
        begin
            aligned_addr := addr;
            aligned_addr(3 downto 0) := "0000";

            -- IDLE -> DWRITE_AW_W: assert AW+W together
            wait until rising_edge(clk);
            axi_m2s.awaddr  <= aligned_addr;
            axi_m2s.awsize  <= AXI_SIZE_4;
            axi_m2s.awlen   <= AXI_LEN_1;
            axi_m2s.awburst <= AXI_BURST_INCR;
            axi_m2s.awlock  <= '0';
            axi_m2s.awvalid <= '1';
            axi_m2s.wdata   <= wdata;
            axi_m2s.wstrb   <= wstrb;
            axi_m2s.wlast   <= '1';
            axi_m2s.wvalid  <= '1';
            axi_m2s.bready  <= '1';

            -- DWRITE_AW_W: wait for both AW and W accepted
            loop
                wait until rising_edge(clk);
                if axi_s2m.awready = '1' then
                    axi_m2s.awvalid <= '0';
                end if;
                if axi_s2m.wready = '1' then
                    axi_m2s.wvalid <= '0';
                end if;
                -- Exit when both deasserted
                if (axi_m2s.awvalid = '0' or axi_s2m.awready = '1') and
                   (axi_m2s.wvalid = '0' or axi_s2m.wready = '1') then
                    axi_m2s.awvalid <= '0';
                    axi_m2s.wvalid  <= '0';
                    exit;
                end if;
            end loop;

            -- DWRITE_B: wait for bvalid
            loop
                wait until rising_edge(clk);
                if axi_s2m.bvalid = '1' then
                    axi_m2s.bready <= '0';
                    exit;
                end if;
            end loop;

            -- Back to IDLE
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
            wait for 0 ns; -- delta to update signal
        end procedure;

        variable word0 : std_logic_vector(31 downto 0);

    begin
        -- Reset
        rst <= '1';
        wait for CLK_PERIOD * 5;
        wait until rising_edge(clk);
        rst <= '0';
        wait for CLK_PERIOD * 3;

        report "======================================" severity note;
        report "Boot ROM AXI Standalone Test" severity note;
        report "======================================" severity note;

        -----------------------------------------------------------------
        -- Test 1: Read BRAM at address 0x80000000 (first 128-bit line)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 1: BRAM read at 0x80000000 ---" severity note;
        axi_read(x"0000000080000000");

        word0 := captured_rdata(31 downto 0);
        report "  rdata[31:0]  = 0x" & to_hstring(captured_rdata(31 downto 0)) severity note;
        report "  rdata[63:32] = 0x" & to_hstring(captured_rdata(63 downto 32)) severity note;
        report "  rdata[95:64] = 0x" & to_hstring(captured_rdata(95 downto 64)) severity note;
        report "  rdata[127:96]= 0x" & to_hstring(captured_rdata(127 downto 96)) severity note;

        check(captured_rdata(31 downto 0) /= x"00000000",
              "BRAM word0 is non-zero (BRAM initialized)");
        check(captured_rdata(31 downto 0) /= x"00000013",
              "BRAM word0 is not NOP (firmware loaded, not default fill)");
        check(word0(6 downto 0) = "0110111",
              "BRAM word0 opcode = LUI (0x37) - first instr of hello firmware");

        -----------------------------------------------------------------
        -- Test 2: Second BRAM read (same address, no deadlock)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 2: Second BRAM read (no AXI deadlock) ---" severity note;
        axi_read(x"0000000080000000");
        check(captured_rdata(31 downto 0) = word0,
              "Second read returns same data (stable BRAM)");

        -----------------------------------------------------------------
        -- Test 3: Read second cache line (address +16)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 3: BRAM read at 0x80000010 ---" severity note;
        axi_read(x"0000000080000010");
        report "  rdata[31:0]  = 0x" & to_hstring(captured_rdata(31 downto 0)) severity note;
        check(captured_rdata /= (captured_rdata'range => '0'),
              "BRAM addr+16 is non-zero (multi-line init works)");

        -----------------------------------------------------------------
        -- Test 4: GPIO write
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 4: GPIO write 0xAB ---" severity note;
        axi_write(
            x"00000000A0000030",
            x"000000000000000000000000000000AB",
            x"0001"
        );
        check(gpio_out = x"AB",
              "GPIO output = 0xAB after AXI write");

        -----------------------------------------------------------------
        -- Test 5: GPIO read-back
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 5: GPIO read-back ---" severity note;
        axi_read(x"00000000A0000030");
        check(captured_rdata(7 downto 0) = x"AB",
              "GPIO read-back = 0xAB");

        -----------------------------------------------------------------
        -- Test 6: CLINT mtime read (non-zero after many cycles)
        -----------------------------------------------------------------
        report "" severity note;
        report "--- Test 6: CLINT mtime read ---" severity note;
        -- 0x0200BFF8 aligns to 0x0200BFF0, so addr[3]=0 -> lower lane
        axi_read(x"000000000200BFF8");
        report "  mtime rdata[63:0] = 0x" & to_hstring(captured_rdata(63 downto 0)) severity note;
        check(unsigned(captured_rdata(63 downto 0)) > 0,
              "CLINT mtime > 0 (timer running)");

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
