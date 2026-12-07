--------------------------------------------------------------------------------
-- sad_accumulator.vhd
--
-- Accumulates N unsigned pixel differences (the outputs of abs_diff) into a
-- SAD sum. `clear` zeroes the accumulator; `enable` adds one input per clock.
-- Both are synchronous and sampled only on rising_edge(clk); `rst` is a
-- synchronous reset. Clear has priority over enable.
--
-- WIDTH MATH (no overflow is possible with the default generics)
-- --------------------------------------------------------------
--   one abs_diff result is in 0 .. 2^DATA_W - 1  (0 .. 255)
--   worst-case sum over N pixels = N * (2^DATA_W - 1)
--                                = 256 * 255 = 65,280
--   ACC_W = 16 gives 2^16 - 1 = 65,535 >= 65,280  ->  no wraparound.
--
--   A concurrent assertion checks the inequality at elaboration. For a
--   different N or DATA_W, raise ACC_W accordingly:
--       ACC_W >= ceil(log2(N * (2^DATA_W - 1) + 1))
--   (e.g. N=1024 needs 18 bits: 1024*255 = 261,120 <= 262,143).
--
-- VHDL-93 only: explicit sensitivity list, ieee.std_logic_1164/numeric_std,
-- no file I/O, no VHDL-2008 constructs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sad_accumulator is
  generic (
    N      : natural := 256;   -- pixels accumulated per template
    DATA_W : natural := 8;     -- width of one abs_diff result
    ACC_W  : natural := 16     -- accumulator/output width
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;                   -- synchronous reset
    clear   : in  std_logic;                   -- synchronous clear to zero
    enable  : in  std_logic;                   -- add data_i on this edge
    data_i  : in  std_logic_vector(DATA_W - 1 downto 0);
    sum_o   : out std_logic_vector(ACC_W - 1 downto 0)
  );
end entity sad_accumulator;

architecture rtl of sad_accumulator is

  signal acc : unsigned(ACC_W - 1 downto 0) := (others => '0');

begin

  -- Elaboration-time width checks (concurrent assertions are VHDL-93).
  assert ACC_W >= DATA_W
    report "sad_accumulator: ACC_W must be at least DATA_W"
    severity failure;
  assert (2 ** ACC_W - 1) >= N * (2 ** DATA_W - 1)
    report "sad_accumulator: accumulator too narrow for N * (2^DATA_W - 1)"
    severity failure;

  sum_o <= std_logic_vector(acc);

  p_acc : process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        acc <= (others => '0');
      elsif clear = '1' then
        acc <= (others => '0');
      elsif enable = '1' then
        acc <= acc + resize(unsigned(data_i), ACC_W);
      end if;
    end if;
  end process p_acc;

end architecture rtl;
