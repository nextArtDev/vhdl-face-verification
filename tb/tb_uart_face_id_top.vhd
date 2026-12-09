--------------------------------------------------------------------------------
-- tb_uart_face_id_top.vhd
--
-- End-to-end, self-checking VHDL-93 testbench for the optional serial demo.
-- It reads one held-out image with textio, pushes 0xA5 0x5A + 256 pixels into
-- uart_face_id_top bit by bit at 115200 baud, decodes the three ASCII reply
-- bytes from the UART transmitter, and checks the person ID on the LEDs and
-- on the two 7-segment displays. No VHDL-2008, no std.env, no file I/O outside
-- this testbench. Ends with the project's SIM OK failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_uart_face_id_top is
  generic (
    TEST_IMAGE : string := "data/test_images/s01_img06.txt";
    CLK_HZ_G   : positive := 50000000;
    BAUD_G     : positive := 115200
  );
end entity tb_uart_face_id_top;

architecture sim of tb_uart_face_id_top is

  constant CLK_PERIOD_C  : time := 20 ns;
  constant BIT_PERIOD_C  : time := (CLK_HZ_G / BAUD_G) * CLK_PERIOD_C;
  constant IMAGE_PIXELS_C : natural := 256;
  type int_array_t is array (0 to IMAGE_PIXELS_C - 1) of integer;

  signal clk   : std_logic := '0';
  signal rst   : std_logic := '0';
  signal rx    : std_logic := '1';
  signal tx    : std_logic := '1';
  signal led   : std_logic_vector(5 downto 0) := (others => '0');
  signal tens  : std_logic_vector(6 downto 0) := (others => '0');
  signal ones  : std_logic_vector(6 downto 0) := (others => '0');
  signal busy  : std_logic := '0';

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
    assert false report "tb_uart_face_id_top: cannot open " & name
      severity failure;
    return name;
  end function resolved_path;

  -- "s01_img06.txt" -> person 1. Independent of data/expected_labels.csv.
  function expected_person_of(name : string) return natural is
    variable base : string(1 to 64) := (others => ' ');
    variable b    : string(1 to 64) := (others => ' ');
  begin
    for i in base'range loop
      if i <= name'length then
        base(i) := name(name'left + i - 1);
      end if;
    end loop;
    b := base;                              -- keep ghdl 93c happy (no sharing)
    assert b(1) = 's' and b(4) = '_'
      report "tb_uart_face_id_top: unexpected image name " & name
      severity failure;
    return parse_dec(b(2 to 3));
  end function expected_person_of;

  function digit_seg(n : natural) return std_logic_vector is
  begin
    case n is
      when 0 => return "1111110";
      when 1 => return "0110000";
      when 2 => return "1101101";
      when 3 => return "1111001";
      when 4 => return "0110011";
      when 5 => return "1011011";
      when 6 => return "1011111";
      when 7 => return "1110000";
      when 8 => return "1111111";
      when others => return "1111011";
    end case;
  end function digit_seg;

begin

  clk <= not clk after CLK_PERIOD_C / 2;

  dut : entity work.uart_face_id_top(rtl)
    generic map (CLK_HZ_G => CLK_HZ_G, BAUD_G => BAUD_G)
    port map (clk => clk, rst => rst, rx_i => rx, tx_o => tx,
              led_o => led, seg_tens_o => tens, seg_ones_o => ones,
              busy_o => busy);

  p_run : process

    procedure send_frame(constant value : in std_logic_vector(7 downto 0);
                         signal line : out std_logic) is
    begin
      line <= '0';
      wait for BIT_PERIOD_C;
      for i in 0 to 7 loop
        line <= value(i);
        wait for BIT_PERIOD_C;
      end loop;
      line <= '1';
      wait for BIT_PERIOD_C;
    end procedure send_frame;

    file f_image : text;
    variable ln  : line;
    variable hs  : string(1 to 2);
    variable query : int_array_t;
    variable expected : natural := 0;
    variable got0, got1, got2 : std_logic_vector(7 downto 0) := (others => '0');
    variable errors : integer := 0;

  begin
    -- Read the image independently of the DUT.
    file_open(f_image, resolved_path(TEST_IMAGE), read_mode);
    for i in 0 to IMAGE_PIXELS_C - 1 loop
      readline(f_image, ln);
      read(ln, hs);
      query(i) := hex_byte(hs);
    end loop;
    file_close(f_image);
    expected := expected_person_of(basename(TEST_IMAGE));

    report "tb_uart_face_id_top: sending " & TEST_IMAGE & " (person " &
           integer'image(expected) & ") over simulated UART" severity note;

    rst <= '1';
    wait for 2 * CLK_PERIOD_C;
    wait until rising_edge(clk);
    rst <= '0';
    wait for 1 us;

    -- PC side: header + 256 pixel bytes.
    send_frame(x"A5", rx);
    send_frame(x"5A", rx);
    for i in 0 to IMAGE_PIXELS_C - 1 loop
      send_frame(std_logic_vector(to_unsigned(query(i), 8)), rx);
    end loop;

    -- FPGA side: wait for the first reply start bit, then decode three
    -- back-to-back frames (start at 10-bit boundaries).
    wait until tx = '0' for 5 ms;
    if tx /= '0' then
      errors := errors + 1;
      report "FAIL: no UART reply within 5 ms" severity error;
    else
      wait for BIT_PERIOD_C / 2;
      for i in 0 to 7 loop
        wait for BIT_PERIOD_C;
        got0(i) := tx;
      end loop;
      wait for 2 * BIT_PERIOD_C;            -- past stop bit to next start centre
      for i in 0 to 7 loop
        wait for BIT_PERIOD_C;
        got1(i) := tx;
      end loop;
      wait for 2 * BIT_PERIOD_C;            -- past stop bit to next start centre
      for i in 0 to 7 loop
        wait for BIT_PERIOD_C;
        got2(i) := tx;
      end loop;

      if got0 /= std_logic_vector(to_unsigned(48 + expected / 10, 8)) or
         got1 /= std_logic_vector(to_unsigned(48 + expected rem 10, 8)) or
         got2 /= x"0A" then
        errors := errors + 1;
        report "FAIL: UART reply is not person " & integer'image(expected) &
               " followed by LF; got " &
               integer'image(to_integer(unsigned(got0))) & ", " &
               integer'image(to_integer(unsigned(got1))) & ", " &
               integer'image(to_integer(unsigned(got2))) severity error;
      end if;

      wait until rising_edge(clk);
      wait for 1 ns;
      if led /= std_logic_vector(to_unsigned(expected, 6)) then
        errors := errors + 1;
        report "FAIL: LEDs show " &
               integer'image(to_integer(unsigned(led))) & ", expected " &
               integer'image(expected) severity error;
      end if;
      if tens /= digit_seg(expected / 10) or ones /= digit_seg(expected rem 10) then
        errors := errors + 1;
        report "FAIL: 7-segment digits wrong for person " &
               integer'image(expected) severity error;
      end if;
    end if;

    assert errors = 0
      report "FAIL: tb_uart_face_id_top mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: serial demo identified " & TEST_IMAGE & " as person " &
           integer'image(expected) & " on UART, LEDs and 7-segment" severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_run;

end architecture sim;
