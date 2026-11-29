-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRITM Division Unit
-- VHDL-2008
-- Iterative restoring divider: 66 cycles (64-bit) / 34 cycles (W-variant)
-- DIV/DIVU/REM/REMU + DIVW/DIVUW/REMW/REMUW

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_div is
    port (
        clk    : in  std_logic;
        rst    : in  std_logic;
        start  : in  std_logic;
        op     : in  alu_op_t;
        a      : in  word_t;                         -- rs1 (dividend)
        b      : in  word_t;                         -- rs2 (divisor)
        result : out word_t;
        busy   : out std_logic
    );
end entity spirit_div;

architecture rtl of spirit_div is

    type state_t is (IDLE, COMPUTING, DONE);
    signal state : state_t := IDLE;

    -- Division registers (65 bits for full-width restoring division)
    signal partial_rem : unsigned(64 downto 0) := (others => '0');
    signal quotient    : unsigned(63 downto 0) := (others => '0');
    signal divisor_reg : unsigned(63 downto 0) := (others => '0');
    signal count       : unsigned(5 downto 0)  := (others => '0');

    -- Operation and sign tracking
    signal op_reg    : alu_op_t := ALU_NOP;
    signal negate_q  : std_logic := '0';
    signal negate_r  : std_logic := '0';
    signal is_w_op   : std_logic := '0';

    -- Edge case (div-by-zero, signed overflow) — result in result_reg
    signal edge_case  : std_logic := '0';
    signal result_reg : word_t := (others => '0');

    -- Is this a remainder operation?
    function is_rem_op(aop : alu_op_t) return boolean is
    begin
        return aop = ALU_REM or aop = ALU_REMU or aop = ALU_REMW or aop = ALU_REMUW;
    end function;

    -- Is this a signed operation?
    function is_signed_op(aop : alu_op_t) return boolean is
    begin
        return aop = ALU_DIV or aop = ALU_REM or aop = ALU_DIVW or aop = ALU_REMW;
    end function;

    -- Is this a W-variant?
    function is_w_variant(aop : alu_op_t) return boolean is
    begin
        return aop = ALU_DIVW or aop = ALU_DIVUW or aop = ALU_REMW or aop = ALU_REMUW;
    end function;

    -- Sign-extend 32-bit result to 64 bits
    function sext32(v : unsigned(31 downto 0)) return word_t is
    begin
        return std_logic_vector(resize(signed(std_logic_vector(v)), 64));
    end function;

