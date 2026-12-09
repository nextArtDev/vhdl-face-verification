--------------------------------------------------------------------------------
-- tb_seg7.vhd
--
-- Self-checking VHDL-93 testbench for rtl/seg7.vhd. Exhaustively checks all 16
-- input nibbles against an independently written pattern table.
-- (seg_o = a,b,c,d,e,f,g, active high.) SIM OK ending as usual.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_seg7 is
end entity tb_seg7;

architecture sim of tb_seg7 is

  type pattern_array_t is array (0 to 15) of std_logic_vector(6 downto 0);
  constant EXPECT_C : pattern_array_t := (
    "1111110",  -- 0
    "0110000",  -- 1
    "1101101",  -- 2
    "1111001",  -- 3
    "0110011",  -- 4
    "1011011",  -- 5
    "1011111",  -- 6
    "1110000",  -- 7
    "1111111",  -- 8
    "1111011",  -- 9
    "1110111",  -- A
    "0011111",  -- b
    "1001110",  -- C
    "0111101",  -- d
    "1001111",  -- E
    "1000111"   -- F
  );

  signal bin_i : std_logic_vector(3 downto 0) := (others => '0');
  signal seg_o : std_logic_vector(6 downto 0) := (others => '0');

begin

  dut : entity work.seg7(rtl)
    port map (bin_i => bin_i, seg_o => seg_o);

  p_check : process
    variable errors : integer := 0;
  begin
    for i in 0 to 15 loop
      bin_i <= std_logic_vector(to_unsigned(i, 4));
      wait for 1 ns;
      if seg_o /= EXPECT_C(i) then
        errors := errors + 1;
        report "FAIL: seg7(" & integer'image(i) & ") = " &
               integer'image(to_integer(unsigned(seg_o))) & ", expected " &
               integer'image(to_integer(unsigned(EXPECT_C(i))))
          severity error;
      end if;
    end loop;

    assert errors = 0
      report "FAIL: tb_seg7 mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: seg7 decoded all 16 hex values" severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_check;

end architecture sim;
