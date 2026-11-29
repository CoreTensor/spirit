-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Parameterized Cache
-- VHDL-2008
-- Direct-mapped, write-through, write-invalidate
-- 4KB default: 128 lines × 32 bytes/line, 4 beats × 8 bytes
-- FENCE.I: invalidate input clears all valid bits
-- Data storage via bram entity for reliable DP16KD inference
-- Store-to-load forwarding: write-through data forwarded on same-address read

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;

entity spirit_cache is
    generic (
        G_LINE_BITS : natural := 5;    -- log2(bytes per line) = 32 bytes
        G_NUM_LINES : natural := 128;  -- number of cache lines
        G_WRITABLE  : boolean := false  -- true for D$, false for I$
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;

        -- CPU side
        cpu_addr    : in  word_t;
        cpu_req     : in  std_logic;
        cpu_write   : in  std_logic;  -- ignored if G_WRITABLE=false
        cpu_wdata   : in  std_logic_vector(63 downto 0);
        cpu_wstrb   : in  std_logic_vector(7 downto 0);
        cpu_rdata   : out std_logic_vector(63 downto 0);
        cpu_valid   : out std_logic;

        -- Memory side (64-bit)
        mem_addr    : out word_t;
        mem_req     : out std_logic;
        mem_write   : out std_logic;
        mem_wdata   : out std_logic_vector(63 downto 0);
        mem_wstrb   : out std_logic_vector(7 downto 0);
        mem_rdata   : in  std_logic_vector(63 downto 0);
        mem_valid   : in  std_logic;

        -- Cache invalidate (FENCE.I)
        invalidate  : in  std_logic;

        -- Force uncached passthrough (AMO operations)
        bypass      : in  std_logic
    );
end entity spirit_cache;

architecture rtl of spirit_cache is

    -- Geometry constants
    constant LINE_SIZE   : natural := 2 ** G_LINE_BITS;  -- 32 bytes
    constant BEATS       : natural := LINE_SIZE / 8;      -- 4 beats of 8 bytes
    constant INDEX_BITS  : natural := 7;  -- log2(128) = 7
    constant OFFSET_BITS : natural := G_LINE_BITS;        -- 5
    constant TAG_HI      : natural := 31;  -- 32-bit physical addresses
    constant TAG_LO      : natural := INDEX_BITS + OFFSET_BITS;  -- 12
    constant TAG_BITS    : natural := TAG_HI - TAG_LO + 1;      -- 20
    constant INDEX_HI    : natural := TAG_LO - 1;               -- 11
    constant INDEX_LO    : natural := OFFSET_BITS;               -- 5

    -- Data RAM geometry
    constant DATA_WORDS  : natural := G_NUM_LINES * BEATS;  -- 512
    constant RAM_ADDR_BITS : natural := INDEX_BITS + 2;     -- 9 (log2(512))

    -- Tag + valid storage (LUT RAM)
    type tag_array_t is array (0 to G_NUM_LINES - 1) of
        std_logic_vector(TAG_BITS - 1 downto 0);
    signal tags  : tag_array_t := (others => (others => '0'));
    signal valid : std_logic_vector(G_NUM_LINES - 1 downto 0) := (others => '0');

    -- BRAM interface signals
    signal ram_we    : std_logic;
    signal ram_waddr : unsigned(RAM_ADDR_BITS - 1 downto 0);
    signal ram_wdata : std_logic_vector(63 downto 0);
    signal ram_raddr : unsigned(RAM_ADDR_BITS - 1 downto 0);
    signal ram_rdata : std_logic_vector(63 downto 0);

    -- FSM
    type state_t is (
        ST_IDLE,
        ST_TAG_CHECK,
        ST_FILL_0,
        ST_FILL_1,
        ST_FILL_2,
        ST_FILL_3,
        ST_FILL_DONE,
        ST_PASSTHRU_RD,
        ST_PASSTHRU_WR,
        ST_WT_ISSUE,
        ST_WT_WAIT
    );
    signal state : state_t := ST_IDLE;

    -- Latched request
    signal addr_r    : word_t := (others => '0');
    signal write_r   : std_logic := '0';
    signal wdata_r   : std_logic_vector(63 downto 0) := (others => '0');
    signal wstrb_r   : std_logic_vector(7 downto 0) := (others => '0');

    -- Fill state
    signal fill_beat : natural range 0 to BEATS - 1 := 0;
    signal fill_base : word_t := (others => '0');

    -- Saved requested beat data (from fill)
    signal rd_data   : std_logic_vector(63 downto 0) := (others => '0');

    -- Store-to-load forwarding (write-through data for same-address reads)
    signal wt_fwd_addr  : word_t := (others => '0');
    signal wt_fwd_data  : std_logic_vector(63 downto 0) := (others => '0');
    signal wt_fwd_strb  : std_logic_vector(7 downto 0) := (others => '0');
    signal wt_fwd_valid : std_logic := '0';

    -- Memory-side output registers (GHDL workaround: individual signals)
    signal mo_addr   : word_t := (others => '0');
    signal mo_req    : std_logic := '0';
    signal mo_write  : std_logic := '0';
    signal mo_wdata  : std_logic_vector(63 downto 0) := (others => '0');
    signal mo_wstrb  : std_logic_vector(7 downto 0) := (others => '0');

    -- Is this address cacheable?
    -- Cacheable: 0x2xxxxxxx (flash), 0x8xxxxxxx (BRAM)
    function is_cacheable(addr : word_t) return boolean is
        variable top_nibble : std_logic_vector(3 downto 0);
    begin
        top_nibble := addr(31 downto 28);
        return top_nibble = x"2" or top_nibble = x"8";
    end function;

    -- Compute BRAM address from index and beat
    function ram_addr(idx : unsigned; beat : natural)
        return unsigned is
    begin
        return resize(idx & to_unsigned(beat, 2), RAM_ADDR_BITS);
    end function;

