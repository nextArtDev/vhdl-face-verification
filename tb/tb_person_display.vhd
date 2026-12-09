--------------------------------------------------------------------------------
-- tb_person_display.vhd
--
-- Self-checking VHDL-93 testbench for rtl/person_display.vhd (and its seg7
-- instances). Checks LEDs, tens digit and ones digit for reset/edge values and
-- for representative person IDs including 9, 10 and 40.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_person_display is
end entity tb_person_display;

architecture sim of tb_person_display is

  type id_array_t is array (natural range <>) of natural;
  constant IDS_C : id_array_t(0 to 6) := (0, 1, 9, 10, 25, 40, 63);

  signal person_id : std_logic_vector(5 downto 0) := (others => '0');
  signal led       : std_logic_vector(5 downto 0) := (others => '0');
  signal tens      : std_logic_vector(6 downto 0) := (others => '0');
  signal ones      : std_logic_vector(6 downto 0) := (others => '0');

  -- Independent digit pattern for 0..9 (a..g, active high).
  function digit_seg(n : natural) return std_logic_vector is
  begin
    case n is
      when 0 => return "1111110";
      when 1 => return "0110000";
      when 2 => return "1101101";
      when 3 => return "1111001";
      when 4 => return "0110011";
      when 5 => return "1011011";
      when 6 => return "1011111";
      when 7 => return "1110000";
      when 8 => return "1111111";
      when others => return "1111011";  -- 9
    end case;
  end function digit_seg;

begin

  dut : entity work.person_display(rtl)
    port map (person_id_i => person_id, led_o => led,
              tens_o => tens, ones_o => ones);

  p_check : process
    variable value  : natural;
    variable errors : integer := 0;
  begin
    for i in IDS_C'range loop
      value := IDS_C(i);
      person_id <= std_logic_vector(to_unsigned(value, 6));
      wait for 1 ns;
      if led /= std_logic_vector(to_unsigned(value, 6)) then
        errors := errors + 1;
        report "FAIL: LEDs show " & integer'image(to_integer(unsigned(led))) &
               ", expected " & integer'image(value) severity error;
      end if;
      if tens /= digit_seg(value / 10) then
        errors := errors + 1;
        report "FAIL: tens digit wrong for ID " & integer'image(value)
          severity error;
      end if;
      if ones /= digit_seg(value rem 10) then
        errors := errors + 1;
        report "FAIL: ones digit wrong for ID " & integer'image(value)
          severity error;
      end if;
    end loop;

    assert errors = 0
      report "FAIL: tb_person_display mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: person_display showed all " & integer'image(IDS_C'length) &
           " test IDs on LEDs and two 7-segment digits" severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_check;

end architecture sim;
