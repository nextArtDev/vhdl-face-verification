--------------------------------------------------------------------------------
-- tb_template_rom.vhd
--
-- Self-checking testbench for rtl/template_rom.vhd. The expected bytes are read
-- independently from data/templates.mem with VHDL-93 textio (testbench-only
-- file I/O) and compared against the registered ROM output for every one of
-- the 51,200 addresses. Also checks reset, an out-of-range address and
-- spot values at the first/last locations.
--
-- VHDL-93: textio is confined to this testbench; SIM OK via failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.templates_pkg.all;

entity tb_template_rom is
  generic (
    ADDR_W  : natural := 16;
    MEM_FILE : string := "data/templates.mem"
  );
end entity tb_template_rom;

architecture sim of tb_template_rom is

  constant CLK_HALF : time := 5 ns;   -- 100 MHz
  constant MEM_DEPTH : natural := TEMPLATES_N * IMG_PIXELS;  -- 51,200
  constant MAX_ADDR  : natural := 2 ** ADDR_W - 1;          -- 65,535

  signal clk    : std_logic := '0';
  signal rst    : std_logic := '0';
  signal addr   : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');
  signal dout   : std_logic_vector(PIXEL_W - 1 downto 0);

  -- ISE/ISim starts in the project's ise/ folder, GHDL in the repo root.
  -- Accept either by probing "name", "../name" and "../../name".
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
    assert false report "tb_template_rom: cannot open " & name severity failure;
    return name;
  end function resolved_path;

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
    assert s'length >= 2
      report "tb_template_rom: short hex byte in " & MEM_FILE severity failure;
    return nibble(s(s'left)) * 16 + nibble(s(s'left + 1));
  end function hex_byte;

begin

  clk <= not clk after CLK_HALF;

  dut : entity work.template_rom(rtl)
    generic map (ADDR_W => ADDR_W)
    port map (clk => clk, rst => rst, addr_i => addr, dout_o => dout);

  p_check : process

    file f        : text;
    variable ln   : line;
    variable hs   : string(1 to 2);
    variable expected : integer := 0;
    variable got       : integer := 0;
    variable errors    : integer := 0;

    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns;
    end procedure tick;

    procedure check_at(a : natural; exp : integer; tag : string) is
    begin
      addr <= std_logic_vector(to_unsigned(a, ADDR_W));
      tick;
      got := to_integer(unsigned(dout));
      if got /= exp then
        errors := errors + 1;
        if errors <= 8 then
          report "FAIL: " & tag & " addr " & integer'image(a) &
                 " got " & integer'image(got) & ", expected " & integer'image(exp)
            severity error;
        end if;
      end if;
    end procedure check_at;

  begin
    rst <= '1';
    tick;
    if to_integer(unsigned(dout)) /= 0 then
      report "FAIL: ROM output not cleared by synchronous reset" severity error;
      errors := errors + 1;
    end if;
    rst <= '0';

    file_open(f, resolved_path(MEM_FILE), read_mode);
    for i in 0 to MEM_DEPTH - 1 loop
      exit when endfile(f);
      readline(f, ln);
      read(ln, hs);
      expected := hex_byte(hs);
      check_at(i, expected, "full memory sweep");
    end loop;
    file_close(f);

    -- Out-of-range addresses read as 0x00 (ADDR_W=16 covers 0..65535).
    check_at(MEM_DEPTH, 0, "out of range");
    check_at(MAX_ADDR, 0, "last address space location");

    -- Re-check the boundaries after the sweep (data must be reproducible).
    check_at(0, to_integer(unsigned(TEMPLATES(0)(0))), "first byte");
    check_at(256, to_integer(unsigned(TEMPLATES(1)(0))), "second template");
    check_at(MEM_DEPTH - 1,
             to_integer(unsigned(TEMPLATES(TEMPLATES_N - 1)(IMG_PIXELS - 1))),
             "last byte");

    assert errors = 0
      report "FAIL: template_rom mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: template_rom swept " & integer'image(MEM_DEPTH) &
           " addresses against " & MEM_FILE & ", 0 mismatches"
      severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_check;

end architecture sim;
