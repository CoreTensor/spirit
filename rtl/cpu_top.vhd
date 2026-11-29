-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- RV64IMA CPU Top Level (M-mode MCU)
-- VHDL-2008
-- 5-stage in-order pipeline: Fetch -> Decode -> Execute -> Memory -> Writeback
-- M-mode only, no cache, AXI4 bus interface via spirit_mem_iface
-- AMO support: LR/SC + RMW atomics with bus lock

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;
use work.axi4_pkg.all;

entity spirit_cpu_top is
    generic (
        G_RESET_PC : word_t := x"0000000080000000";
        G_HART_ID  : natural := 0
    );
    port (
        clk             : in  std_logic;
        rst             : in  std_logic;

        -- AXI4 master
        axi_m2s         : out axi4_m2s_t;
        axi_s2m         : in  axi4_s2m_t;

        -- Bus lock (for SoC-level AMO gating)
        bus_lock_hold   : out std_logic;

        -- Interrupt inputs
        mtip_in         : in  std_logic := '0';
        meip_in         : in  std_logic := '0';
        msip_in         : in  std_logic := '0';

        -- External reservation invalidation (multi-core LR/SC)
        ext_inv_valid   : in  std_logic := '0';
        ext_inv_addr    : in  word_t := (others => '0');

        -- Debug / status
        pc_out          : out word_t;
        halted          : out std_logic;

        -- Debug GPR read port
        dbg_gpr_addr    : in  reg_addr_t;
        dbg_gpr_data    : out word_t
    );
end entity spirit_cpu_top;

