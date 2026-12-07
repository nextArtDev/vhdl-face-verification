--------------------------------------------------------------------------------
-- tb_sad_accumulator.vhd
--
-- Self-checking testbench for rtl/sad_accumulator.vhd. Expected sums are
-- computed independently in this testbench with integer arithmetic:
--   * 256 cycles of the ramp i mod 16  ->  sum tracked cycle by cycle
--   * idle cycles (enable = 0) must hold the value
--   * clear must zero it immediately on the next edge
--   * 256 cycles of 0xFF -> 65,280, the exact worst case for a 16x16 image
--
-- VHDL-93: textio is not used; SIM OK via failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sad_accumulator is
  generic (
    N      : natural := 256;
    DATA_W : natural := 8;
    ACC_W  : natural := 16
  );
end entity tb_sad_accumulator;

architecture sim of tb_sad_accumulator is

  constant CLK_HALF : time := 5 ns;   -- 100 MHz

  signal clk    : std_logic := '0';
  signal rst    : std_logic := '0';
  signal clear  : std_logic := '0';
  signal enable : std_logic := '0';
  signal data_i : std_logic_vector(DATA_W - 1 downto 0) := (others => '0');
  signal sum_o  : std_logic_vector(ACC_W - 1 downto 0);

begin

  clk <= not clk after CLK_HALF;

  dut : entity work.sad_accumulator(rtl)
    generic map (N => N, DATA_W => DATA_W, ACC_W => ACC_W)
    port map (clk => clk, rst => rst, clear => clear, enable => enable,
              data_i => data_i, sum_o => sum_o);

  p_check : process

    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns;
    end procedure tick;

    variable expected : integer := 0;
    variable got      : integer := 0;
    variable errors   : integer := 0;

    procedure check_sum(tag : string; exp : integer) is
    begin
      got := to_integer(unsigned(sum_o));
      if got /= exp then
        errors := errors + 1;
        if errors <= 8 then
          report "FAIL: " & tag & " got " & integer'image(got) &
                 ", expected " & integer'image(exp) severity error;
        end if;
      end if;
    end procedure check_sum;

  begin
    rst <= '1'; clear <= '0'; enable <= '0'; data_i <= (others => '0');
    tick;
    tick;
    check_sum("synchronous reset", 0);
    rst <= '0';

    clear <= '1';
    tick;
    check_sum("clear", 0);
    clear <= '0';

    -- Idle cycles with enable = 0 must not change the accumulator.
    enable <= '0';
    tick;
    check_sum("idle hold", 0);

    -- Ramp: expected = sum of i mod 16 for all cycles so far.
    expected := 0;
    enable <= '1';
    for i in 0 to N - 1 loop
      data_i <= std_logic_vector(to_unsigned(i mod 16, DATA_W));
      tick;
      expected := expected + (i mod 16);
      check_sum("ramp cycle " & integer'image(i), expected);
    end loop;
    report "tb_sad_accumulator: ramp sum = " & integer'image(expected)
      severity note;

    enable <= '0';
    tick;
    check_sum("hold after ramp", expected);

    clear <= '1';
    tick;
    check_sum("clear mid-run", 0);
    clear <= '0';

    -- Worst case for a 16x16 image: 256 * 255 = 65,280 fits in 16 bits.
    data_i <= (others => '1');
    enable <= '1';
    for i in 0 to N - 1 loop
      tick;
      check_sum("max cycle " & integer'image(i), 255 * (i + 1));
    end loop;
    report "tb_sad_accumulator: worst-case sum = " & integer'image(255 * N)
      severity note;
    enable <= '0';

    assert errors = 0
      report "FAIL: sad_accumulator mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: sad_accumulator (clear/enable/hold/max), 0 mismatches"
      severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_check;

end architecture sim;
