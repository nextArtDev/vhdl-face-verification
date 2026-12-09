--------------------------------------------------------------------------------
-- person_display.vhd
--
-- Small display adapter for the optional demo. The 6-bit person ID (1..40,
-- 0 while idle) is shown as:
--   * led_o       : the raw 6-bit ID on six LEDs (binary),
--   * tens_o      : tens digit on one 7-segment display,
--   * ones_o      : ones digit on a second 7-segment display.
--
-- ID 0 (reset / idle) renders as "00". The division by ten is done with plain
-- integer arithmetic in a combinational process; no divider IP is needed and
-- no sequential logic is inferred.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity person_display is
  port (
    person_id_i : in  std_logic_vector(5 downto 0);
    led_o       : out std_logic_vector(5 downto 0);
    tens_o      : out std_logic_vector(6 downto 0);
    ones_o      : out std_logic_vector(6 downto 0)
  );
end entity person_display;

architecture rtl of person_display is

  signal tens_nibble : std_logic_vector(3 downto 0) := (others => '0');
  signal ones_nibble : std_logic_vector(3 downto 0) := (others => '0');

begin

  led_o <= person_id_i;

  p_bcd : process(person_id_i)
    variable value : integer range 0 to 63;
  begin
    value      := to_integer(unsigned(person_id_i));
    tens_nibble <= std_logic_vector(to_unsigned(value / 10, 4));
    ones_nibble <= std_logic_vector(to_unsigned(value rem 10, 4));
  end process p_bcd;

  u_tens : entity work.seg7(rtl)
    port map (bin_i => tens_nibble, seg_o => tens_o);

  u_ones : entity work.seg7(rtl)
    port map (bin_i => ones_nibble, seg_o => ones_o);

end architecture rtl;
