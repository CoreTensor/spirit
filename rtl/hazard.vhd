-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Hazard Detection Unit
-- VHDL-2008
-- Detects load-use hazards and AMO stalls

library ieee;
use ieee.std_logic_1164.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_hazard is
    port (
        -- Instruction decode stage source registers
        id_rs1       : in  reg_addr_t;
        id_rs2       : in  reg_addr_t;

        -- EX stage destination
        ex_rd        : in  reg_addr_t;
        ex_reg_write : in  std_logic;
        ex_mem_read  : in  std_logic;

        -- AMO in progress (stalls everything)
        amo_stall    : in  std_logic;

        -- Output
        stall        : out std_logic
    );
end entity spirit_hazard;

architecture rtl of spirit_hazard is

begin

    process(all)
        variable hazard_v : std_logic;
    begin
        hazard_v := '0';

        -- Load-use hazard: EX has load writing to register that ID reads
        if ex_mem_read = '1' and ex_reg_write = '1'
           and std_logic_vector(ex_rd) /= REG_ZERO then
            if std_logic_vector(id_rs1) = std_logic_vector(ex_rd)
               or std_logic_vector(id_rs2) = std_logic_vector(ex_rd) then
                hazard_v := '1';
            end if;
        end if;

        -- AMO FSM stall
        if amo_stall = '1' then
            hazard_v := '1';
        end if;

        stall <= hazard_v;
    end process;

end architecture rtl;
