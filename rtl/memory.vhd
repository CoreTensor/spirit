-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- SPIRIT Memory Stage (Combinational)
-- VHDL-2008
-- Load alignment/sign-extension, store byte-enable, misaligned detection

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.spirit_pkg.all;
use work.spirit_isa_pkg.all;

entity spirit_memory is
    port (
        -- From EX/MEM register
        alu_result   : in  word_t;    -- address for load/store
        rs2_val      : in  word_t;    -- store data
        mem_read     : in  std_logic;
        mem_write    : in  std_logic;
        mem_size     : in  std_logic_vector(2 downto 0);
        mem_sign_ext : in  std_logic;
        amo_op       : in  amo_op_t;

        -- Data bus interface
        dbus_addr    : out word_t;
        dbus_wdata   : out word_t;
        dbus_rdata   : in  word_t;
        dbus_we      : out std_logic;
        dbus_re      : out std_logic;
        dbus_be      : out std_logic_vector(7 downto 0);

        -- Exception passthrough
        dbus_error   : in  std_logic;
        exc_in       : in  exc_code_t;
        exc_out      : out exc_code_t;

        -- Load result (aligned + sign-extended)
        mem_data_out : out word_t
    );
end entity spirit_memory;

architecture rtl of spirit_memory is

    signal addr_offset : unsigned(2 downto 0);
    signal size_bits   : std_logic_vector(2 downto 0);  -- low 2 bits of mem_size

begin

    addr_offset <= unsigned(alu_result(2 downto 0));
    size_bits   <= mem_size(2 downto 0);

    -- Address and bus control
    dbus_addr <= alu_result;
    dbus_we   <= mem_write;
    dbus_re   <= mem_read;

    -- Store data: shift to correct byte lane
    process(all)
        variable wdata_v : std_logic_vector(63 downto 0);
    begin
        wdata_v := (others => '0');
        case size_bits(1 downto 0) is
            when "00" =>  -- byte
                wdata_v := rs2_val(7 downto 0) & rs2_val(7 downto 0) &
                           rs2_val(7 downto 0) & rs2_val(7 downto 0) &
                           rs2_val(7 downto 0) & rs2_val(7 downto 0) &
                           rs2_val(7 downto 0) & rs2_val(7 downto 0);
            when "01" =>  -- halfword
                wdata_v := rs2_val(15 downto 0) & rs2_val(15 downto 0) &
                           rs2_val(15 downto 0) & rs2_val(15 downto 0);
            when "10" =>  -- word
                wdata_v := rs2_val(31 downto 0) & rs2_val(31 downto 0);
            when others =>  -- doubleword
                wdata_v := rs2_val;
        end case;
        dbus_wdata <= wdata_v;
    end process;

    -- Byte enable generation (shift base mask by offset)
    process(all)
        variable base_be : std_logic_vector(7 downto 0);
    begin
        case size_bits(1 downto 0) is
            when "00"   => base_be := "00000001";  -- byte
            when "01"   => base_be := "00000011";  -- halfword
            when "10"   => base_be := "00001111";  -- word
            when others => base_be := "11111111";  -- doubleword
        end case;
        dbus_be <= std_logic_vector(
            shift_left(unsigned(base_be), to_integer(addr_offset)));
    end process;

    -- Load data alignment and sign extension
    process(all)
        variable shifted : std_logic_vector(63 downto 0);
        variable bval    : std_logic_vector(7 downto 0);
        variable hval    : std_logic_vector(15 downto 0);
        variable wval    : std_logic_vector(31 downto 0);
    begin
        -- Right-shift bus data to align accessed bytes to bit 0
        shifted := std_logic_vector(
            shift_right(unsigned(dbus_rdata), to_integer(addr_offset) * 8));
        bval := shifted(7 downto 0);
        hval := shifted(15 downto 0);
        wval := shifted(31 downto 0);
        mem_data_out <= (others => '0');

        case size_bits(1 downto 0) is
            when "00" =>  -- byte
                if mem_sign_ext = '1' then
                    mem_data_out <= std_logic_vector(resize(signed(bval), 64));
                else
                    mem_data_out <= std_logic_vector(resize(unsigned(bval), 64));
                end if;

            when "01" =>  -- halfword
                if mem_sign_ext = '1' then
                    mem_data_out <= std_logic_vector(resize(signed(hval), 64));
                else
                    mem_data_out <= std_logic_vector(resize(unsigned(hval), 64));
                end if;

            when "10" =>  -- word
                if mem_sign_ext = '1' then
                    mem_data_out <= std_logic_vector(resize(signed(wval), 64));
                else
                    mem_data_out <= std_logic_vector(resize(unsigned(wval), 64));
                end if;

            when others =>  -- doubleword
                mem_data_out <= shifted;
        end case;
    end process;

    -- Exception: passthrough existing, or detect misalignment / bus error
    process(all)
        variable exc_v : exc_code_t;
    begin
        exc_v := exc_in;

        if exc_in = EXC_NONE then
            -- Misalignment detection
            if mem_read = '1' or mem_write = '1' then
                case size_bits(1 downto 0) is
                    when "01" =>  -- halfword: bit[0] must be 0
                        if addr_offset(0) = '1' then
                            if mem_write = '1' then
                                exc_v := EXC_STORE_MISALIGN;
                            else
                                exc_v := EXC_LOAD_MISALIGN;
                            end if;
                        end if;
                    when "10" =>  -- word: bits[1:0] must be 00
                        if addr_offset(1 downto 0) /= "00" then
                            if mem_write = '1' then
                                exc_v := EXC_STORE_MISALIGN;
                            else
                                exc_v := EXC_LOAD_MISALIGN;
                            end if;
                        end if;
                    when "11" =>  -- doubleword: bits[2:0] must be 000
                        if addr_offset /= "000" then
                            if mem_write = '1' then
                                exc_v := EXC_STORE_MISALIGN;
                            else
                                exc_v := EXC_LOAD_MISALIGN;
                            end if;
                        end if;
                    when others =>
                        null;  -- byte: never misaligned
                end case;
            end if;

            -- Bus error
            if dbus_error = '1' then
                if mem_write = '1' then
                    exc_v := EXC_STORE_ACCESS_FAULT;
                elsif mem_read = '1' then
                    exc_v := EXC_LOAD_ACCESS_FAULT;
                end if;
            end if;
        end if;

        exc_out <= exc_v;
    end process;

end architecture rtl;
