-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT ID/EX Pipeline Register
-- VHDL-2008
-- Priority: rst > flush > stall > normal

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_id_ex_reg is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        flush : in  std_logic;
        stall : in  std_logic;

        -- Inputs
        in_pc           : in  word_t;
        in_rs1_val      : in  word_t;
        in_rs2_val      : in  word_t;
        in_imm          : in  word_t;
        in_rd           : in  reg_addr_t;
        in_rs1_addr     : in  reg_addr_t;
        in_rs2_addr     : in  reg_addr_t;
        in_alu_op       : in  alu_op_t;
        in_branch_op    : in  std_logic_vector(2 downto 0);
        in_reg_write    : in  std_logic;
        in_alu_src      : in  std_logic;
        in_is_jalr      : in  std_logic;
        in_branch       : in  std_logic;
        in_jump         : in  std_logic;
        in_mem_read     : in  std_logic;
        in_mem_write    : in  std_logic;
        in_mem_size     : in  std_logic_vector(2 downto 0);
        in_mem_sign_ext : in  std_logic;
        in_csr_op       : in  std_logic_vector(2 downto 0);
        in_csr_addr     : in  csr_addr_t;
        in_csr_imm      : in  std_logic;
        in_csr_uimm     : in  std_logic_vector(4 downto 0);
        in_mret         : in  std_logic;
        in_wfi          : in  std_logic;
        in_fence        : in  std_logic;
        in_fence_i      : in  std_logic;
        in_amo_op       : in  amo_op_t;
        in_exc          : in  exc_code_t;
        in_ecall        : in  std_logic;
        in_ebreak       : in  std_logic;

        -- Outputs
        out_pc           : out word_t;
        out_rs1_val      : out word_t;
        out_rs2_val      : out word_t;
        out_imm          : out word_t;
        out_rd           : out reg_addr_t;
        out_rs1_addr     : out reg_addr_t;
        out_rs2_addr     : out reg_addr_t;
        out_alu_op       : out alu_op_t;
        out_branch_op    : out std_logic_vector(2 downto 0);
        out_reg_write    : out std_logic;
        out_alu_src      : out std_logic;
        out_is_jalr      : out std_logic;
        out_branch       : out std_logic;
        out_jump         : out std_logic;
        out_mem_read     : out std_logic;
        out_mem_write    : out std_logic;
        out_mem_size     : out std_logic_vector(2 downto 0);
        out_mem_sign_ext : out std_logic;
        out_csr_op       : out std_logic_vector(2 downto 0);
        out_csr_addr     : out csr_addr_t;
        out_csr_imm      : out std_logic;
        out_csr_uimm     : out std_logic_vector(4 downto 0);
        out_mret         : out std_logic;
        out_wfi          : out std_logic;
        out_fence        : out std_logic;
        out_fence_i      : out std_logic;
        out_amo_op       : out amo_op_t;
        out_exc          : out exc_code_t;
        out_ecall        : out std_logic;
        out_ebreak       : out std_logic
    );
end entity spirit_id_ex_reg;

architecture rtl of spirit_id_ex_reg is
begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or flush = '1' then
                out_pc           <= (others => '0');
                out_rs1_val      <= (others => '0');
                out_rs2_val      <= (others => '0');
                out_imm          <= (others => '0');
                out_rd           <= (others => '0');
                out_rs1_addr     <= (others => '0');
                out_rs2_addr     <= (others => '0');
                out_alu_op       <= ALU_NOP;
                out_branch_op    <= (others => '0');
                out_reg_write    <= '0';
                out_alu_src      <= '0';
                out_is_jalr      <= '0';
                out_branch       <= '0';
                out_jump         <= '0';
                out_mem_read     <= '0';
                out_mem_write    <= '0';
                out_mem_size     <= (others => '0');
                out_mem_sign_ext <= '0';
                out_csr_op       <= (others => '0');
                out_csr_addr     <= (others => '0');
                out_csr_imm      <= '0';
                out_csr_uimm     <= (others => '0');
                out_mret         <= '0';
                out_wfi          <= '0';
                out_fence        <= '0';
                out_fence_i      <= '0';
                out_amo_op       <= AMO_NONE;
                out_exc          <= EXC_NONE;
                out_ecall        <= '0';
                out_ebreak       <= '0';
            elsif stall = '0' then
                out_pc           <= in_pc;
                out_rs1_val      <= in_rs1_val;
                out_rs2_val      <= in_rs2_val;
                out_imm          <= in_imm;
                out_rd           <= in_rd;
                out_rs1_addr     <= in_rs1_addr;
                out_rs2_addr     <= in_rs2_addr;
                out_alu_op       <= in_alu_op;
                out_branch_op    <= in_branch_op;
                out_reg_write    <= in_reg_write;
                out_alu_src      <= in_alu_src;
                out_is_jalr      <= in_is_jalr;
                out_branch       <= in_branch;
                out_jump         <= in_jump;
                out_mem_read     <= in_mem_read;
                out_mem_write    <= in_mem_write;
                out_mem_size     <= in_mem_size;
                out_mem_sign_ext <= in_mem_sign_ext;
                out_csr_op       <= in_csr_op;
                out_csr_addr     <= in_csr_addr;
                out_csr_imm      <= in_csr_imm;
                out_csr_uimm     <= in_csr_uimm;
                out_mret         <= in_mret;
                out_wfi          <= in_wfi;
                out_fence        <= in_fence;
                out_fence_i      <= in_fence_i;
                out_amo_op       <= in_amo_op;
                out_exc          <= in_exc;
                out_ecall        <= in_ecall;
                out_ebreak       <= in_ebreak;
            end if;
        end if;
    end process;

end architecture rtl;
