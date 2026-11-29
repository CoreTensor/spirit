-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Writeback Stage (Combinational)
-- VHDL-2008
-- Simple mux: mem_read selects between memory data and ALU result

library ieee;
use ieee.std_logic_1164.all;

use work.spirit_pkg.all;

entity spirit_writeback is
    port (
        alu_result : in  word_t;
        mem_data   : in  word_t;
        mem_read   : in  std_logic;
        result     : out word_t
    );
end entity spirit_writeback;

architecture rtl of spirit_writeback is
begin

    result <= mem_data when mem_read = '1' else alu_result;

end architecture rtl;
