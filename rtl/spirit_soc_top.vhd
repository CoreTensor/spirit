-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Multi-Core SoC Wrapper
-- VHDL-2008
--
-- Drop-in replacement for spirit_cpu_top: same AXI output, same interrupt
-- inputs, adds multi-core internally with bus lock gating, LR/SC
-- invalidation broadcast, and N-to-1 AXI arbiter.
--
-- For G_NUM_CORES=1, all gating/broadcast logic optimizes away.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.axi4_pkg.all;

entity spirit_soc_top is
    generic (
        G_NUM_CORES : natural range 1 to 4 := 1;
        G_RESET_PC  : word_t := x"0000000080000000"
    );
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;

        -- Single merged AXI4 master output
        axi_m2s  : out axi4_m2s_t;
        axi_s2m  : in  axi4_s2m_t;

        -- Per-core interrupts (active only for index < G_NUM_CORES)
        mtip_in  : in  std_logic_vector(3 downto 0) := "0000";
        msip_in  : in  std_logic_vector(3 downto 0) := "0000";
        meip_in  : in  std_logic_vector(3 downto 0) := "0000";

        -- Debug
        halted   : out std_logic_vector(3 downto 0);
        pc_out   : out word_t
    );
end entity spirit_soc_top;

architecture rtl of spirit_soc_top is

    ---------------------------------------------------------------------------
    -- Per-core signal arrays
    ---------------------------------------------------------------------------
    signal core_axi_out : axi4_m2s_array_t(0 to G_NUM_CORES-1);
    signal core_axi_in  : axi4_s2m_array_t(0 to G_NUM_CORES-1);
    signal core_gated   : axi4_m2s_array_t(0 to G_NUM_CORES-1);

    signal core_bus_lock : std_logic_vector(G_NUM_CORES-1 downto 0);
    signal any_bus_lock  : std_logic;

    -- External invalidation per core
    type word_array_t is array (natural range <>) of word_t;
    signal core_ext_inv_valid : std_logic_vector(G_NUM_CORES-1 downto 0);
    signal core_ext_inv_addr  : word_array_t(0 to G_NUM_CORES-1);

    -- Debug per core
    signal core_halted : std_logic_vector(G_NUM_CORES-1 downto 0);
    signal core_pc     : word_array_t(0 to G_NUM_CORES-1);

    ---------------------------------------------------------------------------
    -- AXI Arbiter
    ---------------------------------------------------------------------------
    type arb_state_t is (ARB_IDLE, ARB_READ, ARB_WRITE);
    signal arb_state   : arb_state_t := ARB_IDLE;
    signal arb_grant_r : natural range 0 to G_NUM_CORES-1 := 0;
    signal arb_next_r  : natural range 0 to G_NUM_CORES-1 := 0;

    -- Bus lock zero constant for comparison
    constant BUS_LOCK_ZEROS : std_logic_vector(G_NUM_CORES-1 downto 0) := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- Section B: Core Instantiation
    ---------------------------------------------------------------------------
    gen_cores : for i in 0 to G_NUM_CORES-1 generate
        u_core : entity work.spirit_cpu_top
            generic map (
                G_RESET_PC => G_RESET_PC,
                G_HART_ID  => i
            )
            port map (
                clk           => clk,
                rst           => rst,
                axi_m2s       => core_axi_out(i),
                axi_s2m       => core_axi_in(i),
                bus_lock_hold => core_bus_lock(i),
                ext_inv_valid => core_ext_inv_valid(i),
                ext_inv_addr  => core_ext_inv_addr(i),
                mtip_in       => mtip_in(i),
                msip_in       => msip_in(i),
                meip_in       => meip_in(i),
                pc_out        => core_pc(i),
                halted        => core_halted(i),
                dbg_gpr_addr  => "00000",
                dbg_gpr_data  => open
            );
    end generate;

    ---------------------------------------------------------------------------
    -- Section C: Bus Lock Gating
    -- Gate arvalid/awvalid: allow if no lock active, or this core owns lock
    ---------------------------------------------------------------------------
    any_bus_lock <= '0' when core_bus_lock = BUS_LOCK_ZEROS else '1';

    gen_bus_lock : for i in 0 to G_NUM_CORES-1 generate
        core_gated(i).awvalid <= core_axi_out(i).awvalid
            when (any_bus_lock = '0' or core_bus_lock(i) = '1') else '0';
        core_gated(i).arvalid <= core_axi_out(i).arvalid
            when (any_bus_lock = '0' or core_bus_lock(i) = '1') else '0';

        -- Pass through all other AXI M2S fields
        core_gated(i).awid    <= core_axi_out(i).awid;
        core_gated(i).awaddr  <= core_axi_out(i).awaddr;
        core_gated(i).awlen   <= core_axi_out(i).awlen;
        core_gated(i).awsize  <= core_axi_out(i).awsize;
        core_gated(i).awburst <= core_axi_out(i).awburst;
        core_gated(i).awlock  <= core_axi_out(i).awlock;
        core_gated(i).awcache <= core_axi_out(i).awcache;
        core_gated(i).awprot  <= core_axi_out(i).awprot;
        core_gated(i).awqos   <= core_axi_out(i).awqos;
        core_gated(i).wdata   <= core_axi_out(i).wdata;
        core_gated(i).wstrb   <= core_axi_out(i).wstrb;
        core_gated(i).wlast   <= core_axi_out(i).wlast;
        core_gated(i).wvalid  <= core_axi_out(i).wvalid;
        core_gated(i).bready  <= core_axi_out(i).bready;
        core_gated(i).arid    <= core_axi_out(i).arid;
        core_gated(i).araddr  <= core_axi_out(i).araddr;
        core_gated(i).arlen   <= core_axi_out(i).arlen;
        core_gated(i).arsize  <= core_axi_out(i).arsize;
        core_gated(i).arburst <= core_axi_out(i).arburst;
        core_gated(i).arlock  <= core_axi_out(i).arlock;
        core_gated(i).arcache <= core_axi_out(i).arcache;
        core_gated(i).arprot  <= core_axi_out(i).arprot;
        core_gated(i).arqos   <= core_axi_out(i).arqos;
        core_gated(i).rready  <= core_axi_out(i).rready;
    end generate;

    ---------------------------------------------------------------------------
    -- Section D: LR/SC Invalidation Broadcast
    -- For each core i, notify when any other core j completes a write
    ---------------------------------------------------------------------------
    gen_ext_inv : for i in 0 to G_NUM_CORES-1 generate
        process(all)
        begin
            core_ext_inv_valid(i) <= '0';
            core_ext_inv_addr(i)  <= (others => '0');
            for j in 0 to G_NUM_CORES-1 loop
                if j /= i then
                    if core_gated(j).awvalid = '1' and core_axi_in(j).awready = '1' then
                        core_ext_inv_valid(i) <= '1';
                        core_ext_inv_addr(i)  <= core_gated(j).awaddr;
                    end if;
                end if;
            end loop;
        end process;
    end generate;

    ---------------------------------------------------------------------------
    -- Section E: N-to-1 AXI Arbiter
    -- Simple FSM merging N gated masters to 1 AXI output.
    -- SPIRIT MCU uses single-beat transactions only (no bursts).
    ---------------------------------------------------------------------------

    -- Mux: output AXI M2S from granted core
    -- Gate valid signals in ARB_IDLE to prevent misrouted handshake when
    -- arb_grant_r (old) differs from the core about to be granted (new).
    process(all)
    begin
        axi_m2s <= core_gated(arb_grant_r);
        if arb_state = ARB_IDLE then
            axi_m2s.arvalid <= '0';
            axi_m2s.awvalid <= '0';
            axi_m2s.wvalid  <= '0';
        end if;
    end process;

    -- Demux: route AXI S2M to granted core only during active transaction
    gen_demux : for i in 0 to G_NUM_CORES-1 generate
        process(all)
        begin
            if i = arb_grant_r and arb_state /= ARB_IDLE then
                core_axi_in(i) <= axi_s2m;
            else
                core_axi_in(i) <= AXI4_S2M_INIT;
            end if;
        end process;
    end generate;

    -- Arbiter FSM
    process(clk)
        variable next_grant : natural range 0 to G_NUM_CORES-1;
        variable found      : boolean;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                arb_state   <= ARB_IDLE;
                arb_grant_r <= 0;
                arb_next_r  <= 0;
            else
                case arb_state is
                    when ARB_IDLE =>
                        -- Round-robin scan: start from arb_next_r
                        found := false;
                        for offset in 0 to G_NUM_CORES-1 loop
                            if not found then
                                if arb_next_r + offset >= G_NUM_CORES then
                                    next_grant := arb_next_r + offset - G_NUM_CORES;
                                else
                                    next_grant := arb_next_r + offset;
                                end if;
                                if core_gated(next_grant).arvalid = '1' then
                                    arb_grant_r <= next_grant;
                                    arb_state   <= ARB_READ;
                                    found := true;
                                elsif core_gated(next_grant).awvalid = '1' then
                                    arb_grant_r <= next_grant;
                                    arb_state   <= ARB_WRITE;
                                    found := true;
                                end if;
                            end if;
                        end loop;

                    when ARB_READ =>
                        -- Wait for read response: rvalid + rlast
                        if axi_s2m.rvalid = '1' and axi_s2m.rlast = '1'
                           and core_gated(arb_grant_r).rready = '1' then
                            arb_state <= ARB_IDLE;
                            if arb_grant_r = G_NUM_CORES - 1 then
                                arb_next_r <= 0;
                            else
                                arb_next_r <= arb_grant_r + 1;
                            end if;
                        end if;

                    when ARB_WRITE =>
                        -- Wait for write response: bvalid
                        if axi_s2m.bvalid = '1'
                           and core_gated(arb_grant_r).bready = '1' then
                            arb_state <= ARB_IDLE;
                            if arb_grant_r = G_NUM_CORES - 1 then
                                arb_next_r <= 0;
                            else
                                arb_next_r <= arb_grant_r + 1;
                            end if;
                        end if;
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Section F: Debug Outputs
    ---------------------------------------------------------------------------
    process(all)
        variable h : std_logic_vector(3 downto 0);
    begin
        h := (others => '0');
        h(G_NUM_CORES-1 downto 0) := core_halted;
        halted <= h;
    end process;

    pc_out <= core_pc(0);

end architecture rtl;