architecture rtl of spirit_cpu_top is

    ---------------------------------------------------------------------------
    -- Fetch stage signals
    ---------------------------------------------------------------------------
    signal fetch_pc    : word_t;
    signal fetch_instr : std_logic_vector(31 downto 0);

    -- Instruction bus (fetch <-> mem_iface)
    signal ibus_addr   : word_t;
    signal ibus_rdata  : std_logic_vector(31 downto 0);
    signal ibus_req    : std_logic;
    signal ibus_ack    : std_logic;
    signal ibus_valid  : std_logic;
    signal ibus_fault  : std_logic;

    ---------------------------------------------------------------------------
    -- IF/ID register outputs
    ---------------------------------------------------------------------------
    signal if_id_pc    : word_t;
    signal if_id_instr : std_logic_vector(31 downto 0);
    signal if_id_exc   : exc_code_t;

    ---------------------------------------------------------------------------
    -- Decode signals
    ---------------------------------------------------------------------------
    signal opcode_d       : std_logic_vector(6 downto 0);
    signal rd_d           : reg_addr_t;
    signal rs1_d          : reg_addr_t;
    signal rs2_d          : reg_addr_t;
    signal funct3_d       : std_logic_vector(2 downto 0);
    signal funct7_d       : std_logic_vector(6 downto 0);
    signal reg_write_d    : std_logic;
    signal decode_alu_op  : alu_op_t;
    signal mem_read_d     : std_logic;
    signal mem_write_d    : std_logic;
    signal mem_size_d     : std_logic_vector(2 downto 0);
    signal mem_sign_ext_d : std_logic;
    signal branch_d       : std_logic;
    signal branch_op_d    : std_logic_vector(2 downto 0);
    signal jump_d         : std_logic;
    signal is_jalr_d      : std_logic;
    signal csr_op_d       : std_logic_vector(2 downto 0);
    signal csr_addr_d     : csr_addr_t;
    signal csr_imm_d      : std_logic;
    signal csr_uimm_d     : std_logic_vector(4 downto 0);
    signal amo_op_d       : amo_op_t;
    signal illegal_instr  : std_logic;
    signal ecall_d        : std_logic;
    signal ebreak_d       : std_logic;
    signal mret_d         : std_logic;
    signal wfi_d          : std_logic;
    signal fence_d        : std_logic;
    signal fence_i_d      : std_logic;

    -- ALU source control
    signal alu_src : std_logic;

    -- Immediate
    signal imm : word_t;

    -- Exception combining (fetch + decode)
    signal id_exc_in : exc_code_t;

    ---------------------------------------------------------------------------
    -- ID/EX register outputs
    ---------------------------------------------------------------------------
    signal id_ex_pc           : word_t;
    signal id_ex_rs1_val      : word_t;
    signal id_ex_rs2_val      : word_t;
    signal id_ex_imm          : word_t;
    signal id_ex_rd           : reg_addr_t;
    signal id_ex_rs1_addr     : reg_addr_t;
    signal id_ex_rs2_addr     : reg_addr_t;
    signal id_ex_alu_op       : alu_op_t;
    signal id_ex_branch_op    : std_logic_vector(2 downto 0);
    signal id_ex_reg_write    : std_logic;
    signal id_ex_alu_src      : std_logic;
    signal id_ex_is_jalr      : std_logic;
    signal id_ex_branch       : std_logic;
    signal id_ex_jump         : std_logic;
    signal id_ex_mem_read     : std_logic;
    signal id_ex_mem_write    : std_logic;
    signal id_ex_mem_size     : std_logic_vector(2 downto 0);
    signal id_ex_mem_sign_ext : std_logic;
    signal id_ex_csr_op       : std_logic_vector(2 downto 0);
    signal id_ex_csr_addr     : csr_addr_t;
    signal id_ex_csr_imm      : std_logic;
    signal id_ex_csr_uimm     : std_logic_vector(4 downto 0);
    signal id_ex_mret         : std_logic;
    signal id_ex_wfi          : std_logic;
    signal id_ex_fence        : std_logic;
    signal id_ex_fence_i      : std_logic;
    signal id_ex_amo_op       : amo_op_t;
    signal id_ex_exc          : exc_code_t;
    signal id_ex_ecall        : std_logic;
    signal id_ex_ebreak       : std_logic;

    ---------------------------------------------------------------------------
    -- Execute stage outputs
    ---------------------------------------------------------------------------
    signal alu_result       : word_t;
    signal alu_result_final : word_t;
    signal branch_target    : word_t;
    signal branch_taken     : std_logic;
    signal rs2_forwarded    : word_t;
    signal csr_wdata_from_ex : word_t;
    signal jalr_misalign    : std_logic;
    signal branch_misalign  : std_logic;
    signal jal_misalign     : std_logic;
    signal ex_next_pc       : word_t;
    signal ex_exc_combined  : exc_code_t;

    ---------------------------------------------------------------------------
    -- Multiply unit signals
    ---------------------------------------------------------------------------
    signal mul_is_mul : std_logic;
    signal mul_start  : std_logic;
    signal mul_result : word_t;
    signal mul_stall  : std_logic;

    ---------------------------------------------------------------------------
    -- Division unit signals
    ---------------------------------------------------------------------------
    signal div_is_div : std_logic;
    signal div_start  : std_logic;
    signal div_result : word_t;
    signal div_stall  : std_logic;

    -- CSR signals (from execute)
    signal csr_rdata     : word_t;
    signal csr_we        : std_logic;
    signal csr_wdata_mux : word_t;

    ---------------------------------------------------------------------------
    -- EX/MEM register outputs
    ---------------------------------------------------------------------------
    signal ex_mem_pc            : word_t;
    signal ex_mem_alu_result    : word_t;
    signal ex_mem_branch_target : word_t;
    signal ex_mem_rs2_val       : word_t;
    signal ex_mem_rd            : reg_addr_t;
    signal ex_mem_reg_write     : std_logic;
    signal ex_mem_mem_read      : std_logic;
    signal ex_mem_mem_write     : std_logic;
    signal ex_mem_mem_size      : std_logic_vector(2 downto 0);
    signal ex_mem_mem_sign_ext  : std_logic;
    signal ex_mem_amo_op        : amo_op_t;
    signal ex_mem_next_pc       : word_t;
    signal ex_mem_exc           : exc_code_t;

    ---------------------------------------------------------------------------
    -- Memory stage outputs
    ---------------------------------------------------------------------------
    signal mem_dbus_addr   : word_t;
    signal mem_dbus_wdata  : word_t;
    signal mem_dbus_we     : std_logic;
    signal mem_dbus_re     : std_logic;
    signal mem_dbus_be     : std_logic_vector(7 downto 0);
    signal mem_data_out    : word_t;
    signal mem_exc_out     : exc_code_t;

    -- Data bus (memory stage <-> mem_iface)
    signal dbus_rdata  : word_t;
    signal dbus_req    : std_logic;
    signal dbus_valid  : std_logic;
    signal dbus_fault  : std_logic;
    signal dbus_stall  : std_logic;

    ---------------------------------------------------------------------------
    -- MEM/WB register outputs
    ---------------------------------------------------------------------------
    signal mem_wb_pc            : word_t;
    signal mem_wb_alu_result    : word_t;
    signal mem_wb_branch_target : word_t;
    signal mem_wb_mem_data      : word_t;
    signal mem_wb_rd            : reg_addr_t;
    signal mem_wb_reg_write     : std_logic;
    signal mem_wb_mem_read      : std_logic;
    signal mem_wb_next_pc       : word_t;
    signal mem_wb_exc           : exc_code_t;

    ---------------------------------------------------------------------------
    -- Writeback stage
    ---------------------------------------------------------------------------
    signal wb_result : word_t;

    ---------------------------------------------------------------------------
    -- Register file signals
    ---------------------------------------------------------------------------
    signal rf_rs1_data    : word_t;
    signal rf_rs2_data    : word_t;
    signal rf_wr_en       : std_logic;
    signal rf_wr_en_gated : std_logic;
    signal rf_wr_addr     : reg_addr_t;
    signal rf_wr_data     : word_t;
    signal rf_rd_addr_a   : reg_addr_t;
    signal rf_rd_addr_b   : reg_addr_t;
    signal rf_rd_en       : std_logic;

    -- WB->ID bypass signals
    signal rf_rs1_final : word_t;
    signal rf_rs2_final : word_t;
    signal wb_en_d1     : std_logic := '0';
    signal wb_addr_d1   : reg_addr_t := (others => '0');
    signal wb_data_d1   : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- Pipeline control
    ---------------------------------------------------------------------------
    signal flush          : std_logic;
    signal id_ex_flush    : std_logic;
    signal ex_mem_flush   : std_logic;
    signal pc_src         : std_logic;
    signal pc_target      : word_t;
    signal pipeline_stall : std_logic;
    signal front_stall    : std_logic;
    signal hazard_stall   : std_logic;

    -- Instruction fetch stall
    signal ifetch_pending    : std_logic := '0';
    signal ifetch_data_valid : std_logic := '0';  -- fetch response waiting to be consumed
    signal ifetch_stall      : std_logic;

    -- Halt mechanism
    signal halted_reg  : std_logic := '0';
    signal halt_delay  : std_logic_vector(2 downto 0) := "000";
    signal sim_halt    : std_logic;

    -- Trap control
    signal trap_entry        : std_logic;
    signal trap_pending      : std_logic := '0';
    signal trap_pc           : word_t;
    signal trap_cause        : std_logic_vector(3 downto 0);
    signal trap_value        : word_t;
    signal trap_is_interrupt : std_logic;
    signal trap_vec_out      : word_t;
    signal trap_target       : word_t;

    -- MRET control
    signal mret_exec    : std_logic;
    signal mret_pending : std_logic := '0';
    signal mret_pc      : word_t;

    -- WFI control
    signal wfi_active : std_logic := '0';
    signal wfi_stall  : std_logic;

    -- Interrupt signals
    signal interrupt_pending : std_logic;
    signal interrupt_cause   : std_logic_vector(3 downto 0);
    signal wfi_wake          : std_logic;

    -- Pipeline fill counter
    signal reset_count    : unsigned(2 downto 0) := "101";
    signal pipeline_valid : std_logic := '0';

    -- Per-stage validity
    signal if_id_valid  : std_logic := '0';
    signal id_ex_valid  : std_logic := '0';
    signal ex_mem_valid : std_logic := '0';
    signal mem_wb_valid : std_logic := '0';

    -- Instruction commit
    signal instr_commit : std_logic;

    -- Fetch exception
    signal if_exc : exc_code_t;

    ---------------------------------------------------------------------------
    -- AMO FSM
    ---------------------------------------------------------------------------
    type amo_state_t is (
        AMO_IDLE,
        AMO_READ_WAIT,
        AMO_WRITE_ISSUE,
        AMO_WRITE_WAIT
    );
    signal amo_state     : amo_state_t := AMO_IDLE;
    signal amo_stall     : std_logic;
    signal amo_rd_data   : word_t := (others => '0');
    signal amo_result    : word_t;
    signal amo_wr_data   : word_t;
    signal amo_active    : std_logic;
    signal amo_lock      : std_logic;

    -- AMO result override for SC (rd = 0 success, 1 failure)
    signal amo_result_r  : word_t := (others => '0');
    signal amo_active_r  : std_logic := '0';
    -- Captured rs2 and op for AMO computation (ex_mem_* stale after pipeline advance)
    signal amo_rs2_r     : word_t := (others => '0');
    signal amo_op_r      : amo_op_t := AMO_NONE;

    -- LR/SC reservation
    signal lr_valid      : std_logic := '0';
    signal lr_addr       : word_t := (others => '0');
    signal sc_success    : std_logic;

    -- AMO data bus override
    signal amo_dbus_addr  : word_t;
    signal amo_dbus_wdata : word_t;
    signal amo_dbus_wstrb : std_logic_vector(7 downto 0);
    signal amo_dbus_req   : std_logic;
    signal amo_dbus_write : std_logic;
    signal amo_dbus_size  : std_logic_vector(2 downto 0);

    -- Muxed data bus to mem_iface
    signal mif_d_addr  : word_t;
    signal mif_d_wdata : word_t;
    signal mif_d_wstrb : std_logic_vector(7 downto 0);
    signal mif_d_req   : std_logic;
    signal mif_d_write : std_logic;
    signal mif_d_size  : std_logic_vector(2 downto 0);

