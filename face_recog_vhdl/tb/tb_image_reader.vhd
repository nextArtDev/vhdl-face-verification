--------------------------------------------------------------------------------
-- tb_image_reader.vhd
--
-- Self-checking VHDL-93 testbench for PHASE 2.
--
-- Reads the 10 hex image files produced by Phase 1 (img00.hex .. img09.hex,
-- 4096 uppercase hex bytes each, raster order) with textio, and drives one
-- pixel per clock into echo_dut.  Every echoed pixel is compared with the
-- pixel that was sent.  The testbench also exposes the reader control signals
-- pixel_valid, img_index_o, img_done and all_done for waveform inspection.
--
-- Simulation ends with the required:
--     assert false report "SIM OK" severity failure;
-- (deliberately NOT std.env.stop, which is VHDL-2008 only).
--
-- VHDL-93 subset: explicit sensitivity lists on every process; file I/O is
-- confined to this testbench (tb/), never in synthesizable RTL (src/).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.pkg_face.all;

entity tb_image_reader is
  generic (
    -- Directory that holds img00.hex .. img09.hex.  run_sim.ps1 sets the
    -- working directory to the project root so the default "images" works.
    IMG_DIR : string := "images"
  );
end entity tb_image_reader;

architecture sim of tb_image_reader is

  constant CLK_HALF    : time := 5 ns;                       -- 100 MHz clock
  constant TOTAL_PIXELS : natural := NUM_IMAGES * IMG_PIXELS; -- 10 * 4096 = 40960

  signal clk         : std_logic := '0';
  signal rst_n       : std_logic := '0';

  -- Signals driven by the reader (also the DUT inputs).
  signal pixel_i     : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal pixel_valid : std_logic := '0';
  signal img_index_o : std_logic_vector(ID_W - 1 downto 0)     := (others => '0');
  signal img_done    : std_logic := '0';
  signal all_done    : std_logic := '0';

  -- DUT outputs.
  signal echo_o      : std_logic_vector(PIXEL_W - 1 downto 0);
  signal echo_valid  : std_logic;

  -- Checker results (kept as signals so they show up in the VCD).
  signal pixel_count    : integer := 0;
  signal mismatch_count : integer := 0;

  -- --------------------------------------------------------------------------
  -- Convert one hex character to its numeric value (-1 = invalid).
  -- --------------------------------------------------------------------------
  function hex_nibble(c : character) return integer is
  begin
    case c is
      when '0' to '9' => return character'pos(c) - character'pos('0');
      when 'A' to 'F' => return character'pos(c) - character'pos('A') + 10;
      when 'a' to 'f' => return character'pos(c) - character'pos('a') + 10;
      when others     => return -1;
    end case;
  end function hex_nibble;

  -- Read a two-character string such as "A7" into an integer byte value.
  function hex2byte(s : string) return integer is
    variable hi : integer := 0;
    variable lo : integer := 0;
  begin
    hi := hex_nibble(s(s'left));
    lo := hex_nibble(s(s'left + 1));
    assert hi >= 0 and lo >= 0
      report "tb_image_reader: invalid hex byte in image file"
      severity failure;
    return hi * 16 + lo;
  end function hex2byte;

  -- Decimal digit character for image index 0..9.
  function dec_digit(n : natural) return character is
  begin
    assert n < 10
      report "tb_image_reader: image index out of range"
      severity failure;
    return character'val(character'pos('0') + n);
  end function dec_digit;

begin

  -- Free-running clock (concurrent assignment: no sensitivity list needed).
  clk <= not clk after CLK_HALF;

  ------------------------------------------------------------------------------
  -- Device under test: minimal synchronous echo.
  ------------------------------------------------------------------------------
  dut : entity work.echo_dut(rtl)
    port map (
      clk         => clk,
      rst_n       => rst_n,
      pixel_i     => pixel_i,
      pixel_valid => pixel_valid,
      echo_o      => echo_o,
      echo_valid  => echo_valid
    );

  ------------------------------------------------------------------------------
  -- Reset generator: hold reset for the first three rising edges.
  ------------------------------------------------------------------------------
  p_reset : process(clk)
    variable cnt : integer range 0 to 2 := 0;
  begin
    if rising_edge(clk) then
      if cnt < 2 then
        cnt   := cnt + 1;
        rst_n <= '0';
      else
        rst_n <= '1';
      end if;
    end if;
  end process p_reset;

  ------------------------------------------------------------------------------
  -- Image reader / stimulus: one pixel per clock, raster order, 10 files.
  -- States: 0 = open next file, 1 = send pixels, 2 = end of image, 3 = finished.
  ------------------------------------------------------------------------------
  p_reader : process(clk, rst_n)

    file f        : text;
    variable ln   : line;
    variable hs   : string(1 to 2);
    variable v    : integer := 0;
    variable img_i : integer range 0 to NUM_IMAGES  := 0;
    variable pix_i : integer range 0 to IMG_PIXELS  := 0;
    variable state : integer range 0 to 3          := 0;
    variable fname : string(1 to IMG_DIR'length + 10);

  begin
    if rst_n = '0' then
      pixel_valid <= '0';
      img_index_o <= (others => '0');
      img_done    <= '0';
      all_done    <= '0';
      img_i  := 0;
      pix_i  := 0;
      state  := 0;
    elsif rising_edge(clk) then

      case state is

        when 0 =>                              -- open imgNN.hex
          fname := IMG_DIR & "\img" &
                   dec_digit(img_i / 10) & dec_digit(img_i mod 10) & ".hex";
          report "tb_image_reader: reading " & fname severity note;
          file_open(f, fname, read_mode);
          img_index_o <= std_logic_vector(to_unsigned(img_i, ID_W));
          pix_i       := 0;
          pixel_valid <= '0';
          img_done    <= '0';
          state       := 1;

        when 1 =>                              -- drive one pixel this clock
          readline(f, ln);                     -- VHDL-93 textio
          read(ln, hs);                        -- e.g. "A7"
          v := hex2byte(hs);                   -- hex string -> integer byte
          pixel_i     <= std_logic_vector(to_unsigned(v, PIXEL_W));
          pixel_valid <= '1';
          img_done    <= '0';
          pix_i       := pix_i + 1;
          if pix_i = IMG_PIXELS then
            file_close(f);
            state := 2;
          end if;

        when 2 =>                              -- last pixel sent for this image
          pixel_valid <= '0';
          img_done    <= '1';
          img_i       := img_i + 1;
          if img_i = NUM_IMAGES then
            all_done <= '1';
            state    := 3;
          else
            state := 0;
          end if;

        when 3 =>                              -- one-cycle all_done pulse, then idle
          img_done    <= '0';
          all_done    <= '0';
          pixel_valid <= '0';

      end case;

    end if;
  end process p_reader;

  ------------------------------------------------------------------------------
  -- Checker: the DUT echoes a pixel one clock after it was sent, so keep the
  -- sent pixel in a local variable and compare it when echo_valid arrives.
  ------------------------------------------------------------------------------
  p_check : process(clk, rst_n)

    variable expected       : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
    variable mismatch_reports : integer := 0;

  begin
    if rst_n = '0' then
      expected       := (others => '0');
      mismatch_reports := 0;
      mismatch_count <= 0;
      pixel_count    <= 0;
    elsif rising_edge(clk) then

      -- Values here are those from the cycle just finished (pre-edge).
      if echo_valid = '1' then
        pixel_count <= pixel_count + 1;
        if echo_o /= expected then
          mismatch_count <= mismatch_count + 1;
          if mismatch_reports < 3 then
            report "PIXEL MISMATCH #" & integer'image(pixel_count + 1) &
                   ": sent=" & integer'image(to_integer(unsigned(expected))) &
                   " echo=" & integer'image(to_integer(unsigned(echo_o)))
              severity error;
            mismatch_reports := mismatch_reports + 1;
          end if;
        end if;
      end if;

      -- Remember the pixel sent this cycle for the next-cycle echo check.
      if pixel_valid = '1' then
        expected := pixel_i;
      end if;

    end if;
  end process p_check;

  ------------------------------------------------------------------------------
  -- Final verdict: wait a few clocks after all_done so the last echo has been
  -- checked, then assert the totals and end the simulation with "SIM OK".
  ------------------------------------------------------------------------------
  p_finish : process(clk, rst_n)
    variable tail : integer range 0 to 3 := 0;
  begin
    if rst_n = '0' then
      tail := 0;
    elsif rising_edge(clk) then
      if tail = 0 then
        if all_done = '1' then
          tail := 1;
        end if;
      elsif tail < 3 then
        tail := tail + 1;
      else
        assert pixel_count = TOTAL_PIXELS
          report "WRONG PIXEL COUNT: got " & integer'image(pixel_count) &
                 ", expected " & integer'image(TOTAL_PIXELS)
          severity failure;
        assert mismatch_count = 0
          report "PIXEL MISMATCHES: " & integer'image(mismatch_count)
          severity failure;
        report "tb_image_reader: checked " & integer'image(pixel_count) &
               " pixels, " & integer'image(mismatch_count) & " mismatches"
          severity note;
        assert false report "SIM OK" severity failure;
      end if;
    end if;
  end process p_finish;

end architecture sim;
