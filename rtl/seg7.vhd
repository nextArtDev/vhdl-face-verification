--------------------------------------------------------------------------------
-- seg7.vhd
--
-- Combinational hexadecimal-to-7-segment decoder for the optional demo.
-- seg_o(6..0) = (a, b, c, d, e, f, g), ACTIVE HIGH (common-cathode display).
-- For a common-anode display, invert all seven outputs in the top level or in
-- the UCF/board wiring. Inputs 0..9 render as digits, A..F as their letters.
--
-- Purely combinational VHDL-93: no clock, no reset, no file I/O.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity seg7 is
  port (
    bin_i : in  std_logic_vector(3 downto 0);
    seg_o : out std_logic_vector(6 downto 0)
  );
end entity seg7;

architecture rtl of seg7 is
begin

  with bin_i select
    seg_o <= "1111110" when x"0",  -- 0: a b c d e f
             "0110000" when x"1",  -- 1: b c
             "1101101" when x"2",  -- 2: a b d e g
             "1111001" when x"3",  -- 3: a b c d g
             "0110011" when x"4",  -- 4: b c f g
             "1011011" when x"5",  -- 5: a c d f g
             "1011111" when x"6",  -- 6: a c d e f g
             "1110000" when x"7",  -- 7: a b c
             "1111111" when x"8",  -- 8: all
             "1111011" when x"9",  -- 9: a b c d f g
             "1110111" when x"A",  -- A: a b c e f g
             "0011111" when x"B",  -- b: c d e f g
             "1001110" when x"C",  -- C: a d e f
             "0111101" when x"D",  -- d: b c d e g
             "1001111" when x"E",  -- E: a d e f g
             "1000111" when x"F",  -- F: a e f g
             "0000000" when others;

end architecture rtl;
