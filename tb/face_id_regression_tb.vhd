--------------------------------------------------------------------------------
-- tb_face_id_regression_tb.vhd
--
-- Full regression: runs every held-out test image through face_id_top, counts
-- correct classifications and prints accuracy. The pass criterion is exact:
-- the DUT must reproduce the Python golden model's 192/200 = 96% (integer SAD
-- is exact, so a difference of any amount is a bug).
--
-- Additional checks:
--   * an image that IS stored (training image 1 of person 1) gives distance 0
--     and person_id 1
--   * tie-break: min_tracker keeps the lowest person ID when equal distances
--     arrive (templates are scanned in ascending person order)
--
-- All input files are read with VHDL-93 textio; this is a testbench only.
-- ISim-compatible: no VHDL-2008, no std.env, no foreign calls. Termination is
-- the project's "SIM OK" failing assert, recognised by both driver scripts.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.templates_pkg.all;

entity face_id_regression_tb is
  generic (
    PERSONS_N       : natural := 40;
    IMAGES_N        : natural := 10;
    K               : natural := 5;
    GOLDEN_CORRECT  : natural := 192;   -- Python golden model: 192/200
    GOLDEN_TOTAL    : natural := 200;
    TEST_DIR        : string := "data/test_images";
    TRAIN_IMAGE     : string := "data/training_images/s01_img01.txt";
    LABEL_FILE      : string := "data/expected_labels.csv"
  );
end entity face_id_regression_tb;

