-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- RV64IMA ALU
-- VHDL-2008
-- Combinational 64-bit ALU with W-variant sign-extension

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_alu is
    port (
        op     : in  alu_op_t;
        a      : in  word_t;
        b      : in  word_t;
        pc     : in  word_t;
        result : out word_t
    );
end entity spirit_alu;

architecture rtl of spirit_alu is

    signal a_s : signed(63 downto 0);
    signal b_s : signed(63 downto 0);
    signal a_u : unsigned(63 downto 0);
    signal b_u : unsigned(63 downto 0);

    -- Sign-extend 32-bit result to 64 bits (W-variant)
    function sext32(v : std_logic_vector(31 downto 0)) return word_t is
    begin
        return std_logic_vector(resize(signed(v), 64));
    end function;

begin

    a_s <= signed(a);
    b_s <= signed(b);
    a_u <= unsigned(a);
    b_u <= unsigned(b);

    process(all)
        variable temp : word_t;
        variable t32  : std_logic_vector(31 downto 0);
    begin
        temp := (others => '0');

        case op is
            when ALU_ADD =>
                temp := std_logic_vector(a_u + b_u);

            when ALU_SUB =>
                temp := std_logic_vector(a_u - b_u);

            when ALU_SLL =>
                temp := std_logic_vector(shift_left(a_u,
                    to_integer(b_u(5 downto 0))));

            when ALU_SRL =>
                temp := std_logic_vector(shift_right(a_u,
                    to_integer(b_u(5 downto 0))));

            when ALU_SRA =>
                temp := std_logic_vector(shift_right(a_s,
                    to_integer(b_u(5 downto 0))));

            when ALU_AND =>
                temp := a and b;

            when ALU_OR =>
                temp := a or b;

            when ALU_XOR =>
                temp := a xor b;

            when ALU_SLT =>
                if a_s < b_s then
                    temp(0) := '1';
                end if;

            when ALU_SLTU =>
                if a_u < b_u then
                    temp(0) := '1';
                end if;

            -- W-variants: operate on lower 32 bits, sign-extend result
            when ALU_ADDW =>
                t32 := std_logic_vector(unsigned(a(31 downto 0)) + unsigned(b(31 downto 0)));
                temp := sext32(t32);

            when ALU_SUBW =>
                t32 := std_logic_vector(unsigned(a(31 downto 0)) - unsigned(b(31 downto 0)));
                temp := sext32(t32);

            when ALU_SLLW =>
                t32 := std_logic_vector(shift_left(unsigned(a(31 downto 0)),
                    to_integer(unsigned(b(4 downto 0)))));
                temp := sext32(t32);

            when ALU_SRLW =>
                t32 := std_logic_vector(shift_right(unsigned(a(31 downto 0)),
                    to_integer(unsigned(b(4 downto 0)))));
                temp := sext32(t32);

            when ALU_SRAW =>
                t32 := std_logic_vector(shift_right(signed(a(31 downto 0)),
                    to_integer(unsigned(b(4 downto 0)))));
                temp := sext32(t32);

            when ALU_LUI =>
                temp := b;

            when ALU_AUIPC =>
                temp := std_logic_vector(unsigned(pc) + unsigned(b));

            when ALU_JAL | ALU_JALR =>
                temp := std_logic_vector(unsigned(pc) + 4);

            when others =>
                -- MUL/DIV/CSR/ECALL/EBREAK/FENCE ops handled elsewhere; ALU returns 0
                temp := (others => '0');
        end case;

        result <= temp;
    end process;

end architecture rtl;