begin

    -- Data RAM (BRAM entity for DP16KD inference)
    u_data_ram : entity work.bram
        generic map (
            G_ADDR_BITS => RAM_ADDR_BITS,
            G_DATA_BITS => 64
        )
        port map (
            clk   => clk,
            we    => ram_we,
            waddr => ram_waddr,
            wdata => ram_wdata,
            raddr => ram_raddr,
            rdata => ram_rdata
        );

    -- Memory-side concurrent assignments (GHDL record workaround)
    mem_addr  <= mo_addr;
    mem_req   <= mo_req;
    mem_write <= mo_write;
    mem_wdata <= mo_wdata;
    mem_wstrb <= mo_wstrb;

    ---------------------------------------------------------------
    -- BRAM read address: speculative read in ST_IDLE using
    -- incoming cpu_addr so data is ready in ST_TAG_CHECK
    ---------------------------------------------------------------
    ram_raddr <= ram_addr(
                     unsigned(cpu_addr(INDEX_HI downto INDEX_LO)),
                     to_integer(unsigned(cpu_addr(OFFSET_BITS - 1 downto 3))))
                 when state = ST_IDLE
                 else ram_addr(
                     unsigned(addr_r(INDEX_HI downto INDEX_LO)),
                     to_integer(unsigned(addr_r(OFFSET_BITS - 1 downto 3))));

    ---------------------------------------------------------------
    -- BRAM write port: driven during fill beats
    ---------------------------------------------------------------
    ram_we <= '1' when (state = ST_FILL_0 or state = ST_FILL_1 or
                        state = ST_FILL_2 or state = ST_FILL_3)
                       and mem_valid = '1'
              else '0';

    ram_waddr <= ram_addr(
                     unsigned(addr_r(INDEX_HI downto INDEX_LO)),
                     fill_beat);

    ram_wdata <= mem_rdata;

    ---------------------------------------------------------------
    -- FSM process
    ---------------------------------------------------------------
    process(clk)
        variable v_index : natural range 0 to G_NUM_LINES - 1;
        variable v_tag   : std_logic_vector(TAG_BITS - 1 downto 0);
        variable v_beat  : natural range 0 to BEATS - 1;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state     <= ST_IDLE;
                cpu_valid <= '0';
                cpu_rdata <= (others => '0');
                mo_req    <= '0';
                mo_write  <= '0';
                mo_addr   <= (others => '0');
                mo_wdata  <= (others => '0');
                mo_wstrb  <= (others => '0');
                valid     <= (others => '0');
                fill_beat <= 0;
                addr_r    <= (others => '0');
                write_r   <= '0';
                wt_fwd_valid <= '0';
            else
                -- Defaults
                cpu_valid <= '0';
                mo_req    <= '0';
                mo_write  <= '0';

                -- FENCE.I invalidation
                if invalidate = '1' then
                    valid <= (others => '0');
                    wt_fwd_valid <= '0';
                end if;

                case state is
                    when ST_IDLE =>
                        if cpu_req = '1' then
                            -- Latch request
                            addr_r  <= cpu_addr;
                            write_r <= cpu_write;
                            wdata_r <= cpu_wdata;
                            wstrb_r <= cpu_wstrb;

                            if bypass = '1' then
                                -- AMO or forced uncached: always passthrough
                                if G_WRITABLE and cpu_write = '1' then
                                    state <= ST_PASSTHRU_WR;
                                else
                                    state <= ST_PASSTHRU_RD;
                                end if;
                            elsif G_WRITABLE and cpu_write = '1' then
                                -- Write path: write-through, write-no-allocate
                                if is_cacheable(cpu_addr) then
                                    state <= ST_WT_ISSUE;
                                else
                                    state <= ST_PASSTHRU_WR;
                                end if;
                            elsif not is_cacheable(cpu_addr) then
                                -- Uncacheable read: pass through
                                state <= ST_PASSTHRU_RD;
                            else
                                -- Cacheable read: tag check
                                -- (BRAM read already initiated via ram_raddr)
                                state <= ST_TAG_CHECK;
                            end if;
                        end if;

                    -------------------------------------------------------
                    -- Tag check (1 cycle after latch — BRAM read latency)
                    -- ram_rdata is valid (set up in ST_IDLE)
                    -------------------------------------------------------
                    when ST_TAG_CHECK =>
                        v_index := to_integer(unsigned(addr_r(INDEX_HI downto INDEX_LO)));
                        v_tag   := addr_r(TAG_HI downto TAG_LO);

                        if G_WRITABLE and wt_fwd_valid = '1' and
                           wt_fwd_strb = x"FF" and
                           addr_r(63 downto 3) = wt_fwd_addr(63 downto 3) then
                            -- Store-to-load forwarding: return write-through
                            -- data directly, bypassing fill (full SD only)
                            cpu_rdata <= wt_fwd_data;
                            cpu_valid <= '1';
                            wt_fwd_valid <= '0';
                            state <= ST_IDLE;
                        elsif valid(v_index) = '1' and tags(v_index) = v_tag then
                            -- Hit: return data from BRAM
                            cpu_rdata <= ram_rdata;
                            cpu_valid <= '1';
                            state <= ST_IDLE;
                        else
                            -- Miss: start fill from line-aligned address
                            fill_base <= addr_r(63 downto OFFSET_BITS) &
                                         std_logic_vector(to_unsigned(0, OFFSET_BITS));
                            fill_beat <= 0;
                            -- Issue first beat read
                            mo_addr <= addr_r(63 downto OFFSET_BITS) &
                                       std_logic_vector(to_unsigned(0, OFFSET_BITS));
                            mo_req   <= '1';
                            mo_write <= '0';
                            state <= ST_FILL_0;
                        end if;

                    -------------------------------------------------------
                    -- Fill: 4 sequential 8-byte reads
                    -- Each beat written directly to BRAM via ram_we/waddr/wdata
                    -------------------------------------------------------
                    when ST_FILL_0 | ST_FILL_1 | ST_FILL_2 | ST_FILL_3 =>
                        if mem_valid = '1' then
                            v_beat := to_integer(unsigned(addr_r(OFFSET_BITS - 1 downto 3)));

                            -- Save requested beat for CPU response
                            if fill_beat = v_beat then
                                rd_data <= mem_rdata;
                            end if;

                            if fill_beat = BEATS - 1 then
                                -- All beats received: commit to cache
                                state <= ST_FILL_DONE;
                            else
                                -- Issue next beat
                                fill_beat <= fill_beat + 1;
                                mo_addr <= std_logic_vector(
                                    unsigned(fill_base) +
                                    to_unsigned((fill_beat + 1) * 8, 64));
                                mo_req   <= '1';
                                mo_write <= '0';
                                case fill_beat is
                                    when 0 => state <= ST_FILL_1;
                                    when 1 => state <= ST_FILL_2;
                                    when 2 => state <= ST_FILL_3;
                                    when others => state <= ST_FILL_DONE;
                                end case;
                            end if;
                        else
                            -- Keep request asserted until accepted
                            mo_req <= '1';
                        end if;

                    -------------------------------------------------------
                    -- Fill done: update tag/valid, return data
                    -- (data already written to BRAM during fill beats)
                    -------------------------------------------------------
                    when ST_FILL_DONE =>
                        v_index := to_integer(unsigned(addr_r(INDEX_HI downto INDEX_LO)));
                        v_tag   := addr_r(TAG_HI downto TAG_LO);

                        -- Update tag and valid
                        tags(v_index)  <= v_tag;
                        valid(v_index) <= '1';

                        -- Return requested beat to CPU
                        cpu_rdata <= rd_data;
                        cpu_valid <= '1';
                        state <= ST_IDLE;

                    -------------------------------------------------------
                    -- Passthrough read (uncacheable)
                    -------------------------------------------------------
                    when ST_PASSTHRU_RD =>
                        if mem_valid = '1' then
                            cpu_rdata <= mem_rdata;
                            cpu_valid <= '1';
                            state <= ST_IDLE;
                        else
                            mo_addr  <= addr_r;
                            mo_req   <= '1';
                            mo_write <= '0';
                        end if;

                    -------------------------------------------------------
                    -- Passthrough write (uncacheable or write-no-allocate)
                    -------------------------------------------------------
                    when ST_PASSTHRU_WR =>
                        if mem_valid = '1' then
                            cpu_valid <= '1';
                            state <= ST_IDLE;
                        else
                            mo_addr  <= addr_r;
                            mo_req   <= '1';
                            mo_write <= '1';
                            mo_wdata <= wdata_r;
                            mo_wstrb <= wstrb_r;
                        end if;

                    -------------------------------------------------------
                    -- Write-through: issue write to memory, invalidate
                    -- cache line if present (write-invalidate policy avoids
                    -- BRAM read-modify-write complexity)
                    -------------------------------------------------------
                    when ST_WT_ISSUE =>
                        v_index := to_integer(unsigned(addr_r(INDEX_HI downto INDEX_LO)));
                        v_tag   := addr_r(TAG_HI downto TAG_LO);

                        -- Invalidate line if present (memory will have
                        -- the updated value via write-through)
                        if valid(v_index) = '1' and tags(v_index) = v_tag then
                            valid(v_index) <= '0';
                        end if;

                        -- Save write-through data for store-to-load forwarding
                        wt_fwd_addr  <= addr_r;
                        wt_fwd_data  <= wdata_r;
                        wt_fwd_strb  <= wstrb_r;
                        wt_fwd_valid <= '1';

                        -- Issue write to memory
                        mo_addr  <= addr_r;
                        mo_req   <= '1';
                        mo_write <= '1';
                        mo_wdata <= wdata_r;
                        mo_wstrb <= wstrb_r;
                        state <= ST_WT_WAIT;

                    when ST_WT_WAIT =>
                        if mem_valid = '1' then
                            cpu_valid <= '1';
                            state <= ST_IDLE;
                        else
                            -- Keep write asserted
                            mo_addr  <= addr_r;
                            mo_req   <= '1';
                            mo_write <= '1';
                            mo_wdata <= wdata_r;
                            mo_wstrb <= wstrb_r;
                        end if;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;
