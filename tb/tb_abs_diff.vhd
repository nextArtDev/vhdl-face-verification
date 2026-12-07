--------------------------------------------------------------------------------
-- tb_abs_diff.vhd
--
-- Self-checking testbench for rtl/abs_diff.vhd. Exhaustively checks all
-- 256 x 256 = 65,536 input pairs. Expected values are computed independently
-- in this testbench with plain integer arithmetic (not by the DUT).
--
-- VHDL-93: no file I/O needed, explicit processes, SIM OK via failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_abs_diff is
  generic (
    DATA_W : natural := 8
  );
end entity tb_abs_diff;

architecture sim of tb_abs_diff is

  constant MAX_VALUE : natural := 2 ** DATA_W - 1;

  signal a : std_logic_vector(DATA_W - 1 downto 0) := (others => '0');
  signal b : std_logic_vector(DATA_W - 1 downto 0) := (others => '0');
  signal y : std_logic_vector(DATA_W - 1 downto 0) := (others => '0');

begin

  dut : entity work.abs_diff(rtl)
    generic map (DATA_W => DATA_W)
    port map (a => a, b => b, y => y);

  p_check : process
    variable expected : integer := 0;
    variable got      : integer := 0;
    variable errors   : integer := 0;
  begin
    errors := 0;
    for ia in 0 to MAX_VALUE loop
      for ib in 0 to MAX_VALUE loop
        a <= std_logic_vector(to_unsigned(ia, DATA_W));
        b <= std_logic_vector(to_unsigned(ib, DATA_W));
        wait for 1 ns;                       -- settle the combinational DUT
        got := to_integer(unsigned(y));
        if ia >= ib then
          expected := ia - ib;
        else
          expected := ib - ia;
        end if;
        if got /= expected then
          errors := errors + 1;
          if errors <= 5 then
            report "FAIL: abs_diff(" & integer'image(ia) & "," &
                   integer'image(ib) & ") = " & integer'image(got) &
                   ", expected " & integer'image(expected)
              severity error;
          end if;
        end if;
      end loop;
    end loop;

    assert errors = 0
      report "FAIL: abs_diff exhaustive check, mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: abs_diff exhaustive "
         & integer'image(2 ** DATA_W * 2 ** DATA_W) & " input pairs, 0 mismatches"
      severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_check;

end architecture sim;
