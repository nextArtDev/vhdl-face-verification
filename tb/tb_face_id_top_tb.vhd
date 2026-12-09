--------------------------------------------------------------------------------
-- tb_face_id_top_tb.vhd
--
-- Self-checking ISim-compatible testbench for rtl/face_id_top.vhd (VHDL-93).
-- It reads ONE held-out test image with textio, obtains its expected label from
-- data/expected_labels.csv, independently recomputes the winning SAD and person
-- from data/templates.mem, runs the DUT, and asserts:
--   * PERSON_ID_OF_TEMPLATE(t) = t / EXEMPLARS + 1 for all 200 templates
--   * person_id equals the expected label
--   * best_distance equals the independently computed minimum SAD
--
-- No VHDL-2008 constructs, no std.env, no foreign calls. File I/O is confined
-- to this testbench. Simulation ends with the project's SIM OK failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.templates_pkg.all;

entity tb_face_id_top_tb is
  generic (
    TEST_IMAGE    : string := "data/test_images/s01_img06.txt";
    LABEL_FILE    : string := "data/expected_labels.csv";
    TEMPLATE_FILE : string := "data/templates.mem"
  );
end entity tb_face_id_top_tb;

architecture sim of tb_face_id_top_tb is

  constant CLK_HALF : time := 5 ns;   -- 100 MHz
  type int_array_t is array (0 to IMG_PIXELS - 1) of integer;

  signal clk       : std_logic := '0';
  signal rst       : std_logic := '0';
  signal start     : std_logic := '0';
  signal pixel_i   : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal pixel_valid : std_logic := '0';
  signal done      : std_logic := '0';
  signal person_id : std_logic_vector(5 downto 0) := (others => '0');
  signal best_distance : std_logic_vector(15 downto 0) := (others => '0');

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

  function basename(name : string) return string is
    variable last : integer := name'left;
  begin
    for i in name'range loop
      if name(i) = '\' or name(i) = '/' then
        last := i;
      end if;
    end loop;
    return name(last + 1 to name'right);
  end function basename;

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
    assert false report "tb_face_id_top_tb: cannot open " & name severity failure;
    return name;
  end function resolved_path;

  impure function expected_person_of(labels_path : string; base : string) return natural is
    file f      : text;
    variable ln : line;
    variable buf : string(1 to 128) := (others => ' ');
    variable target : string(1 to 128) := (others => ' ');
  begin
    assert base'length <= 128
      report "tb_face_id_top_tb: test image name is too long" severity failure;
    for i in base'range loop
      target(i - base'left + 1) := base(i);
    end loop;

    file_open(f, resolved_path(labels_path), read_mode);
    readline(f, ln);                 -- skip the "file,person_id" header
    while not endfile(f) loop
      readline(f, ln);
      for i in buf'range loop
        if i <= ln.all'length then
          buf(i) := ln.all(i);
        else
          buf(i) := ' ';
        end if;
      end loop;
      if buf(1 to base'length) = target(1 to base'length) and
         buf(base'length + 1) = ',' then
        file_close(f);
        return parse_dec(buf(base'length + 2 to 128));
      end if;
    end loop;
    file_close(f);
    assert false report "tb_face_id_top_tb: label not found for " & base
      severity failure;
    return 0;
  end function expected_person_of;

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

  p_run : process

    file f_image : text;
    file f_tpl   : text;
    variable ln  : line;
    variable hs  : string(1 to 2);
    variable query : int_array_t;
    variable expected_person : natural := 0;
    variable golden_person   : natural := 0;
    variable golden_distance : integer := integer'high;
    variable distance        : integer := 0;
    variable delta           : integer := 0;
    variable tv              : integer := 0;
    variable mapped_person   : natural := 0;
    variable errors          : integer := 0;

  begin
    -- 1) Explicit template index -> person ID mapping check.
    for t in 0 to TEMPLATES_N - 1 loop
      mapped_person := to_integer(unsigned(PERSON_ID_OF_TEMPLATE(t)));
      if mapped_person /= t / EXEMPLARS + 1 then
        errors := errors + 1;
        report "FAIL: template " & integer'image(t) & " maps to person " &
               integer'image(mapped_person) & ", expected " &
               integer'image(t / EXEMPLARS + 1) severity error;
      end if;
    end loop;
    report "tb_face_id_top_tb: checked " & integer'image(TEMPLATES_N) &
           " template->person mappings" severity note;

    -- 2) Read the one test image (held-out capture).
    file_open(f_image, resolved_path(TEST_IMAGE), read_mode);
    for i in 0 to IMG_PIXELS - 1 loop
      readline(f_image, ln);
      read(ln, hs);
      query(i) := hex_byte(hs);
    end loop;
    file_close(f_image);

    expected_person := expected_person_of(LABEL_FILE, basename(TEST_IMAGE));

    -- 3) Independent golden SAD over all templates in templates.mem.
    file_open(f_tpl, resolved_path(TEMPLATE_FILE), read_mode);
    for t in 0 to TEMPLATES_N - 1 loop
      distance := 0;
      for p in 0 to IMG_PIXELS - 1 loop
        readline(f_tpl, ln);
        read(ln, hs);
        tv := hex_byte(hs);
        delta := query(p) - tv;
        if delta < 0 then
          distance := distance - delta;
        else
          distance := distance + delta;
        end if;
      end loop;
      if distance < golden_distance then
        golden_distance := distance;
        golden_person := t / EXEMPLARS + 1;   -- lowest ID wins ties
      end if;
    end loop;
    file_close(f_tpl);

    if golden_person /= expected_person then
      errors := errors + 1;
      report "FAIL: golden model person " & integer'image(golden_person) &
             " differs from expected label " & integer'image(expected_person)
        severity error;
    end if;
    report "tb_face_id_top_tb: golden person=" & integer'image(golden_person) &
           ", distance=" & integer'image(golden_distance) severity note;

    -- 4) Reset, start, stream 256 pixels, wait for the done pulse.
    rst <= '1'; start <= '0'; pixel_valid <= '0'; pixel_i <= (others => '0');
    wait until rising_edge(clk);
    wait for 1 ns;
    wait until rising_edge(clk);
    wait for 1 ns;
    rst <= '0';

    start <= '1';
    wait until rising_edge(clk);
    wait for 1 ns;
    start <= '0';

    for i in 0 to IMG_PIXELS - 1 loop
      pixel_i <= std_logic_vector(to_unsigned(query(i), PIXEL_W));
      pixel_valid <= '1';
      wait until rising_edge(clk);
      wait for 1 ns;
    end loop;
    pixel_valid <= '0';

    wait until done = '1';
    wait for 1 ns;

    if to_integer(unsigned(person_id)) /= expected_person then
      errors := errors + 1;
      report "FAIL: person_id=" & integer'image(to_integer(unsigned(person_id))) &
             ", expected " & integer'image(expected_person) severity error;
    end if;
    if to_integer(unsigned(best_distance)) /= golden_distance then
      errors := errors + 1;
      report "FAIL: best_distance=" &
             integer'image(to_integer(unsigned(best_distance))) &
             ", expected " & integer'image(golden_distance) severity error;
    end if;

    assert errors = 0
      report "FAIL: tb_face_id_top_tb mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: face_id_top identified " & TEST_IMAGE &
           " as person " & integer'image(expected_person) &
           " with SAD " & integer'image(golden_distance) severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_run;

end architecture sim;
