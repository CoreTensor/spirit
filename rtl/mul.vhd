-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRITM Multiply Unit
-- VHDL-2008
-- Multi-cycle (3-stall) pipelined multiplier
-- 64x64 -> 128-bit product, plus W-variants (32x32 -> sign-ext 64)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_mul is
    port (
        clk    : in  std_logic;
        rst    : in  std_logic;
        start  : in  std_logic;
        op     : in  alu_op_t;
        a      : in  word_t;                         -- rs1 (id_ex_rs1_val, not forwarded)
        b      : in  word_t;                         -- rs2 (id_ex_rs2_val, not forwarded)
        result : out word_t;
        busy   : out std_logic
    );
end entity spirit_mul;

architecture rtl of spirit_mul is

    type state_t is (IDLE, CYCLE1, CYCLE2, DONE);
    signal state : state_t := IDLE;

    -- Registered operands (65-bit: 64 data + 1 sign/zero)
    signal a_ext_reg : signed(64 downto 0) := (others => '0');
    signal b_ext_reg : signed(64 downto 0) := (others => '0');
    signal op_reg    : alu_op_t := ALU_NOP;

    -- Product: 65 * 65 = 130 bits
    signal prod : signed(129 downto 0);

begin

    -- Combinational multiply from registered operands (let synthesis infer DSP)
    prod <= a_ext_reg * b_ext_reg;

    -- Result mux
    process(all)
        variable t32 : std_logic_vector(31 downto 0);
    begin
        result <= (others => '0');
        if state = DONE then
            case op_reg is
                when ALU_MUL =>
                    result <= std_logic_vector(prod(63 downto 0));
                when ALU_MULH | ALU_MULHSU | ALU_MULHU =>
                    result <= std_logic_vector(prod(127 downto 64));
                when ALU_MULW =>
                    -- Lower 32 bits of 32x32 product, sign-extended
                    t32 := std_logic_vector(prod(31 downto 0));
                    result <= std_logic_vector(resize(signed(t32), 64));
                when others =>
                    null;
            end case;
        end if;
    end process;

    -- Busy: high during pipeline stages
    busy <= '1' when state = CYCLE1 or state = CYCLE2 else
            start when state = IDLE else '0';

    -- FSM + operand registration
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state     <= IDLE;
                a_ext_reg <= (others => '0');
                b_ext_reg <= (others => '0');
                op_reg    <= ALU_NOP;
            else
                case state is
                    when IDLE =>
                        if start = '1' then
                            op_reg <= op;
                            case op is
                                when ALU_MUL | ALU_MULH =>
                                    -- signed x signed
                                    a_ext_reg <= resize(signed(a), 65);
                                    b_ext_reg <= resize(signed(b), 65);
                                when ALU_MULHSU =>
                                    -- signed x unsigned
                                    a_ext_reg <= resize(signed(a), 65);
                                    b_ext_reg <= signed('0' & unsigned(b));
                                when ALU_MULHU =>
                                    -- unsigned x unsigned
                                    a_ext_reg <= signed('0' & unsigned(a));
                                    b_ext_reg <= signed('0' & unsigned(b));
                                when ALU_MULW =>
                                    -- 32x32 signed
                                    a_ext_reg <= resize(signed(a(31 downto 0)), 65);
                                    b_ext_reg <= resize(signed(b(31 downto 0)), 65);
                                when others =>
                                    null;
                            end case;
                            state <= CYCLE1;
                        end if;

                    when CYCLE1 =>
                        state <= CYCLE2;

                    when CYCLE2 =>
                        state <= DONE;

                    when DONE =>
                        state <= IDLE;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
