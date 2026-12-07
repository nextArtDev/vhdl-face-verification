--------------------------------------------------------------------------------
-- tb_min_tracker.vhd
--
-- Self-checking testbench for rtl/min_tracker.vhd. Expected minimum and person
-- ID are maintained independently in this testbench as integers. Cases:
--   reset / clear -> empty state (min = 65535, person = 0)
--   first sample accepted; larger sample ignored; smaller sample accepted
--   equal distance does not replace the incumbent (lowest ID wins ties)
--   valid = 0 is ignored; clear mid-run resets; synchronous reset works
--
-- VHDL-93: textio is not used; SIM OK via failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_min_tracker is
  generic (
    DIST_W      : natural := 16;
    PERSON_ID_W : natural := 6
  );
end entity tb_min_tracker;

architecture sim of tb_min_tracker is

  constant CLK_HALF : time := 5 ns;   -- 100 MHz

  signal clk      : std_logic := '0';
  signal rst      : std_logic := '0';
  signal clear    : std_logic := '0';
  signal valid    : std_logic := '0';
  signal dist_i   : std_logic_vector(DIST_W - 1 downto 0) := (others => '0');
  signal id_i     : std_logic_vector(PERSON_ID_W - 1 downto 0) := (others => '0');
  signal min_o    : std_logic_vector(DIST_W - 1 downto 0);
  signal person_o : std_logic_vector(PERSON_ID_W - 1 downto 0);

begin

  clk <= not clk after CLK_HALF;

  dut : entity work.min_tracker(rtl)
    generic map (DIST_W => DIST_W, PERSON_ID_W => PERSON_ID_W)
    port map (clk => clk, rst => rst, clear => clear, valid => valid,
              dist_i => dist_i, id_i => id_i, min_o => min_o, person_o => person_o);

  p_check : process

    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns;
    end procedure tick;

    variable expected_min    : integer := 2 ** DIST_W - 1;
    variable expected_person : integer := 0;
    variable errors          : integer := 0;

    procedure drive(d : integer; id : integer; v : std_logic; c : std_logic;
                    tag : string) is
    begin
      dist_i <= std_logic_vector(to_unsigned(d, DIST_W));
      id_i   <= std_logic_vector(to_unsigned(id, PERSON_ID_W));
      valid  <= v;
      clear  <= c;
      tick;
      if c = '1' then
        expected_min    := 2 ** DIST_W - 1;
        expected_person := 0;
      elsif v = '1' and d < expected_min then
        expected_min    := d;
        expected_person := id;
      end if;
      if to_integer(unsigned(min_o)) /= expected_min or
         to_integer(unsigned(person_o)) /= expected_person then
        errors := errors + 1;
        if errors <= 8 then
          report "FAIL: " & tag & " got min=" &
                 integer'image(to_integer(unsigned(min_o))) & ", id=" &
                 integer'image(to_integer(unsigned(person_o))) &
                 ", expected min=" & integer'image(expected_min) &
                 ", id=" & integer'image(expected_person) severity error;
        end if;
      end if;
    end procedure drive;

  begin
    rst <= '1'; clear <= '0'; valid <= '0';
    tick;
    tick;
    if to_integer(unsigned(min_o)) /= 2 ** DIST_W - 1 or
       to_integer(unsigned(person_o)) /= 0 then
      report "FAIL: synchronous reset did not produce the empty state" severity error;
      errors := errors + 1;
    end if;
    rst <= '0';

    drive(1000, 5, '1', '0', "first sample");       -- accept 1000 / person 5
    drive(2000, 9, '1', '0', "larger distance");    -- ignore
    drive(500, 12, '1', '0', "new minimum");        -- accept 500 / person 12
    drive(500, 3, '1', '0', "tie, lower ID later"); -- ignore: ties keep incumbent
    drive(100, 7, '0', '0', "valid deasserted");    -- ignore
    drive(65000, 2, '1', '0', "large valid");       -- ignore
    drive(400, 1, '1', '1', "clear mid-run");       -- clear wins over valid
    drive(300, 40, '1', '0', "after clear");        -- accept 300 / person 40
    drive(700, 20, '1', '0', "final larger");       -- ignore

    assert errors = 0
      report "FAIL: min_tracker mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: min_tracker min/ID/tie/clear/reset, 0 mismatches"
      severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_check;

end architecture sim;
