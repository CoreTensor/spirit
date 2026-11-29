-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT M-mode MCU System Testbench
-- VHDL-2008
-- AXI4 BRAM slave + CLINT stub + difftest register dump

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

use work.spirit_pkg.all;
use work.axi4_pkg.all;

entity tb_cpu_spirit is
    generic (
        HEX_FILE   : string  := "tests/isa/slli.hex";
        MAX_CYCLES : natural := 10000
    );
end entity tb_cpu_spirit;

architecture sim of tb_cpu_spirit is

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    constant CLK_PERIOD : time := 10 ns;

    -- AXI4 signals
    signal axi_m2s : axi4_m2s_t;
    signal axi_s2m : axi4_s2m_t;

    -- Bus lock
    signal bus_lock_hold : std_logic;

    -- Interrupts
    signal mtip_out : std_logic := '0';

    -- Debug
    signal pc_out       : word_t := (others => '0');
    signal halted       : std_logic := '0';
    signal dbg_gpr_addr : reg_addr_t := (others => '0');
    signal dbg_gpr_data : word_t;

    ---------------------------------------------------------------------------
    -- Memory: 64KB byte-addressable at 0x80000000
    ---------------------------------------------------------------------------
    constant MEM_SIZE : integer := 65536;
    constant MEM_BASE : unsigned(31 downto 0) := x"80000000";
    type mem_array_t is array (0 to MEM_SIZE-1) of std_logic_vector(7 downto 0);

    constant NOP_BYTE0 : std_logic_vector(7 downto 0) := x"13";
    constant NOP_BYTE1 : std_logic_vector(7 downto 0) := x"00";

    signal mem        : mem_array_t := (others => NOP_BYTE0);
    signal mem_init   : mem_array_t := (others => NOP_BYTE0);
    signal mem_loaded : std_logic := '0';
    signal mem_initialized : std_logic := '0';

    ---------------------------------------------------------------------------
    -- CLINT stub at 0x02000000
    ---------------------------------------------------------------------------
    signal clint_mtime    : unsigned(63 downto 0) := (others => '0');
    signal clint_mtimecmp : unsigned(63 downto 0) := (others => '1');

    ---------------------------------------------------------------------------
    -- AXI slave state machine
    ---------------------------------------------------------------------------
    type axi_state_t is (AXI_IDLE, AXI_READ, AXI_WRITE_RESP);
    signal axi_state : axi_state_t := AXI_IDLE;

    signal rd_addr_latched : unsigned(31 downto 0) := (others => '0');
    signal wr_addr_latched : unsigned(31 downto 0) := (others => '0');

