--------------------------------------------------------------------------------
-- abs_diff.vhd
--
-- Combinational absolute difference of two unsigned 8-bit values.
--
--     y = |a - b|
--
-- Implemented with integer arithmetic (ieee.numeric_std conversion) so the
-- result is exact for every input pair, including a=0,b=255 and a=b. Purely
-- combinational: no clocks, no storage, no reset, no latches.
--
-- VHDL-93 only: explicit sensitivity list, ieee.std_logic_1164/numeric_std,
-- no file I/O, no VHDL-2008 constructs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity abs_diff is
  generic (
    DATA_W : natural := 8
  );
  port (
    a : in  std_logic_vector(DATA_W - 1 downto 0);
    b : in  std_logic_vector(DATA_W - 1 downto 0);
    y : out std_logic_vector(DATA_W - 1 downto 0)
  );
end entity abs_diff;

architecture rtl of abs_diff is
begin

  p_abs : process(a, b)
    variable ia   : integer range 0 to 2 ** DATA_W - 1;
    variable ib   : integer range 0 to 2 ** DATA_W - 1;
    variable diff : integer range 0 to 2 ** DATA_W - 1;
  begin
    ia := to_integer(unsigned(a));
    ib := to_integer(unsigned(b));
    if ia >= ib then
      diff := ia - ib;
    else
      diff := ib - ia;
    end if;
    y <= std_logic_vector(to_unsigned(diff, DATA_W));
  end process p_abs;

end architecture rtl;
