-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT CSR Unit (M-mode only)
-- VHDL-2008
-- Supports: mstatus, misa, mtvec, mepc, mcause, mtval, mscratch,
--           mie, mip, mcycle, minstret, mhartid, sim_halt(0x7C0)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_csr is
    generic (
        G_HART_ID : natural := 0
    );
    port (
        clk             : in  std_logic;
        rst             : in  std_logic;

        -- CSR read/write interface
        csr_addr        : in  csr_addr_t;
        csr_op          : in  std_logic_vector(2 downto 0);
        csr_wdata       : in  word_t;
        csr_rdata       : out word_t;
        csr_we          : in  std_logic;

        -- Trap entry
        trap_entry      : in  std_logic;
        trap_is_interrupt : in  std_logic;
        trap_cause      : in  std_logic_vector(3 downto 0);
        trap_pc         : in  word_t;
        trap_val        : in  word_t;

        -- MRET
        mret_exec       : in  std_logic;
        mepc_out        : out word_t;
        mtvec_out       : out word_t;

        -- Interrupt interface
        interrupt_pending : out std_logic;
        interrupt_cause   : out std_logic_vector(3 downto 0);

        -- WFI wake: (mip & mie) != 0, ignoring mstatus.MIE (per spec)
        wfi_wake          : out std_logic;

        -- External interrupt inputs
        mtip_in         : in  std_logic;
        meip_in         : in  std_logic;
        msip_in         : in  std_logic;

        -- Simulation halt
        sim_halt        : out std_logic;

        -- Performance
        instr_retire    : in  std_logic
    );
end entity spirit_csr;

architecture rtl of spirit_csr is

    -- CSR addresses
    constant CSR_MSTATUS   : csr_addr_t := x"300";
    constant CSR_MISA      : csr_addr_t := x"301";
    constant CSR_MIE       : csr_addr_t := x"304";
    constant CSR_MTVEC     : csr_addr_t := x"305";
    constant CSR_MSCRATCH  : csr_addr_t := x"340";
    constant CSR_MEPC      : csr_addr_t := x"341";
    constant CSR_MCAUSE    : csr_addr_t := x"342";
    constant CSR_MTVAL     : csr_addr_t := x"343";
    constant CSR_MIP       : csr_addr_t := x"344";
    constant CSR_MCYCLE    : csr_addr_t := x"B00";
    constant CSR_MINSTRET  : csr_addr_t := x"B02";
    constant CSR_MCYCLEH   : csr_addr_t := x"B80";
    constant CSR_MINSTRETH : csr_addr_t := x"B82";
    constant CSR_MHARTID   : csr_addr_t := x"F14";
    constant CSR_SIM_HALT  : csr_addr_t := x"7C0";

    -- mstatus bit positions
    constant MSTATUS_MIE_BIT  : natural := 3;
    constant MSTATUS_MPIE_BIT : natural := 7;

    -- misa: RV64IMA (MXL=2, I+M+A)
    --   bit 63:62 = 10 (MXL=2, XLEN=64)
    --   bit 0 = A, bit 8 = I, bit 12 = M
    constant MISA_VALUE : word_t := x"8000000000001101";

    -- CSR registers
    signal mstatus_mie  : std_logic := '0';
    signal mstatus_mpie : std_logic := '0';

    signal mtvec_r      : word_t := (others => '0');
    signal mscratch_r   : word_t := (others => '0');
    signal mepc_r       : word_t := (others => '0');
    signal mcause_r     : word_t := (others => '0');
    signal mtval_r      : word_t := (others => '0');
    signal mie_r        : word_t := (others => '0');

    signal mcycle_r     : unsigned(63 downto 0) := (others => '0');
    signal minstret_r   : unsigned(63 downto 0) := (others => '0');

    signal sim_halt_r   : std_logic := '0';

    -- Composed mstatus value
    signal mstatus_val  : word_t;

    -- MIP (read-only, derived from external inputs)
    signal mip_val      : word_t;

    -- CSR write value after applying op (RW/RS/RC)
    signal csr_new_val  : word_t;
    signal csr_old_val  : word_t;