begin

    -- Busy
    busy <= '1' when state = COMPUTING else
            start when state = IDLE else '0';

    -- Result
    process(all)
        variable q64 : unsigned(63 downto 0);
        variable r64 : unsigned(63 downto 0);
    begin
        result <= (others => '0');
        if state = DONE then
            if edge_case = '1' then
                result <= result_reg;
            else
                -- Apply sign correction
                if negate_q = '1' then
                    q64 := 0 - quotient;
                else
                    q64 := quotient;
                end if;
                if negate_r = '1' then
                    r64 := 0 - unsigned(partial_rem(63 downto 0));
                else
                    r64 := unsigned(partial_rem(63 downto 0));
                end if;

                if is_rem_op(op_reg) then
                    if is_w_op = '1' then
                        result <= sext32(r64(31 downto 0));
                    else
                        result <= std_logic_vector(r64);
                    end if;
                else
                    if is_w_op = '1' then
                        result <= sext32(q64(31 downto 0));
                    else
                        result <= std_logic_vector(q64);
                    end if;
                end if;
            end if;
        end if;
    end process;

    -- FSM + division iteration
    process(clk)
        variable neg_q_v     : std_logic;
        variable neg_r_v     : std_logic;
        variable abs_a_v     : unsigned(63 downto 0);
        variable abs_b_v     : unsigned(63 downto 0);
        variable shifted_rem : unsigned(64 downto 0);
        variable trial       : unsigned(64 downto 0);
        variable a32         : unsigned(31 downto 0);
        variable b32         : unsigned(31 downto 0);
        variable iter_count  : natural;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state       <= IDLE;
                partial_rem <= (others => '0');
                quotient    <= (others => '0');
                divisor_reg <= (others => '0');
                count       <= (others => '0');
                op_reg      <= ALU_NOP;
                negate_q    <= '0';
                negate_r    <= '0';
                is_w_op     <= '0';
                edge_case   <= '0';
                result_reg  <= (others => '0');
            else
                case state is
                    when IDLE =>
                        if start = '1' then
                            op_reg  <= op;
                            is_w_op <= '0';

                            if is_w_variant(op) then
                                -- W-variant: operate on 32-bit values
                                is_w_op <= '1';
                                a32 := unsigned(a(31 downto 0));
                                b32 := unsigned(b(31 downto 0));

                                -- Edge: div-by-zero
                                if b32 = 0 then
                                    edge_case <= '1';
                                    if is_rem_op(op) then
                                        result_reg <= sext32(a32);
                                    else
                                        result_reg <= (others => '1');  -- all ones
                                    end if;
                                    state <= DONE;

                                -- Edge: signed overflow (-2^31 / -1)
                                elsif is_signed_op(op)
                                      and a32 = x"80000000"
                                      and b32 = x"FFFFFFFF" then
                                    edge_case <= '1';
                                    if is_rem_op(op) then
                                        result_reg <= (others => '0');
                                    else
                                        result_reg <= sext32(x"80000000");
                                    end if;
                                    state <= DONE;

                                else
                                    edge_case <= '0';
                                    neg_q_v := '0';
                                    neg_r_v := '0';

                                    if is_signed_op(op) then
                                        if a32(31) = '1' then
                                            a32 := unsigned(not std_logic_vector(a32)) + 1;
                                            neg_q_v := '1';
                                            neg_r_v := '1';
                                        end if;
                                        if b32(31) = '1' then
                                            b32 := unsigned(not std_logic_vector(b32)) + 1;
                                            neg_q_v := not neg_q_v;
                                        end if;
                                    end if;

                                    negate_q    <= neg_q_v;
                                    negate_r    <= neg_r_v;
                                    quotient(63 downto 32) <= a32;
                                    quotient(31 downto 0)  <= (others => '0');
                                    divisor_reg <= resize(b32, 64);
                                    partial_rem <= (others => '0');
                                    count       <= to_unsigned(31, 6);
                                    state       <= COMPUTING;
                                end if;

                            else
                                -- Full 64-bit division
                                abs_a_v := unsigned(a);
                                abs_b_v := unsigned(b);

                                -- Edge: div-by-zero
                                if abs_b_v = 0 then
                                    edge_case <= '1';
                                    if is_rem_op(op) then
                                        result_reg <= a;
                                    else
                                        result_reg <= (others => '1');
                                    end if;
                                    state <= DONE;

                                -- Edge: signed overflow (-2^63 / -1)
                                elsif is_signed_op(op)
                                      and a = x"8000000000000000"
                                      and b = x"FFFFFFFFFFFFFFFF" then
                                    edge_case <= '1';
                                    if is_rem_op(op) then
                                        result_reg <= (others => '0');
                                    else
                                        result_reg <= x"8000000000000000";
                                    end if;
                                    state <= DONE;

                                else
                                    edge_case <= '0';
                                    neg_q_v := '0';
                                    neg_r_v := '0';

                                    if is_signed_op(op) then
                                        if a(63) = '1' then
                                            abs_a_v := unsigned(not a) + 1;
                                            neg_q_v := '1';
                                            neg_r_v := '1';
                                        end if;
                                        if b(63) = '1' then
                                            abs_b_v := unsigned(not b) + 1;
                                            neg_q_v := not neg_q_v;
                                        end if;
                                    end if;

                                    negate_q    <= neg_q_v;
                                    negate_r    <= neg_r_v;
                                    quotient    <= abs_a_v;
                                    divisor_reg <= abs_b_v;
                                    partial_rem <= (others => '0');
                                    count       <= to_unsigned(63, 6);
                                    state       <= COMPUTING;
                                end if;
                            end if;
                        end if;

                    when COMPUTING =>
                        -- Restoring binary division: one bit per cycle
                        shifted_rem := partial_rem(63 downto 0) & quotient(63);
                        trial := shifted_rem - ('0' & divisor_reg);

                        if trial(64) = '0' then
                            partial_rem <= trial;
                            quotient    <= quotient(62 downto 0) & '1';
                        else
                            partial_rem <= shifted_rem;
                            quotient    <= quotient(62 downto 0) & '0';
                        end if;

                        if count = 0 then
                            state <= DONE;
                        else
                            count <= count - 1;
                        end if;

                    when DONE =>
                        state <= IDLE;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