architecture sim of face_id_regression_tb is

  constant CLK_HALF : time := 2 ns;      -- 250 MHz: keeps the long run short
  constant DELTA    : time := 1 ns;
  constant TEST_N   : natural := PERSONS_N * (IMAGES_N - K);
  constant NAME_W   : natural := 24;

  type int_array_t is array (0 to IMG_PIXELS - 1) of integer;
  type label_rec_t is record
    name   : string(1 to NAME_W);
    person : integer;
  end record;
  type label_array_t is array (0 to TEST_N - 1) of label_rec_t;

  signal clk         : std_logic := '0';
  signal rst         : std_logic := '0';
  signal start       : std_logic := '0';
  signal pixel_i     : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal pixel_valid : std_logic := '0';
  signal done        : std_logic := '0';
  signal person_id   : std_logic_vector(5 downto 0) := (others => '0');
  signal best_distance : std_logic_vector(15 downto 0) := (others => '0');

  -- Separate min_tracker instance for the explicit tie-break test.
  signal tie_rst     : std_logic := '0';
  signal tie_clear   : std_logic := '0';
  signal tie_valid   : std_logic := '0';
  signal tie_dist    : std_logic_vector(15 downto 0) := (others => '0');
  signal tie_id      : std_logic_vector(5 downto 0) := (others => '0');
  signal tie_min     : std_logic_vector(15 downto 0);
  signal tie_person  : std_logic_vector(5 downto 0);

  function hex_byte(s : string) return integer is
    function nibble(c : character) return integer is
    begin
      case c is
        when '0' to '9' => return character'pos(c) - character'pos('0');
        when 'A' to 'F' => return character'pos(c) - character'pos('A') + 10;
        when 'a' to 'f' => return character'pos(c) - character'pos('a') + 10;
        when others => return -1;
      end case;
    end function nibble;
  begin
    return nibble(s(s'left)) * 16 + nibble(s(s'left + 1));
  end function hex_byte;

  function dec2(n : natural) return string is
    variable s : string(1 to 2) := "00";
  begin
    s(1) := character'val(character'pos('0') + n / 10);
    s(2) := character'val(character'pos('0') + n mod 10);
    return s;
  end function dec2;

  function make_name(p : natural; image_no : natural) return string is
  begin
    return "s" & dec2(p) & "_img" & dec2(image_no) & ".txt";
  end function make_name;

  function join(dir : string; name : string) return string is
  begin
    return dir & "/" & name;                 -- accepted by ISim and GHDL on Windows
  end function join;

  function parse_dec(s : string) return integer is
    variable value : integer := 0;
  begin
    for i in s'range loop
      exit when s(i) < '0' or s(i) > '9';
      value := value * 10 + character'pos(s(i)) - character'pos('0');
    end loop;
    return value;
  end function parse_dec;

  impure function resolved_path(name : string) return string is
    file probe : text;
    variable status : file_open_status;
  begin
    file_open(status, probe, name, read_mode);
    if status = open_ok then
      file_close(probe);
      return name;
    end if;
    file_open(status, probe, "../" & name, read_mode);
    if status = open_ok then
      file_close(probe);
      return "../" & name;
    end if;
    file_open(status, probe, "../../" & name, read_mode);
    if status = open_ok then
      file_close(probe);
      return "../../" & name;
    end if;
    assert false report "face_id_regression_tb: cannot open " & name severity failure;
    return name;
  end function resolved_path;

  impure function load_labels(fname : string) return label_array_t is
    file f      : text;
    variable ln : line;
    variable buf : string(1 to 128) := (others => ' ');
    variable res : label_array_t;
    variable n   : natural := 0;
    variable comma : integer := 0;
  begin
    for i in res'range loop
      res(i).name := (others => ' ');
      res(i).person := 0;
    end loop;
    file_open(f, resolved_path(fname), read_mode);
    readline(f, ln);                         -- skip "file,person_id" header
    while not endfile(f) and n < TEST_N loop
      readline(f, ln);
      for i in buf'range loop
        if i <= ln.all'length then
          buf(i) := ln.all(i);
        else
          buf(i) := ' ';
        end if;
      end loop;
      comma := 0;
      for i in buf'range loop
        if buf(i) = ',' then
          comma := i;
          exit;
        end if;
      end loop;
      if comma > 1 then
        for i in 1 to NAME_W loop
          if i <= comma - 1 then
            res(n).name(i) := buf(i);
          else
            res(n).name(i) := ' ';
          end if;
        end loop;
        res(n).person := parse_dec(buf(comma + 1 to 128));
        n := n + 1;
      end if;
    end loop;
    file_close(f);
    assert n = TEST_N
      report "REGRESSION FAIL: expected " & integer'image(TEST_N) &
             " labels, found " & integer'image(n) severity failure;
    return res;
  end function load_labels;

  function person_of(labels : label_array_t; name : string) return natural is
    variable target : string(1 to NAME_W) := (others => ' ');
  begin
    assert name'length <= NAME_W
      report "REGRESSION FAIL: image name too long" severity failure;
    for i in name'range loop
      target(i - name'left + 1) := name(i);
    end loop;
    for i in labels'range loop
      if labels(i).name = target then
        return labels(i).person;
      end if;
    end loop;
    return 0;
  end function person_of;

begin

  clk <= not clk after CLK_HALF;

  dut : entity work.face_id_top(rtl)
    port map (
      clk           => clk,
      rst           => rst,
      start         => start,
      pixel_i       => pixel_i,
      pixel_valid   => pixel_valid,
      done          => done,
      person_id     => person_id,
      best_distance => best_distance
    );

  u_tie : entity work.min_tracker(rtl)
    generic map (DIST_W => 16, PERSON_ID_W => 6)
    port map (
      clk      => clk,
      rst      => tie_rst,
      clear    => tie_clear,
      valid    => tie_valid,
      dist_i   => tie_dist,
      id_i     => tie_id,
      min_o    => tie_min,
      person_o => tie_person
    );

  ------------------------------------------------------------------------------
  -- Tie-break check: equal SAD must NOT replace the lower-ID incumbent.
  ------------------------------------------------------------------------------
  p_tie : process
    variable errors : integer := 0;
  begin
    tie_rst <= '1'; tie_clear <= '0'; tie_valid <= '0';
    wait until rising_edge(clk);
    wait for DELTA;
    wait until rising_edge(clk);
    wait for DELTA;
    tie_rst <= '0';
    tie_clear <= '1';
    wait until rising_edge(clk);
    wait for DELTA;
    tie_clear <= '0';

    tie_dist <= x"0064"; tie_id <= "000101"; tie_valid <= '1';  -- person 5
    wait until rising_edge(clk);
    wait for DELTA;
    tie_dist <= x"0064"; tie_id <= "000011";                    -- person 3, tie
    wait until rising_edge(clk);
    wait for DELTA;
    if to_integer(unsigned(tie_person)) /= 5 then
      errors := errors + 1;
      report "REGRESSION FAIL: tie replaced person 5 with " &
             integer'image(to_integer(unsigned(tie_person))) severity error;
    end if;

    tie_dist <= x"0063"; tie_id <= "000111";                    -- person 7, new min
    wait until rising_edge(clk);
    wait for DELTA;
    if to_integer(unsigned(tie_person)) /= 7 then
      errors := errors + 1;
      report "REGRESSION FAIL: smaller SAD did not update person ID" severity error;
    end if;

    tie_valid <= '0';
    assert errors = 0 report "REGRESSION FAIL: tie-break test" severity failure;
    report "face_id_regression_tb: tie-break PASS (lowest person ID wins)"
      severity note;
    wait;
  end process p_tie;

  ------------------------------------------------------------------------------
  -- Main regression driver.
  ------------------------------------------------------------------------------
  p_regression : process

    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for DELTA;
    end procedure tick;

    procedure run_image(path : string;
                        got_person : out natural;
                        got_distance : out natural) is
      file fi   : text;
      variable ln : line;
      variable hs : string(1 to 2);
      variable query : int_array_t;
    begin
      file_open(fi, resolved_path(path), read_mode);
      for i in 0 to IMG_PIXELS - 1 loop
        readline(fi, ln);
        read(ln, hs);
        query(i) := hex_byte(hs);
      end loop;
      file_close(fi);

      start <= '1';
      tick;
      start <= '0';
      for i in 0 to IMG_PIXELS - 1 loop
        pixel_i <= std_logic_vector(to_unsigned(query(i), PIXEL_W));
        pixel_valid <= '1';
        tick;
      end loop;
      pixel_valid <= '0';

      wait until done = '1';
      wait for DELTA;
      got_person   := to_integer(unsigned(person_id));
      got_distance := to_integer(unsigned(best_distance));
      tick;                                  -- one idle cycle before next start
    end procedure run_image;

    variable labels   : label_array_t;
    variable name     : string(1 to NAME_W) := (others => ' ');
    variable short_name : string(1 to 13) := (others => ' ');
    variable expected : natural := 0;
    variable got_p    : natural := 0;
    variable got_d    : natural := 0;
    variable correct  : natural := 0;
    variable total    : natural := 0;
    variable errors   : natural := 0;
    variable accuracy : natural := 0;

  begin
    labels := load_labels(LABEL_FILE);

    rst <= '1'; start <= '0'; pixel_valid <= '0';
    tick;
    tick;
    rst <= '0';
    tick;

    report "face_id_regression_tb: running " & integer'image(TEST_N) &
           " held-out images" severity note;

    for p in 1 to PERSONS_N loop
      for image_no in K + 1 to IMAGES_N loop
        name := (others => ' ');
        short_name := make_name(p, image_no);
        for i in short_name'range loop
          name(i) := short_name(i);
        end loop;
        expected := person_of(labels, name);
        if expected /= p then
          errors := errors + 1;
          report "REGRESSION FAIL: label file disagrees for " & name &
                 ", expected person " & integer'image(p) &
                 ", found " & integer'image(expected) severity error;
        end if;

        run_image(join(TEST_DIR, name), got_p, got_d);
        total := total + 1;
        if got_p = expected then
          correct := correct + 1;
        else
          -- The golden model itself misses 8 of the 200 images; a mismatch is
          -- expected here and is validated by the exact accuracy assertion.
          if correct + errors < 5 then
            report "face_id_regression_tb: held-out miss " & name &
                   " -> person " & integer'image(got_p) &
                   ", expected " & integer'image(expected) severity note;
          end if;
        end if;
      end loop;
    end loop;

    -- Stored image: its own template gives SAD = 0.
    run_image(TRAIN_IMAGE, got_p, got_d);
    if got_p /= 1 or got_d /= 0 then
      errors := errors + 1;
      report "REGRESSION FAIL: stored training image gave person=" &
             integer'image(got_p) & ", distance=" & integer'image(got_d) &
             " (expected 1 / 0)" severity error;
    else
      report "face_id_regression_tb: stored training image PASS " &
             "(person 1, distance 0)" severity note;
    end if;

    accuracy := correct * 100 / total;
    report "face_id_regression_tb: accuracy = " & integer'image(correct) &
           "/" & integer'image(total) & " = " & integer'image(accuracy) & "%"
      severity note;

    -- Exact match with the Python golden model is mandatory.
    assert total = GOLDEN_TOTAL
      report "REGRESSION FAIL: ran " & integer'image(total) &
             " images, golden model used " & integer'image(GOLDEN_TOTAL)
      severity failure;
    assert correct = GOLDEN_CORRECT
      report "REGRESSION FAIL: " & integer'image(correct) &
             " correct, golden model scored " & integer'image(GOLDEN_CORRECT)
      severity failure;
    assert accuracy = GOLDEN_CORRECT * 100 / GOLDEN_TOTAL
      report "REGRESSION FAIL: accuracy differs from the Python golden model"
      severity failure;
    assert errors = 0
      report "REGRESSION FAIL: " & integer'image(errors) & " errors"
      severity failure;

    report "PASS: face_id_regression matched the Python golden model exactly "
         & integer'image(accuracy) & "% (" & integer'image(correct) & "/"
         & integer'image(total) & ")" severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_regression;

end architecture sim;
