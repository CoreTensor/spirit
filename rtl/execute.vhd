-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Execute Stage (Combinational)
-- VHDL-2008
-- Forwarding mux, branch evaluation, JALR misalignment check
-- Instantiates spirit_alu internally

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_execute is
    port (
        -- Operands from ID/EX register
        rs1_val    : in  word_t;
        rs2_val    : in  word_t;
        imm        : in  word_t;
        pc         : in  word_t;

        -- ALU control
        alu_op     : in  alu_op_t;
        alu_src    : in  std_logic;  -- '0'=rs2, '1'=imm

        -- Branch control
        branch     : in  std_logic;
        branch_op  : in  std_logic_vector(2 downto 0);
        is_jalr    : in  std_logic;

        -- CSR read data (for CSR write-back path)
        csr_rdata  : in  word_t;

        -- Source register addresses (for forwarding match)
        rs1_addr   : in  reg_addr_t;
        rs2_addr   : in  reg_addr_t;

        -- EX/MEM forwarding inputs
        ex_mem_alu_result : in  word_t;
        ex_mem_rd         : in  reg_addr_t;
        ex_mem_reg_write  : in  std_logic;

        -- MEM/WB forwarding inputs
        mem_wb_result     : in  word_t;
        mem_wb_rd         : in  reg_addr_t;
        mem_wb_reg_write  : in  std_logic;

        -- Outputs
        alu_result    : out word_t;
        branch_target : out word_t;
        branch_taken  : out std_logic;
        rs2_fwd       : out word_t;   -- forwarded rs2 for store data
        csr_wdata     : out word_t;   -- CSR write value (rs1 or uimm)
        jalr_misalign : out std_logic
    );
end entity spirit_execute;

architecture rtl of spirit_execute is

    signal fwd_rs1 : word_t;
    signal fwd_rs2 : word_t;
    signal alu_a   : word_t;
    signal alu_b   : word_t;
    signal alu_out : word_t;

begin

    -- Forwarding mux: EX/MEM > MEM/WB > register file value
    process(all)
    begin
        -- RS1 forwarding
        if ex_mem_reg_write = '1'
           and std_logic_vector(ex_mem_rd) /= REG_ZERO
           and ex_mem_rd = rs1_addr then
            fwd_rs1 <= ex_mem_alu_result;
        elsif mem_wb_reg_write = '1'
              and std_logic_vector(mem_wb_rd) /= REG_ZERO
              and mem_wb_rd = rs1_addr then
            fwd_rs1 <= mem_wb_result;
        else
            fwd_rs1 <= rs1_val;
        end if;

        -- RS2 forwarding
        if ex_mem_reg_write = '1'
           and std_logic_vector(ex_mem_rd) /= REG_ZERO
           and ex_mem_rd = rs2_addr then
            fwd_rs2 <= ex_mem_alu_result;
        elsif mem_wb_reg_write = '1'
              and std_logic_vector(mem_wb_rd) /= REG_ZERO
              and mem_wb_rd = rs2_addr then
            fwd_rs2 <= mem_wb_result;
        else
            fwd_rs2 <= rs2_val;
        end if;
    end process;

    -- ALU input mux
    alu_a <= fwd_rs1;
    alu_b <= imm when alu_src = '1' else fwd_rs2;

    -- ALU instance
    u_alu : entity work.spirit_alu
        port map (
            op     => alu_op,
            a      => alu_a,
            b      => alu_b,
            pc     => pc,
            result => alu_out
        );

    alu_result <= alu_out;

    -- Forwarded rs2 for store data path
    rs2_fwd <= fwd_rs2;

    -- CSR write data: forwarded rs1
    csr_wdata <= fwd_rs1;

    -- Branch target: PC + imm (for branches and JAL), or rs1 + imm (for JALR)
    process(all)
        variable target_v : unsigned(63 downto 0);
    begin
        if is_jalr = '1' then
            target_v := unsigned(fwd_rs1) + unsigned(imm);
            target_v(0) := '0';  -- clear bit 0 per spec
        else
            target_v := unsigned(pc) + unsigned(imm);
        end if;
        branch_target <= std_logic_vector(target_v);
    end process;

    -- JALR misalignment: target bit[1] after clearing bit[0]
    -- (bit[0] is always cleared by JALR, so only bit[1] matters)
    process(all)
        variable target_v : unsigned(63 downto 0);
    begin
        jalr_misalign <= '0';
        if is_jalr = '1' then
            target_v := unsigned(fwd_rs1) + unsigned(imm);
            target_v(0) := '0';
            if target_v(1) = '1' then
                jalr_misalign <= '1';
            end if;
        end if;
    end process;

    -- Branch evaluation
    process(all)
        variable rs1_s : signed(63 downto 0);
        variable rs2_s : signed(63 downto 0);
        variable rs1_u : unsigned(63 downto 0);
        variable rs2_u : unsigned(63 downto 0);
        variable taken : std_logic;
    begin
        taken := '0';
        rs1_s := signed(fwd_rs1);
        rs2_s := signed(fwd_rs2);
        rs1_u := unsigned(fwd_rs1);
        rs2_u := unsigned(fwd_rs2);

        if branch = '1' then
            case branch_op is
                when RV_FUNCT3_BEQ =>
                    if fwd_rs1 = fwd_rs2 then taken := '1'; end if;
                when RV_FUNCT3_BNE =>
                    if fwd_rs1 /= fwd_rs2 then taken := '1'; end if;
                when RV_FUNCT3_BLT =>
                    if rs1_s < rs2_s then taken := '1'; end if;
                when RV_FUNCT3_BGE =>
                    if rs1_s >= rs2_s then taken := '1'; end if;
                when RV_FUNCT3_BLTU =>
                    if rs1_u < rs2_u then taken := '1'; end if;
                when RV_FUNCT3_BGEU =>
                    if rs1_u >= rs2_u then taken := '1'; end if;
                when others =>
                    null;
            end case;
        end if;

        branch_taken <= taken;
    end process;

end architecture rtl;
