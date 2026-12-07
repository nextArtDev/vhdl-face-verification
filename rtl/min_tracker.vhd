--------------------------------------------------------------------------------
-- min_tracker.vhd
--
-- Keeps the smallest SAD seen so far and the person ID that produced it.
--   * clear = '1'  -> minimum reset to the largest representable distance,
--                     ID reset to 0 (meaning "no minimum yet").
--   * valid = '1'  -> if dist_i < current minimum, latch dist_i and id_i.
--                     Equal distances do NOT replace the incumbent, so when
--                     templates are scanned in ascending person order the
--                     lowest person ID wins ties (the documented rule).
--   * rst = '1'    -> synchronous reset, same effect as clear.
--
-- Person IDs are 1..40; 0 is reserved for reset/empty. The empty-state minimum
-- is all '1's (65,535 with DIST_W=16), which is strictly above the largest
-- possible 16x16 SAD (65,280), so the first valid sample always registers.
--
-- VHDL-93 only: explicit sensitivity list, ieee.std_logic_1164/numeric_std,
-- no file I/O, no VHDL-2008 constructs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity min_tracker is
  generic (
    DIST_W      : natural := 16;   -- SAD width
    PERSON_ID_W : natural := 6     -- 1..40
  );
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;                    -- synchronous reset
    clear     : in  std_logic;                    -- synchronous clear
    valid     : in  std_logic;                    -- update strobe
    dist_i    : in  std_logic_vector(DIST_W - 1 downto 0);
    id_i      : in  std_logic_vector(PERSON_ID_W - 1 downto 0);
    min_o     : out std_logic_vector(DIST_W - 1 downto 0);
    person_o  : out std_logic_vector(PERSON_ID_W - 1 downto 0)
  );
end entity min_tracker;

architecture rtl of min_tracker is

  signal min_reg    : unsigned(DIST_W - 1 downto 0) := (others => '1');
  signal person_reg : std_logic_vector(PERSON_ID_W - 1 downto 0) := (others => '0');

begin

  min_o    <= std_logic_vector(min_reg);
  person_o <= person_reg;

  p_min : process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' or clear = '1' then
        min_reg    <= (others => '1');
        person_reg <= (others => '0');
      elsif valid = '1' and unsigned(dist_i) < min_reg then
        min_reg    <= unsigned(dist_i);
        person_reg <= id_i;
      end if;
    end if;
  end process p_min;

end architecture rtl;