begin

    -- Compose mstatus
    mstatus_val <= (MSTATUS_MIE_BIT => mstatus_mie,
                    MSTATUS_MPIE_BIT => mstatus_mpie,
                    others => '0');

    -- Compose mip from external inputs
    --   bit 3 = MSIP, bit 7 = MTIP, bit 11 = MEIP
    mip_val <= (3 => msip_in, 7 => mtip_in, 11 => meip_in, others => '0');

    -- CSR read mux (combinational)
    process(all)
    begin
        csr_old_val <= (others => '0');
        case csr_addr is
            when CSR_MSTATUS   => csr_old_val <= mstatus_val;
            when CSR_MISA      => csr_old_val <= MISA_VALUE;
            when CSR_MIE       => csr_old_val <= mie_r;
            when CSR_MTVEC     => csr_old_val <= mtvec_r;
            when CSR_MSCRATCH  => csr_old_val <= mscratch_r;
            when CSR_MEPC      => csr_old_val <= mepc_r;
            when CSR_MCAUSE    => csr_old_val <= mcause_r;
            when CSR_MTVAL     => csr_old_val <= mtval_r;
            when CSR_MIP       => csr_old_val <= mip_val;
            when CSR_MCYCLE    => csr_old_val <= std_logic_vector(mcycle_r);
            when CSR_MINSTRET  => csr_old_val <= std_logic_vector(minstret_r);
            when CSR_MCYCLEH   => csr_old_val <= (others => '0');  -- SPIRIT: upper half is in the 64-bit register
            when CSR_MINSTRETH => csr_old_val <= (others => '0');
            when CSR_MHARTID   => csr_old_val <= std_logic_vector(to_unsigned(G_HART_ID, 64));
            when others        => csr_old_val <= (others => '0');
        end case;
    end process;

    csr_rdata <= csr_old_val;

    -- Compute new CSR value based on operation
    process(all)
    begin
        case csr_op is
            when RV_FUNCT3_CSRRW | RV_FUNCT3_CSRRWI =>
                csr_new_val <= csr_wdata;
            when RV_FUNCT3_CSRRS | RV_FUNCT3_CSRRSI =>
                csr_new_val <= csr_old_val or csr_wdata;
            when RV_FUNCT3_CSRRC | RV_FUNCT3_CSRRCI =>
                csr_new_val <= csr_old_val and not csr_wdata;
            when others =>
                csr_new_val <= csr_wdata;
        end case;
    end process;

    -- Outputs
    mepc_out  <= mepc_r;
    mtvec_out <= mtvec_r;
    sim_halt  <= sim_halt_r;

    -- Interrupt pending + WFI wake logic
    -- interrupt_pending: MIE=1 and any enabled interrupt pending (for trap entry)
    -- wfi_wake: any enabled interrupt pending, ignoring MIE (for WFI wake per spec)
    -- Both driven from same process to avoid GHDL synthesis issues with mixed
    -- concurrent assignments and process outputs in the same entity.
    process(all)
        variable ip : std_logic;
        variable cause : std_logic_vector(3 downto 0);
        variable wake : std_logic;
    begin
        ip := '0';
        cause := "0000";
        wake := '0';

        -- WFI wake: (mip & mie) != 0, ignoring mstatus.MIE
        if (meip_in = '1' and mie_r(11) = '1')
           or (msip_in = '1' and mie_r(3) = '1')
           or (mtip_in = '1' and mie_r(7) = '1') then
            wake := '1';
        end if;

        -- Interrupt pending: additionally requires mstatus.MIE
        if mstatus_mie = '1' and wake = '1' then
            -- Priority: MEI > MSI > MTI
            if meip_in = '1' and mie_r(11) = '1' then
                ip := '1';
                cause := x"B";  -- 11: Machine external interrupt
            elsif msip_in = '1' and mie_r(3) = '1' then
                ip := '1';
                cause := x"3";  -- 3: Machine software interrupt
            elsif mtip_in = '1' and mie_r(7) = '1' then
                ip := '1';
                cause := x"7";  -- 7: Machine timer interrupt
            end if;
        end if;

        interrupt_pending <= ip;
        interrupt_cause   <= cause;
        wfi_wake          <= wake;
    end process;

    -- CSR write + trap + mret logic
    process(clk)
        variable mcause_tmp : word_t;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                mstatus_mie  <= '0';
                mstatus_mpie <= '0';
                mtvec_r      <= (others => '0');
                mscratch_r   <= (others => '0');
                mepc_r       <= (others => '0');
                mcause_r     <= (others => '0');
                mtval_r      <= (others => '0');
                mie_r        <= (others => '0');
                mcycle_r     <= (others => '0');
                minstret_r   <= (others => '0');
                sim_halt_r   <= '0';
            else
                -- Cycle counter always increments
                mcycle_r <= mcycle_r + 1;

                -- Instruction retire counter
                if instr_retire = '1' then
                    minstret_r <= minstret_r + 1;
                end if;

                -- Trap entry (highest priority for mstatus)
                if trap_entry = '1' then
                    mepc_r <= trap_pc;
                    mcause_tmp := (others => '0');
                    mcause_tmp(63) := trap_is_interrupt;
                    mcause_tmp(3 downto 0) := trap_cause;
                    mcause_r <= mcause_tmp;
                    mtval_r      <= trap_val;
                    mstatus_mpie <= mstatus_mie;
                    mstatus_mie  <= '0';

                -- MRET
                elsif mret_exec = '1' then
                    mstatus_mie  <= mstatus_mpie;
                    mstatus_mpie <= '1';

                -- CSR writes
                elsif csr_we = '1' then
                    case csr_addr is
                        when CSR_MSTATUS =>
                            mstatus_mie  <= csr_new_val(MSTATUS_MIE_BIT);
                            mstatus_mpie <= csr_new_val(MSTATUS_MPIE_BIT);
                        when CSR_MIE =>
                            mie_r <= csr_new_val;
                        when CSR_MTVEC =>
                            mtvec_r <= csr_new_val;
                        when CSR_MSCRATCH =>
                            mscratch_r <= csr_new_val;
                        when CSR_MEPC =>
                            -- MEPC bit[0] always 0 (IALIGN=32)
                            mepc_r <= csr_new_val(63 downto 1) & '0';
                        when CSR_MCAUSE =>
                            mcause_r <= csr_new_val;
                        when CSR_MTVAL =>
                            mtval_r <= csr_new_val;
                        when CSR_MCYCLE =>
                            mcycle_r <= unsigned(csr_new_val);
                        when CSR_MINSTRET =>
                            minstret_r <= unsigned(csr_new_val);
                        when CSR_SIM_HALT =>
                            sim_halt_r <= '1';  -- latch high on any write
                        when others =>
                            null;
                    end case;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