begin

    ---------------------------------------------------------------------------
    -- Pipeline stall hierarchy
    ---------------------------------------------------------------------------
    wfi_stall <= wfi_active and not wfi_wake;
    dbus_stall <= (ex_mem_mem_read or ex_mem_mem_write) and not dbus_valid and not dbus_fault
                  when amo_state = AMO_IDLE else '0';
    -- Back-end stall: multi-cycle ops that block pipeline advancement
    -- Pipeline registers use this for stall — when '0', all stages advance
    -- ifetch_stall: stall front-end when fetch in progress and data not yet ready
    ifetch_stall <= ibus_req or (ifetch_pending and not ibus_valid and not ifetch_data_valid);
    pipeline_stall <= halted_reg or wfi_stall or dbus_stall or mul_stall or div_stall or amo_stall;

    -- Front-end stall: controls fetch PC + bubble insertion into IF/ID
    -- When front_stall='1' but pipeline_stall='0', pipeline advances with bubbles
    front_stall <= pipeline_stall or ifetch_stall or hazard_stall or not pipeline_valid;

    -- Instruction commit: WB retires without exception
    -- WB retires when pipeline_stall=0 (all stages advance, line 1005).
    -- front_stall only gates the frontend; WB still fires.
    instr_commit <= mem_wb_valid and not pipeline_stall
                    and not (trap_entry and not trap_is_interrupt)
                    when mem_wb_exc = EXC_NONE else '0';

    ---------------------------------------------------------------------------
    -- Fetch Stage
    ---------------------------------------------------------------------------
    -- The fetch drives ibus_addr; mem_iface returns ibus_rdata asynchronously
    -- For MCU (no cache), fetch presents address and expects data next cycle
    -- via mem_iface AXI transaction
    ibus_req <= pipeline_valid and not halted_reg and not wfi_stall
                and not ifetch_pending and not ifetch_data_valid
                and not dbus_stall and not mul_stall and not div_stall and not amo_stall
                and not hazard_stall
                and not flush;

    fetch_inst : entity work.spirit_fetch
        generic map (G_RESET_PC => G_RESET_PC)
        port map (
            clk        => clk,
            rst        => rst,
            stall      => front_stall,
            flush      => flush,
            pc_src     => pc_src,
            pc_target  => pc_target,
            ibus_addr  => ibus_addr,
            ibus_rdata => ibus_rdata,
            fetch_pc   => fetch_pc,
            fetch_instr => fetch_instr
        );

    ---------------------------------------------------------------------------
    -- Register file address extraction (from IF stage for sync read)
    ---------------------------------------------------------------------------
    rf_rd_addr_a <= dbg_gpr_addr when halted_reg = '1'
                    else unsigned(fetch_instr(19 downto 15));
    rf_rd_addr_b <= unsigned(fetch_instr(24 downto 20));
    rf_rd_en <= '1' when front_stall = '0' else
                '1' when halted_reg = '1' else '0';

    ---------------------------------------------------------------------------
    -- Exception combining (fetch + decode)
    ---------------------------------------------------------------------------
    process(all)
    begin
        if if_id_exc /= EXC_NONE then
            id_exc_in <= if_id_exc;
        elsif illegal_instr = '1' then
            id_exc_in <= EXC_ILLEGAL_INSTR;
        elsif ebreak_d = '1' then
            id_exc_in <= EXC_BREAKPOINT;
        elsif ecall_d = '1' then
            id_exc_in <= EXC_ECALL_MMODE;
        else
            id_exc_in <= EXC_NONE;
        end if;
    end process;

    -- Fetch exception from mem_iface fault
    if_exc <= EXC_INST_ACCESS_FAULT when ibus_fault = '1' else EXC_NONE;

    ---------------------------------------------------------------------------
    -- IF/ID Pipeline Register
    ---------------------------------------------------------------------------
    -- IF/ID: flush inserts bubble when front-end stalls or control-flow redirect
    if_id_reg_inst : entity work.spirit_if_id_reg
        port map (
            clk       => clk,
            rst       => rst,
            stall     => pipeline_stall,
            flush     => flush or ifetch_stall or not pipeline_valid,
            in_pc     => fetch_pc,
            in_instr  => fetch_instr,
            in_exc    => if_exc,
            out_pc    => if_id_pc,
            out_instr => if_id_instr,
            out_exc   => if_id_exc
        );

    ---------------------------------------------------------------------------
    -- Immediate Generator
    ---------------------------------------------------------------------------
    immgen_inst : entity work.spirit_immgen
        port map (
            instr => if_id_instr,
            imm   => imm
        );

    ---------------------------------------------------------------------------
    -- Instruction Decoder
    ---------------------------------------------------------------------------
    decode_inst : entity work.spirit_decode
        port map (
            instr         => if_id_instr,
            opcode        => opcode_d,
            rd            => rd_d,
            rs1           => rs1_d,
            rs2           => rs2_d,
            funct3        => funct3_d,
            funct7        => funct7_d,
            reg_write     => reg_write_d,
            alu_op        => decode_alu_op,
            mem_read      => mem_read_d,
            mem_write     => mem_write_d,
            mem_size      => mem_size_d,
            mem_sign_ext  => mem_sign_ext_d,
            branch        => branch_d,
            branch_op     => branch_op_d,
            jump          => jump_d,
            is_jalr       => is_jalr_d,
            csr_op        => csr_op_d,
            csr_addr      => csr_addr_d,
            csr_imm       => csr_imm_d,
            csr_uimm      => csr_uimm_d,
            amo_op        => amo_op_d,
            illegal_instr => illegal_instr,
            ecall         => ecall_d,
            ebreak        => ebreak_d,
            mret          => mret_d,
            wfi           => wfi_d,
            fence         => fence_d,
            fence_i       => fence_i_d
        );

    -- ALU source: 1 for I-type/S-type/U-type (use imm), 0 for R-type (use rs2)
    process(all)
    begin
        case if_id_instr(6 downto 0) is
            when RV_OP_OP_IMM | RV_OP_OP_IMM_32 | RV_OP_LOAD | RV_OP_STORE |
                 RV_OP_JALR | RV_OP_LUI | RV_OP_AUIPC | RV_OP_AMO =>
                alu_src <= '1';
            when others =>
                alu_src <= '0';
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- Hazard Detection Unit
    ---------------------------------------------------------------------------
    hazard_inst : entity work.spirit_hazard
        port map (
            id_rs1       => rs1_d,
            id_rs2       => rs2_d,
            ex_rd        => id_ex_rd,
            ex_reg_write => id_ex_reg_write,
            ex_mem_read  => id_ex_mem_read,
            amo_stall    => amo_stall,
            stall        => hazard_stall
        );

    -- (JAL handled in EX stage alongside JALR — simpler for MCU with multi-cycle fetch)

    ---------------------------------------------------------------------------
    -- Register File
    ---------------------------------------------------------------------------
    -- Gate writes during trap/mret/halt
    rf_wr_en_gated <= rf_wr_en
                      and not (trap_entry and not trap_is_interrupt)
                      and not halted_reg;

    regfile_inst : entity work.spirit_regfile
        port map (
            clk       => clk,
            rd_en     => rf_rd_en,
            rd_addr_a => rf_rd_addr_a,
            rd_data_a => rf_rs1_data,
            rd_addr_b => rf_rd_addr_b,
            rd_data_b => rf_rs2_data,
            wr_en     => rf_wr_en_gated,
            wr_addr   => rf_wr_addr,
            wr_data   => rf_wr_data,
            dbg_addr  => dbg_gpr_addr,
            dbg_data  => dbg_gpr_data
        );

    -- Registered WB bypass: capture previous-cycle WB write
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                wb_en_d1 <= '0';
            elsif pipeline_stall = '0' then
                wb_en_d1   <= rf_wr_en_gated;
                wb_addr_d1 <= rf_wr_addr;
                wb_data_d1 <= rf_wr_data;
            end if;
        end if;
    end process;

    -- WB->ID bypass + x0 bypass (external to BRAM regfile)
    -- Priority: x0 > current WB > previous WB (d1) > BRAM data
    rf_rs1_final <= (others => '0') when rs1_d = 0
        else rf_wr_data when (rf_wr_en_gated = '1' and rf_wr_addr /= 0 and rf_wr_addr = rs1_d)
        else wb_data_d1 when (wb_en_d1 = '1' and wb_addr_d1 /= 0 and wb_addr_d1 = rs1_d)
        else rf_rs1_data;
    rf_rs2_final <= (others => '0') when rs2_d = 0
        else rf_wr_data when (rf_wr_en_gated = '1' and rf_wr_addr /= 0 and rf_wr_addr = rs2_d)
        else wb_data_d1 when (wb_en_d1 = '1' and wb_addr_d1 /= 0 and wb_addr_d1 = rs2_d)
        else rf_rs2_data;

    ---------------------------------------------------------------------------
    -- ID/EX Pipeline Register
    ---------------------------------------------------------------------------
    id_ex_reg_inst : entity work.spirit_id_ex_reg
        port map (
            clk              => clk,
            rst              => rst,
            stall            => pipeline_stall,
            flush            => id_ex_flush,
            in_pc            => if_id_pc,
            in_rs1_val       => rf_rs1_final,
            in_rs2_val       => rf_rs2_final,
            in_imm           => imm,
            in_rd            => rd_d,
            in_rs1_addr      => rs1_d,
            in_rs2_addr      => rs2_d,
            in_alu_op        => decode_alu_op,
            in_branch_op     => branch_op_d,
            in_reg_write     => reg_write_d,
            in_alu_src       => alu_src,
            in_is_jalr       => is_jalr_d,
            in_branch        => branch_d,
            in_jump          => jump_d,
            in_mem_read      => mem_read_d,
            in_mem_write     => mem_write_d,
            in_mem_size      => mem_size_d,
            in_mem_sign_ext  => mem_sign_ext_d,
            in_csr_op        => csr_op_d,
            in_csr_addr      => csr_addr_d,
            in_csr_imm       => csr_imm_d,
            in_csr_uimm      => csr_uimm_d,
            in_mret          => mret_d,
            in_wfi           => wfi_d,
            in_fence         => fence_d,
            in_fence_i       => fence_i_d,
            in_amo_op        => amo_op_d,
            in_exc           => id_exc_in,
            in_ecall         => ecall_d,
            in_ebreak        => ebreak_d,
            out_pc           => id_ex_pc,
            out_rs1_val      => id_ex_rs1_val,
            out_rs2_val      => id_ex_rs2_val,
            out_imm          => id_ex_imm,
            out_rd           => id_ex_rd,
            out_rs1_addr     => id_ex_rs1_addr,
            out_rs2_addr     => id_ex_rs2_addr,
            out_alu_op       => id_ex_alu_op,
            out_branch_op    => id_ex_branch_op,
            out_reg_write    => id_ex_reg_write,
            out_alu_src      => id_ex_alu_src,
            out_is_jalr      => id_ex_is_jalr,
            out_branch       => id_ex_branch,
            out_jump         => id_ex_jump,
            out_mem_read     => id_ex_mem_read,
            out_mem_write    => id_ex_mem_write,
            out_mem_size     => id_ex_mem_size,
            out_mem_sign_ext => id_ex_mem_sign_ext,
            out_csr_op       => id_ex_csr_op,
            out_csr_addr     => id_ex_csr_addr,
            out_csr_imm      => id_ex_csr_imm,
            out_csr_uimm     => id_ex_csr_uimm,
            out_mret         => id_ex_mret,
            out_wfi          => id_ex_wfi,
            out_fence        => id_ex_fence,
            out_fence_i      => id_ex_fence_i,
            out_amo_op       => id_ex_amo_op,
            out_exc          => id_ex_exc,
            out_ecall        => id_ex_ecall,
            out_ebreak       => id_ex_ebreak
        );

    ---------------------------------------------------------------------------
    -- Execute Stage
    ---------------------------------------------------------------------------
    execute_inst : entity work.spirit_execute
        port map (
            rs1_val           => id_ex_rs1_val,
            rs2_val           => id_ex_rs2_val,
            imm               => id_ex_imm,
            pc                => id_ex_pc,
            alu_op            => id_ex_alu_op,
            alu_src           => id_ex_alu_src,
            branch            => id_ex_branch,
            branch_op         => id_ex_branch_op,
            is_jalr           => id_ex_is_jalr,
            csr_rdata         => csr_rdata,
            rs1_addr          => id_ex_rs1_addr,
            rs2_addr          => id_ex_rs2_addr,
            ex_mem_alu_result => ex_mem_alu_result,
            ex_mem_rd         => ex_mem_rd,
            ex_mem_reg_write  => ex_mem_reg_write,
            mem_wb_result     => rf_wr_data,
            mem_wb_rd         => mem_wb_rd,
            mem_wb_reg_write  => mem_wb_reg_write,
            alu_result        => alu_result,
            branch_target     => branch_target,
            branch_taken      => branch_taken,
            rs2_fwd           => rs2_forwarded,
            csr_wdata         => csr_wdata_from_ex,
            jalr_misalign     => jalr_misalign
        );

    ---------------------------------------------------------------------------
    -- Multiply Unit
    ---------------------------------------------------------------------------
    mul_is_mul <= '1' when (id_ex_alu_op = ALU_MUL or id_ex_alu_op = ALU_MULH
                            or id_ex_alu_op = ALU_MULHSU or id_ex_alu_op = ALU_MULHU
                            or id_ex_alu_op = ALU_MULW)
                  else '0';
    mul_start <= mul_is_mul and not halted_reg and not wfi_stall and not dbus_stall
                 and not amo_stall;

    mul_inst : entity work.spirit_mul
        port map (
            clk    => clk,
            rst    => rst,
            start  => mul_start,
            op     => id_ex_alu_op,
            a      => id_ex_rs1_val,
            b      => id_ex_rs2_val,
            result => mul_result,
            busy   => mul_stall
        );

    ---------------------------------------------------------------------------
    -- Division Unit
    ---------------------------------------------------------------------------
    div_is_div <= '1' when (id_ex_alu_op = ALU_DIV or id_ex_alu_op = ALU_DIVU
                            or id_ex_alu_op = ALU_REM or id_ex_alu_op = ALU_REMU
                            or id_ex_alu_op = ALU_DIVW or id_ex_alu_op = ALU_DIVUW
                            or id_ex_alu_op = ALU_REMW or id_ex_alu_op = ALU_REMUW)
                  else '0';
    div_start <= div_is_div and not halted_reg and not wfi_stall
                 and not dbus_stall and not mul_stall and not amo_stall;

    div_inst : entity work.spirit_div
        port map (
            clk    => clk,
            rst    => rst,
            start  => div_start,
            op     => id_ex_alu_op,
            a      => id_ex_rs1_val,
            b      => id_ex_rs2_val,
            result => div_result,
            busy   => div_stall
        );

    -- Result mux: MUL, DIV, CSR, or ALU result into EX/MEM
    alu_result_final <= mul_result when mul_is_mul = '1'
                        else div_result when div_is_div = '1'
                        else csr_rdata when id_ex_csr_op /= "000"
                        else alu_result;

    -- Branch/JAL target misalignment (without C extension, bit[1] must be 0)
    branch_misalign <= '1' when id_ex_branch = '1' and branch_taken = '1'
                            and branch_target(1) = '1'
                       else '0';
    jal_misalign <= '1' when id_ex_jump = '1' and id_ex_is_jalr = '0'
                         and branch_target(1) = '1'
                    else '0';

    -- Combine EX exception: misalign overrides if no prior exception
    ex_exc_combined <= EXC_INST_MISALIGN when (jalr_misalign = '1'
                                               or branch_misalign = '1'
                                               or jal_misalign = '1')
                                              and id_ex_exc = EXC_NONE
                       else id_ex_exc;

    -- Next PC for interrupt mepc: branch target if redirect, else PC+4
    ex_next_pc <= branch_target when ((id_ex_branch = '1' and branch_taken = '1'
                                        and branch_misalign = '0')
                                       or (id_ex_jump = '1'
                                           and jalr_misalign = '0'
                                           and jal_misalign = '0'))
                  else std_logic_vector(unsigned(id_ex_pc) + 4);

    ---------------------------------------------------------------------------
    -- EX/MEM Pipeline Register
    ---------------------------------------------------------------------------
    ex_mem_reg_inst : entity work.spirit_ex_mem_reg
        port map (
            clk              => clk,
            rst              => rst,
            stall            => pipeline_stall,
            flush            => ex_mem_flush,
            in_pc            => id_ex_pc,
            in_alu_result    => alu_result_final,
            in_branch_target => branch_target,
            in_rs2_val       => rs2_forwarded,
            in_rd            => id_ex_rd,
            in_reg_write     => id_ex_reg_write,
            in_mem_read      => id_ex_mem_read,
            in_mem_write     => id_ex_mem_write,
            in_mem_size      => id_ex_mem_size,
            in_mem_sign_ext  => id_ex_mem_sign_ext,
            in_amo_op        => id_ex_amo_op,
            in_next_pc       => ex_next_pc,
            in_exc           => ex_exc_combined,
            out_pc            => ex_mem_pc,
            out_alu_result    => ex_mem_alu_result,
            out_branch_target => ex_mem_branch_target,
            out_rs2_val       => ex_mem_rs2_val,
            out_rd            => ex_mem_rd,
            out_reg_write     => ex_mem_reg_write,
            out_mem_read      => ex_mem_mem_read,
            out_mem_write     => ex_mem_mem_write,
            out_mem_size      => ex_mem_mem_size,
            out_mem_sign_ext  => ex_mem_mem_sign_ext,
            out_amo_op        => ex_mem_amo_op,
            out_next_pc       => ex_mem_next_pc,
            out_exc           => ex_mem_exc
        );

    ---------------------------------------------------------------------------
    -- Memory Stage
    ---------------------------------------------------------------------------
    memory_inst : entity work.spirit_memory
        port map (
            alu_result   => ex_mem_alu_result,
            rs2_val      => ex_mem_rs2_val,
            mem_read     => ex_mem_mem_read,
            mem_write    => ex_mem_mem_write,
            mem_size     => ex_mem_mem_size,
            mem_sign_ext => ex_mem_mem_sign_ext,
            amo_op       => ex_mem_amo_op,
            dbus_addr    => mem_dbus_addr,
            dbus_wdata   => mem_dbus_wdata,
            dbus_rdata   => dbus_rdata,
            dbus_we      => mem_dbus_we,
            dbus_re      => mem_dbus_re,
            dbus_be      => mem_dbus_be,
            dbus_error   => dbus_fault,
            exc_in       => ex_mem_exc,
            exc_out      => mem_exc_out,
            mem_data_out => mem_data_out
        );

    ---------------------------------------------------------------------------
    -- Data bus request logic (normal path, non-AMO)
    ---------------------------------------------------------------------------
    dbus_req <= (ex_mem_mem_read or ex_mem_mem_write)
                when amo_state = AMO_IDLE and ex_mem_exc = EXC_NONE
                else '0';

    ---------------------------------------------------------------------------
    -- MEM/WB Pipeline Register
    ---------------------------------------------------------------------------
    mem_wb_reg_inst : entity work.spirit_mem_wb_reg
        port map (
            clk              => clk,
            rst              => rst,
            stall            => pipeline_stall,
            flush            => ex_mem_flush,
            in_pc            => ex_mem_pc,
            in_alu_result    => ex_mem_alu_result,
            in_branch_target => ex_mem_branch_target,
            in_mem_data      => mem_data_out,
            in_rd            => ex_mem_rd,
            in_reg_write     => ex_mem_reg_write,
            in_mem_read      => ex_mem_mem_read,
            in_next_pc       => ex_mem_next_pc,
            in_exc           => mem_exc_out,
            out_pc            => mem_wb_pc,
            out_alu_result    => mem_wb_alu_result,
            out_branch_target => mem_wb_branch_target,
            out_mem_data      => mem_wb_mem_data,
            out_rd            => mem_wb_rd,
            out_reg_write     => mem_wb_reg_write,
            out_mem_read      => mem_wb_mem_read,
            out_next_pc       => mem_wb_next_pc,
            out_exc           => mem_wb_exc
        );

    ---------------------------------------------------------------------------
    -- Writeback Stage
    ---------------------------------------------------------------------------
    writeback_inst : entity work.spirit_writeback
        port map (
            alu_result => mem_wb_alu_result,
            mem_data   => mem_wb_mem_data,
            mem_read   => mem_wb_mem_read,
            result     => wb_result
        );

    -- AMO result override: SC writes rd=0 (success) or rd=1 (fail)
    -- AMO RMW writes the loaded value to rd
    rf_wr_data <= amo_result when amo_active = '1' else wb_result;
    rf_wr_en   <= mem_wb_reg_write;
    rf_wr_addr <= mem_wb_rd;

    ---------------------------------------------------------------------------
    -- CSR Module
    ---------------------------------------------------------------------------
    -- CSR write enable: any CSR operation in EX stage, gated by stall
    -- CSRRS/CSRRC with rs1=x0 (or uimm=0 for I-variants) are read-only per spec
    csr_we <= '1' when id_ex_csr_op /= "000" and pipeline_stall = '0'
                        and not ((id_ex_csr_op = RV_FUNCT3_CSRRS
                                  or id_ex_csr_op = RV_FUNCT3_CSRRC)
                                 and id_ex_rs1_addr = 0)
                        and not ((id_ex_csr_op = RV_FUNCT3_CSRRSI
                                  or id_ex_csr_op = RV_FUNCT3_CSRRCI)
                                 and id_ex_csr_uimm = "00000")
              else '0';

    -- CSR write data mux: rs1 for register variants, zero-extended uimm for immediate
    csr_wdata_mux <= std_logic_vector(resize(unsigned(id_ex_csr_uimm), 64))
                     when id_ex_csr_imm = '1'
                     else csr_wdata_from_ex;

    csr_inst : entity work.spirit_csr
        generic map (G_HART_ID => G_HART_ID)
        port map (
            clk               => clk,
            rst               => rst,
            csr_addr          => id_ex_csr_addr,
            csr_op            => id_ex_csr_op,
            csr_wdata         => csr_wdata_mux,
            csr_rdata         => csr_rdata,
            csr_we            => csr_we,
            trap_entry        => trap_entry,
            trap_is_interrupt => trap_is_interrupt,
            trap_cause        => trap_cause,
            trap_pc           => trap_pc,
            trap_val          => trap_value,
            mret_exec         => mret_exec,
            mepc_out          => mret_pc,
            mtvec_out         => trap_vec_out,
            interrupt_pending => interrupt_pending,
            interrupt_cause   => interrupt_cause,
            wfi_wake          => wfi_wake,
            mtip_in           => mtip_in,
            meip_in           => meip_in,
            msip_in           => msip_in,
            sim_halt          => sim_halt,
            instr_retire      => instr_commit
        );

    ---------------------------------------------------------------------------
    -- Memory Interface (I/D arbiter -> AXI4)
    ---------------------------------------------------------------------------
    -- Mux between normal data bus and AMO data bus
    mif_d_addr  <= amo_dbus_addr  when amo_state /= AMO_IDLE else mem_dbus_addr;
    mif_d_wdata <= amo_dbus_wdata when amo_state /= AMO_IDLE else mem_dbus_wdata;
    mif_d_wstrb <= amo_dbus_wstrb when amo_state /= AMO_IDLE else mem_dbus_be;
    mif_d_req   <= (amo_dbus_req and not dbus_valid) when amo_state /= AMO_IDLE
                    else dbus_req and not dbus_valid;
    -- AMO initial pass: suppress write (read first, write via FSM)
    mif_d_write <= amo_dbus_write when amo_state /= AMO_IDLE
                   else '0' when ex_mem_amo_op /= AMO_NONE
                   else mem_dbus_we;
    mif_d_size  <= amo_dbus_size  when amo_state /= AMO_IDLE else ex_mem_mem_size;

    mem_cached_inst : entity work.spirit_mem_cached
        port map (
            clk           => clk,
            rst           => rst,
            i_addr        => ibus_addr,
            i_req         => ibus_req,
            i_ack         => ibus_ack,
            i_data        => ibus_rdata,
            i_valid       => ibus_valid,
            i_fault       => ibus_fault,
            d_addr        => mif_d_addr,
            d_wdata       => mif_d_wdata,
            d_wstrb       => mif_d_wstrb,
            d_req         => mif_d_req,
            d_write       => mif_d_write,
            d_size        => mif_d_size,
            d_rdata       => dbus_rdata,
            d_valid       => dbus_valid,
            d_fault       => dbus_fault,
            d_amo_lock    => amo_lock,
            bus_lock_hold => bus_lock_hold,
            icache_inv    => id_ex_fence_i,
            dcache_inv    => id_ex_fence,
            axi_m2s       => axi_m2s,
            axi_s2m       => axi_s2m
        );

    ---------------------------------------------------------------------------
    -- Pipeline fill counter (5 cycles after reset)
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                reset_count    <= "101";
                pipeline_valid <= '0';
            elsif reset_count /= "000" then
                reset_count    <= reset_count - 1;
                pipeline_valid <= '0';
            else
                pipeline_valid <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Instruction fetch pending tracker + data valid latch
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                ifetch_pending    <= '0';
                ifetch_data_valid <= '0';
            elsif flush = '1' then
                -- Control-flow redirect: discard any pending/ready fetch
                ifetch_pending    <= '0';
                ifetch_data_valid <= '0';
            elsif pipeline_stall = '0' then
                -- Pipeline advances: consume the ready data
                ifetch_data_valid <= '0';
                -- Clear pending if response arrives this same cycle
                if ibus_valid = '1' or ibus_fault = '1' then
                    ifetch_pending <= '0';
                end if;
                -- Only mark pending when mem_iface actually accepted
                if ibus_ack = '1' then
                    ifetch_pending <= '1';
                end if;
            elsif ibus_valid = '1' or ibus_fault = '1' then
                -- Fetch completed during back-end stall: latch data-ready
                ifetch_pending    <= '0';
                ifetch_data_valid <= '1';
            elsif ibus_ack = '1' then
                ifetch_pending <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Per-stage validity tracking
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                if_id_valid  <= '0';
                id_ex_valid  <= '0';
                ex_mem_valid <= '0';
                mem_wb_valid <= '0';
            elsif pipeline_stall = '0' then
                if_id_valid  <= pipeline_valid and not flush
                                and not ifetch_stall;
                id_ex_valid  <= if_id_valid and not id_ex_flush;
                ex_mem_valid <= id_ex_valid and not ex_mem_flush;
                mem_wb_valid <= ex_mem_valid and not ex_mem_flush;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Trap detection
    -- WFI wake: delay interrupt trap by 1 cycle so WFI advances to mem_wb.
    -- Without the wfi_active gate, the interrupt fires on the pre-WFI
    -- instruction frozen in mem_wb, setting mepc = pre_wfi_pc + 4 = WFI_pc.
    -- After mret, WFI re-executes with timer cleared → hangs forever.
    -- With the gate, the pipeline advances first: WFI enters mem_wb,
    -- interrupt fires with mepc = wfi_pc + 4 (correct resume point).
    ---------------------------------------------------------------------------
    trap_entry <= '1' when (pipeline_valid = '1' and pipeline_stall = '0'
                            and mret_pending = '0' and mem_wb_valid = '1'
                            and (mem_wb_exc /= EXC_NONE
                                 or (interrupt_pending = '1'
                                     and wfi_active = '0')))
                  else '0';

    -- Exceptions: mepc = faulting instruction PC (re-execute after handler)
    -- Interrupts: mepc = next_pc (accounts for taken branches/jumps)
    trap_pc <= mem_wb_pc when mem_wb_exc /= EXC_NONE
               else mem_wb_next_pc;
    trap_cause <= mem_wb_exc when mem_wb_exc /= EXC_NONE else interrupt_cause;
    trap_value <= mem_wb_branch_target when mem_wb_exc = EXC_INST_MISALIGN
                  else mem_wb_alu_result when (mem_wb_exc = EXC_LOAD_MISALIGN
                                               or mem_wb_exc = EXC_STORE_MISALIGN
                                               or mem_wb_exc = EXC_LOAD_ACCESS_FAULT
                                               or mem_wb_exc = EXC_STORE_ACCESS_FAULT)
                  else (others => '0');
    trap_is_interrupt <= '1' when (pipeline_valid = '1' and mem_wb_exc = EXC_NONE
                                   and interrupt_pending = '1' and mem_wb_valid = '1'
                                   and pipeline_stall = '0'
                                   and wfi_active = '0')
                         else '0';

    -- trap_pending: squash younger instructions for 1 cycle after trap
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                trap_pending <= '0';
            else
                trap_pending <= trap_entry;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- WFI: stall pipeline until interrupt pending
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                wfi_active <= '0';
            elsif wfi_active = '1' then
                if wfi_wake = '1' then
                    wfi_active <= '0';
                end if;
            elsif id_ex_wfi = '1' and pipeline_stall = '0' then
                wfi_active <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- MRET execution
    ---------------------------------------------------------------------------
    mret_exec <= id_ex_mret and not trap_pending and not trap_entry and not pipeline_stall;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                mret_pending <= '0';
            else
                mret_pending <= mret_exec;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- PC control (priority: trap > mret > branch/jump)
    -- JAL and JALR both resolved at EX stage
    ---------------------------------------------------------------------------
    pc_src <= trap_entry or mret_exec
              or (id_ex_branch and branch_taken and not branch_misalign)
              or (id_ex_jump and not jalr_misalign and not jal_misalign);

    -- Vectored mtvec: mode[0]=1 → interrupts go to BASE + 4*cause
    -- mode[0]=0 or exceptions → BASE (mtvec[63:2] << 2)
    process(all)
        variable base : unsigned(63 downto 0);
        variable offset : unsigned(63 downto 0);
    begin
        base := unsigned(trap_vec_out(63 downto 2)) & "00";
        offset := resize(unsigned(trap_cause) & "00", 64);
        if trap_vec_out(0) = '1' and trap_is_interrupt = '1' then
            trap_target <= std_logic_vector(base + offset);
        else
            trap_target <= std_logic_vector(base);
        end if;
    end process;

    pc_target <= trap_target when trap_entry = '1'
                 else mret_pc when mret_exec = '1'
                 else branch_target;

    -- flush: kills IF/ID
    flush <= trap_entry or mret_exec or id_ex_fence_i
             or (id_ex_branch and branch_taken and not branch_misalign)
             or (id_ex_jump and not jalr_misalign and not jal_misalign);

    -- ID/EX flush: hazard bubble + trap/mret + branch/jump from EX + FENCE.I
    id_ex_flush <= hazard_stall or trap_entry or mret_exec or id_ex_fence_i
                   or (((id_ex_branch and branch_taken and not branch_misalign)
                        or (id_ex_jump and not jalr_misalign and not jal_misalign))
                       and not pipeline_stall);

    -- EX/MEM flush: only trap/mret
    ex_mem_flush <= trap_entry or mret_exec;

    ---------------------------------------------------------------------------
    -- Halt mechanism: 3-cycle delay to drain pipeline
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                halted_reg <= '0';
                halt_delay <= "000";
            elsif halted_reg = '0' then
                if pipeline_stall = '0' then
                    halt_delay <= halt_delay(1 downto 0) & sim_halt;
                end if;
                if halt_delay(2) = '1' and pipeline_stall = '0' then
                    halted_reg <= '1';
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- AMO FSM
    ---------------------------------------------------------------------------
    -- SC success: reservation valid and address matches, no concurrent foreign write
    sc_success <= '1' when lr_valid = '1'
                           and lr_addr = ex_mem_alu_result
                           and not (ext_inv_valid = '1'
                                    and ext_inv_addr(63 downto 4) = lr_addr(63 downto 4))
                  else '0';

    -- AMO stall: stall pipeline while AMO is in progress
    amo_stall <= '1' when amo_state /= AMO_IDLE else '0';
    amo_active <= amo_active_r;
    amo_lock <= '1' when amo_state /= AMO_IDLE else '0';

    -- AMO computation: combine loaded value with captured rs2
    -- Uses amo_op_r, amo_rs2_r, amo_dbus_size (all captured in IDLE)
    -- because ex_mem_* is stale after pipeline advance
    process(all)
        variable a_s : signed(63 downto 0);
        variable b_s : signed(63 downto 0);
        variable a_u : unsigned(63 downto 0);
        variable b_u : unsigned(63 downto 0);
        variable a32_s : signed(31 downto 0);
        variable b32_s : signed(31 downto 0);
        variable a32_u : unsigned(31 downto 0);
        variable b32_u : unsigned(31 downto 0);
        variable is_word : boolean;
    begin
        a_s := signed(amo_rd_data);
        b_s := signed(amo_rs2_r);
        a_u := unsigned(amo_rd_data);
        b_u := unsigned(amo_rs2_r);
        a32_s := signed(amo_rd_data(31 downto 0));
        b32_s := signed(amo_rs2_r(31 downto 0));
        a32_u := unsigned(amo_rd_data(31 downto 0));
        b32_u := unsigned(amo_rs2_r(31 downto 0));
        is_word := (amo_dbus_size(1 downto 0) = "10");

        amo_wr_data <= (others => '0');

        case amo_op_r is
            when AMO_SWAP =>
                amo_wr_data <= amo_rs2_r;
            when AMO_ADD =>
                if is_word then
                    amo_wr_data <= std_logic_vector(resize(signed(std_logic_vector(a32_s + b32_s)), 64));
                else
                    amo_wr_data <= std_logic_vector(a_s + b_s);
                end if;
            when AMO_AND =>
                amo_wr_data <= amo_rd_data and amo_rs2_r;
            when AMO_OR =>
                amo_wr_data <= amo_rd_data or amo_rs2_r;
            when AMO_XOR =>
                amo_wr_data <= amo_rd_data xor amo_rs2_r;
            when AMO_MIN =>
                if is_word then
                    if a32_s < b32_s then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                else
                    if a_s < b_s then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                end if;
            when AMO_MAX =>
                if is_word then
                    if a32_s > b32_s then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                else
                    if a_s > b_s then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                end if;
            when AMO_MINU =>
                if is_word then
                    if a32_u < b32_u then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                else
                    if a_u < b_u then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                end if;
            when AMO_MAXU =>
                if is_word then
                    if a32_u > b32_u then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                else
                    if a_u > b_u then amo_wr_data <= amo_rd_data;
                    else amo_wr_data <= amo_rs2_r; end if;
                end if;
            when others =>
                amo_wr_data <= (others => '0');
        end case;
    end process;

    -- AMO result for rd: SC status override (0=success, 1=failure)
    -- RMW AMOs use normal WB path (mem_read='1', sign-extended by memory.vhd)
    amo_result <= amo_result_r when amo_active_r = '1' else wb_result;

    -- AMO FSM registered process
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                amo_state     <= AMO_IDLE;
                amo_rd_data   <= (others => '0');
                lr_valid      <= '0';
                lr_addr       <= (others => '0');
                amo_dbus_addr  <= (others => '0');
                amo_dbus_wdata <= (others => '0');
                amo_dbus_wstrb <= (others => '0');
                amo_dbus_req   <= '0';
                amo_dbus_write <= '0';
                amo_dbus_size  <= (others => '0');
                amo_result_r   <= (others => '0');
                amo_active_r   <= '0';
                amo_rs2_r      <= (others => '0');
                amo_op_r       <= AMO_NONE;
            else
                -- Default: deassert request
                amo_dbus_req <= '0';

                -- Clear AMO result override after pipeline consumes it
                if pipeline_stall = '0' then
                    amo_active_r <= '0';
                end if;

                -- Clear reservation on trap or store
                if trap_entry = '1' then
                    lr_valid <= '0';
                end if;

                -- External invalidation: foreign write to reserved 16-byte block
                -- AXI awaddr is 16-byte aligned (align16), so compare at
                -- 16-byte granularity to avoid missing upper-half addresses
                if ext_inv_valid = '1' and
                   ext_inv_addr(63 downto 4) = lr_addr(63 downto 4) then
                    lr_valid <= '0';
                end if;

                case amo_state is
                    when AMO_IDLE =>
                        if ex_mem_amo_op /= AMO_NONE and ex_mem_exc = EXC_NONE
                           and pipeline_stall = '0' then
                            case ex_mem_amo_op is
                                when AMO_LR =>
                                    -- LR: normal load path handles data; set reservation
                                    lr_valid <= '1';
                                    lr_addr  <= ex_mem_alu_result;

                                when AMO_SC =>
                                    -- SC: check reservation, rd = 0 (success) or 1 (failure)
                                    lr_valid <= '0';
                                    if sc_success = '1' then
                                        -- Issue store via AMO bus path
                                        amo_dbus_addr  <= ex_mem_alu_result;
                                        amo_dbus_wdata <= mem_dbus_wdata;
                                        amo_dbus_wstrb <= mem_dbus_be;
                                        amo_dbus_req   <= '1';
                                        amo_dbus_write <= '1';
                                        amo_dbus_size  <= ex_mem_mem_size;
                                        amo_result_r   <= (others => '0');  -- rd = 0
                                        amo_active_r   <= '1';
                                        amo_state <= AMO_WRITE_WAIT;
                                    else
                                        -- SC failure: rd = 1, no bus write
                                        amo_result_r <= (0 => '1', others => '0');
                                        amo_active_r <= '1';
                                    end if;

                                when others =>
                                    -- RMW AMO: read via normal dbus path (mem_read='1')
                                    -- Capture rs2, size, and op (ex_mem_* stale after pipeline advance)
                                    amo_dbus_addr  <= ex_mem_alu_result;
                                    amo_dbus_size  <= ex_mem_mem_size;
                                    amo_rs2_r      <= ex_mem_rs2_val;
                                    amo_op_r       <= ex_mem_amo_op;
                                    lr_valid <= '0';  -- AMO clears reservation
                                    -- dbus_stall released (dbus_valid='1'), so read data ready
                                    amo_rd_data <= dbus_rdata;
                                    amo_state <= AMO_WRITE_ISSUE;
                            end case;
                        end if;

                    when AMO_READ_WAIT =>
                        -- Safety fallback: shouldn't normally reach here with current stall logic
                        if dbus_valid = '1' then
                            amo_rd_data <= dbus_rdata;
                            amo_state <= AMO_WRITE_ISSUE;
                        elsif dbus_fault = '1' then
                            amo_state <= AMO_IDLE;
                        end if;

                    when AMO_WRITE_ISSUE =>
                        -- amo_wr_data is stable (amo_rd_data and amo_rs2_r registered)
                        -- Compute byte enables from captured address/size (not stale ex_mem_*)
                        if amo_dbus_size(1 downto 0) = "11" then
                            -- Doubleword
                            amo_dbus_wdata <= amo_wr_data;
                            amo_dbus_wstrb <= x"FF";
                        else
                            -- Word: replicate lower 32 bits for lane placement
                            amo_dbus_wdata <= amo_wr_data(31 downto 0) & amo_wr_data(31 downto 0);
                            if amo_dbus_addr(2) = '1' then
                                amo_dbus_wstrb <= x"F0";
                            else
                                amo_dbus_wstrb <= x"0F";
                            end if;
                        end if;
                        amo_dbus_req   <= '1';
                        amo_dbus_write <= '1';
                        amo_state <= AMO_WRITE_WAIT;

                    when AMO_WRITE_WAIT =>
                        -- Hold write request until mem_iface accepts it.
                        -- Without this, the single-cycle amo_dbus_req pulse
                        -- can be lost when mem_iface is busy with a fetch
                        -- (e.g. SPI flash XIP ~100 cycles per instruction).
                        amo_dbus_req   <= '1';
                        amo_dbus_write <= '1';
                        if dbus_valid = '1' or dbus_fault = '1' then
                            amo_state <= AMO_IDLE;
                        end if;

                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Debug outputs
    ---------------------------------------------------------------------------
    pc_out <= if_id_pc;
    halted <= halted_reg;

    -- synthesis translate_off
    process(clk)
    begin
        if rising_edge(clk) then
            if trap_entry = '1' then
                report "TRAP: exc=" & to_hstring(mem_wb_exc)
                    & " int=" & std_logic'image(trap_is_interrupt)
                    & " cause=" & to_hstring("0000" & trap_cause)
                    & " pc=" & to_hstring(trap_pc)
                    severity note;
            end if;
            if mret_exec = '1' then
                report "MRET: mepc=" & to_hstring(mret_pc)
                    severity note;
            end if;
        end if;
    end process;
    -- synthesis translate_on

end architecture rtl;