begin

    -- Clock generation
    clk <= not clk after CLK_PERIOD / 2;

    ---------------------------------------------------------------------------
    -- CPU instance
    ---------------------------------------------------------------------------
    dut : entity work.spirit_cpu_top
        generic map (
            G_RESET_PC => x"0000000080000000",
            G_HART_ID  => 0
        )
        port map (
            clk           => clk,
            rst           => rst,
            axi_m2s       => axi_m2s,
            axi_s2m       => axi_s2m,
            bus_lock_hold => bus_lock_hold,
            mtip_in       => mtip_out,
            meip_in       => '0',
            msip_in       => '0',
            pc_out        => pc_out,
            halted        => halted,
            dbg_gpr_addr  => dbg_gpr_addr,
            dbg_gpr_data  => dbg_gpr_data
        );

    ---------------------------------------------------------------------------
    -- AXI4 BRAM slave — handles read and write with 1-cycle latency
    ---------------------------------------------------------------------------
    process(clk)
        variable addr : integer;
        variable rdata : std_logic_vector(AXI4_DATA_WIDTH-1 downto 0);
        variable is_mem : boolean;
        variable is_clint : boolean;
        variable clint_offset : unsigned(15 downto 0);
        variable lo32 : std_logic_vector(31 downto 0);
        variable hi32 : std_logic_vector(31 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                axi_state <= AXI_IDLE;
                axi_s2m.arready <= '0';
                axi_s2m.awready <= '0';
                axi_s2m.wready  <= '0';
                axi_s2m.rvalid  <= '0';
                axi_s2m.bvalid  <= '0';
                axi_s2m.rdata   <= (others => '0');
                axi_s2m.rresp   <= AXI_RESP_OKAY;
                axi_s2m.bresp   <= AXI_RESP_OKAY;
                axi_s2m.rlast   <= '0';
                axi_s2m.rid     <= (others => '0');
                axi_s2m.bid     <= (others => '0');
            else
                -- Default: deassert handshakes
                axi_s2m.arready <= '0';
                axi_s2m.awready <= '0';
                axi_s2m.wready  <= '0';

                case axi_state is
                    when AXI_IDLE =>
                        axi_s2m.rvalid <= '0';
                        axi_s2m.bvalid <= '0';

                        -- Read request
                        if axi_m2s.arvalid = '1' then
                            axi_s2m.arready <= '1';
                            rd_addr_latched <= unsigned(axi_m2s.araddr(31 downto 0));
                            axi_s2m.rid <= axi_m2s.arid;
                            axi_state <= AXI_READ;

                        -- Write request (accept AW+W simultaneously)
                        elsif axi_m2s.awvalid = '1' and axi_m2s.wvalid = '1' then
                            axi_s2m.awready <= '1';
                            axi_s2m.wready  <= '1';
                            wr_addr_latched <= unsigned(axi_m2s.awaddr(31 downto 0));
                            axi_s2m.bid <= axi_m2s.awid;

                            -- Perform write
                            addr := to_integer(unsigned(axi_m2s.awaddr(15 downto 0)));
                            is_mem := unsigned(axi_m2s.awaddr(31 downto 16)) = x"8000";
                            is_clint := unsigned(axi_m2s.awaddr(31 downto 16)) = x"0200";

                            if is_mem and mem_initialized = '1' then
                                for i in 0 to AXI4_STRB_WIDTH-1 loop
                                    if axi_m2s.wstrb(i) = '1' and (addr + i) < MEM_SIZE then
                                        mem(addr + i) <= axi_m2s.wdata(i*8+7 downto i*8);
                                    end if;
                                end loop;
                            end if;

                            if is_clint then
                                clint_offset := unsigned(axi_m2s.awaddr(15 downto 0));
                                -- Extract data from correct AXI lane (64-bit in 128-bit bus)
                                if axi_m2s.awaddr(3) = '1' then
                                    lo32 := axi_m2s.wdata(95 downto 64);
                                    hi32 := axi_m2s.wdata(127 downto 96);
                                else
                                    lo32 := axi_m2s.wdata(31 downto 0);
                                    hi32 := axi_m2s.wdata(63 downto 32);
                                end if;
                                if clint_offset = x"4000" then
                                    -- 64-bit SD: write both halves
                                    clint_mtimecmp(31 downto 0) <= unsigned(lo32);
                                    clint_mtimecmp(63 downto 32) <= unsigned(hi32);
                                    -- synthesis translate_off
                                    report "CLINT: mtimecmp write lo=" & to_hstring(lo32)
                                        & " hi=" & to_hstring(hi32)
                                        & " addr=" & to_hstring(std_logic_vector(unsigned(axi_m2s.awaddr(15 downto 0))))
                                        severity note;
                                    -- synthesis translate_on
                                elsif clint_offset = x"4004" then
                                    clint_mtimecmp(63 downto 32) <= unsigned(lo32);
                                end if;
                            end if;

                            axi_state <= AXI_WRITE_RESP;
                        end if;

                    when AXI_READ =>
                        -- Produce read data
                        rdata := (others => '0');
                        addr := to_integer(rd_addr_latched(15 downto 0));
                        is_mem := rd_addr_latched(31 downto 16) = x"8000";
                        is_clint := rd_addr_latched(31 downto 16) = x"0200";

                        if is_mem and mem_initialized = '1' then
                            -- Fill full 128-bit line from BRAM
                            for i in 0 to 15 loop
                                if (addr + i) < MEM_SIZE then
                                    rdata(i*8+7 downto i*8) := mem(addr + i);
                                end if;
                            end loop;
                        end if;

                        if is_clint then
                            -- AXI address is 16-byte aligned by mem_iface.
                            -- Use aligned offset to select register block.
                            -- Lane placement: mtime at 0xBFF8→aligned 0xBFF0,
                            -- data in upper lane (bytes 8-15 of 16-byte block).
                            clint_offset := rd_addr_latched(15 downto 0);
                            if clint_offset = x"BFF0" then
                                -- mtime block (0xBFF0-0xBFFF): mtime at byte 8 (upper lane)
                                rdata(95 downto 64)  := std_logic_vector(clint_mtime(31 downto 0));
                                rdata(127 downto 96) := std_logic_vector(clint_mtime(63 downto 32));
                            elsif clint_offset = x"4000" then
                                -- mtimecmp block (0x4000-0x400F): mtimecmp at byte 0 (lower lane)
                                rdata(31 downto 0)  := std_logic_vector(clint_mtimecmp(31 downto 0));
                                rdata(63 downto 32) := std_logic_vector(clint_mtimecmp(63 downto 32));
                            end if;
                        end if;

                        axi_s2m.rdata  <= rdata;
                        axi_s2m.rresp  <= AXI_RESP_OKAY;
                        axi_s2m.rlast  <= '1';
                        axi_s2m.rvalid <= '1';

                        if axi_m2s.rready = '1' then
                            axi_state <= AXI_IDLE;
                        end if;

                    when AXI_WRITE_RESP =>
                        axi_s2m.bresp  <= AXI_RESP_OKAY;
                        axi_s2m.bvalid <= '1';

                        if axi_m2s.bready = '1' then
                            axi_state <= AXI_IDLE;
                        end if;
                end case;

            end if;

            -- Memory initialization (runs regardless of rst)
            if mem_initialized = '0' and mem_loaded = '1' then
                mem <= mem_init;
                mem_initialized <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- CLINT timer
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                clint_mtime <= (others => '0');
                mtip_out <= '0';
            else
                clint_mtime <= clint_mtime + 1;
                if clint_mtime >= clint_mtimecmp then
                    if mtip_out = '0' then
                        -- synthesis translate_off
                        report "CLINT: MTIP rising, mtime=" & to_hstring(std_logic_vector(clint_mtime))
                            & " mtimecmp=" & to_hstring(std_logic_vector(clint_mtimecmp))
                            severity note;
                        -- synthesis translate_on
                    end if;
                    mtip_out <= '1';
                else
                    mtip_out <= '0';
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Hex file loader
    ---------------------------------------------------------------------------
    hex_loader : process
        file mem_file : text;
        variable line_buf : line;
        variable hex_char : character;
        variable hex_val  : std_logic_vector(31 downto 0);
        variable addr     : integer := 0;
        variable file_status : file_open_status;
        variable nibble   : integer;
        variable mem_copy : mem_array_t := (others => NOP_BYTE0);
    begin
        -- Initialize with NOP pattern
        for i in 0 to MEM_SIZE/4 - 1 loop
            mem_copy(i*4 + 0) := NOP_BYTE0;
            mem_copy(i*4 + 1) := NOP_BYTE1;
            mem_copy(i*4 + 2) := NOP_BYTE1;
            mem_copy(i*4 + 3) := NOP_BYTE1;
        end loop;

        file_open(file_status, mem_file, HEX_FILE, read_mode);
        if file_status /= open_ok then
            report "WARNING: Could not open hex file: " & HEX_FILE severity warning;
            wait;
        end if;

        while not endfile(mem_file) and addr < MEM_SIZE/4 loop
            readline(mem_file, line_buf);
            if line_buf'length >= 8 then
                hex_val := (others => '0');
                for idx in 0 to 7 loop
                    read(line_buf, hex_char);
                    case hex_char is
                        when '0' => nibble := 0;
                        when '1' => nibble := 1;
                        when '2' => nibble := 2;
                        when '3' => nibble := 3;
                        when '4' => nibble := 4;
                        when '5' => nibble := 5;
                        when '6' => nibble := 6;
                        when '7' => nibble := 7;
                        when '8' => nibble := 8;
                        when '9' => nibble := 9;
                        when 'a' | 'A' => nibble := 10;
                        when 'b' | 'B' => nibble := 11;
                        when 'c' | 'C' => nibble := 12;
                        when 'd' | 'D' => nibble := 13;
                        when 'e' | 'E' => nibble := 14;
                        when 'f' | 'F' => nibble := 15;
                        when others => nibble := 0;
                    end case;
                    hex_val((7-idx)*4+3 downto (7-idx)*4) :=
                        std_logic_vector(to_unsigned(nibble, 4));
                end loop;
                -- Store little-endian
                mem_copy(addr*4 + 0) := hex_val(7 downto 0);
                mem_copy(addr*4 + 1) := hex_val(15 downto 8);
                mem_copy(addr*4 + 2) := hex_val(23 downto 16);
                mem_copy(addr*4 + 3) := hex_val(31 downto 24);
                addr := addr + 1;
            end if;
        end loop;

        file_close(mem_file);
        report "Loaded " & integer'image(addr) & " instructions from " & HEX_FILE severity note;

        mem_init <= mem_copy;
        mem_loaded <= '1';
        wait;
    end process hex_loader;

    ---------------------------------------------------------------------------
    -- Stimulus process
    ---------------------------------------------------------------------------
    stim_proc : process
        variable cycle_count : integer := 0;
        variable captured_pc : word_t := (others => '0');
        variable halt_seen   : boolean := false;
        variable post_halt_cycles : integer := 0;
    begin
        wait until mem_loaded = '1';
        wait until rising_edge(clk) and mem_initialized = '1';

        rst <= '1';
        wait for CLK_PERIOD * 5;
        rst <= '0';

        while cycle_count < MAX_CYCLES loop
            wait for CLK_PERIOD;
            cycle_count := cycle_count + 1;
            wait for 0 ns;

            if halted = '1' and not halt_seen then
                report "HALTED at cycle " & integer'image(cycle_count) severity note;
                captured_pc := pc_out;
                halt_seen := true;
                post_halt_cycles := 0;
            end if;

            if halt_seen then
                post_halt_cycles := post_halt_cycles + 1;
                if post_halt_cycles >= 4 then
                    exit;
                end if;
            end if;
        end loop;

        if not halt_seen then
            report "TIMEOUT after " & integer'image(MAX_CYCLES) & " cycles"
                severity warning;
        end if;

        -- Dump register state for difftest
        report "DIFTEST_START" severity note;
        for i in 0 to 31 loop
            dbg_gpr_addr <= to_unsigned(i, 5);
            wait until rising_edge(clk);
            wait for 0 ns;
            wait for 0 ns;
            wait for 0 ns;
            report "x" & integer'image(i) & " = 0x" & to_hstring(dbg_gpr_data) severity note;
        end loop;
        report "pc = 0x" & to_hstring(captured_pc) severity note;
        report "DIFTEST_END" severity note;

        report "Simulation finished after " & integer'image(cycle_count) & " cycles"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
