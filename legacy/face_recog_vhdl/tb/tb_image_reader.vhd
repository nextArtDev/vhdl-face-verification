--------------------------------------------------------------------------------
-- tb_image_reader.vhd
--
-- PHASE 2 testbench, REFACTORED FOR PHASE 7.
--
-- Hex parsing, file-name construction and label handling now live in the
-- reusable package tb/pkg_tb_image.vhd; the pixel-streaming FSM lives in the
-- reusable component tb/image_reader.vhd.  This testbench only orchestrates
-- the 10 images and checks that echo_dut sends every pixel back unchanged.
--
-- Simulation ends with the required:
--     assert false report "SIM OK" severity failure;
-- (deliberately NOT std.env.stop, which is VHDL-2008 only).
--
-- VHDL-93 subset: explicit sensitivity lists on every process; file I/O is
-- confined to testbench files (tb/), never in synthesizable RTL (src/).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.pkg_face.all;
use work.pkg_tb_image.all;

entity tb_image_reader is
  generic (
    IMG_DIR : string := "images"
  );
end entity tb_image_reader;

architecture sim of tb_image_reader is

  constant CLK_HALF    : time := 5 ns;                        -- 100 MHz clock
  constant TOTAL_PIXELS : natural := NUM_IMAGES * IMG_PIXELS; -- 10 * 4096

  signal clk   : std_logic := '0';
  signal rst_n : std_logic := '0';

  -- Shared image-reader interface.
  signal r_start   : std_logic := '0';
  signal r_index   : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal r_pixel   : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal r_valid   : std_logic := '0';
  signal r_done    : std_logic := '0';
  signal r_busy    : std_logic := '0';
  signal all_done  : std_logic := '0';

  -- echo_dut outputs.
  signal echo_o     : std_logic_vector(PIXEL_W - 1 downto 0);
  signal echo_valid : std_logic;

  -- Checker results (kept as signals so they show up in the VCD).
  signal pixel_count    : integer := 0;
  signal mismatch_count : integer := 0;

begin

  clk <= not clk after CLK_HALF;

  ------------------------------------------------------------------------------
  -- Reusable image reader: one imgNN.hex per start pulse.
  ------------------------------------------------------------------------------
  u_reader : entity work.image_reader(rtl)
    generic map (IMG_DIR => IMG_DIR)
    port map (
      clk         => clk,
      rst_n       => rst_n,
      start       => r_start,
      img_index_i => r_index,
      pixel_o     => r_pixel,
      pixel_valid => r_valid,
      img_done    => r_done,
      busy        => r_busy
    );

  ------------------------------------------------------------------------------
  -- Device under test: minimal synchronous echo.
  ------------------------------------------------------------------------------
  dut : entity work.echo_dut(rtl)
    port map (
      clk         => clk,
      rst_n       => rst_n,
      pixel_i     => r_pixel,
      pixel_valid => r_valid,
      echo_o      => echo_o,
      echo_valid  => echo_valid
    );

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
  -- Drive one start pulse per image (0..9) whenever the reader is idle.
  ------------------------------------------------------------------------------
  p_drive : process(clk, rst_n)
    variable img_i : integer range 0 to NUM_IMAGES := 0;
    variable phase : integer range 0 to 3 := 0;
  begin
    if rst_n = '0' then
      r_start  <= '0';
      r_index  <= (others => '0');
      all_done <= '0';
      img_i := 0;
      phase := 0;

    elsif rising_edge(clk) then
      case phase is
        when 0 =>
          if r_busy = '0' then
            r_index <= std_logic_vector(to_unsigned(img_i, ID_W));
            r_start <= '1';
            phase := 1;
          end if;
        when 1 =>
          r_start <= '0';
          phase := 2;
        when 2 =>
          if r_busy = '0' then
            if img_i = NUM_IMAGES - 1 then
              all_done <= '1';
              phase := 3;
            else
              img_i := img_i + 1;
              phase := 0;
            end if;
          end if;
        when 3 =>
          all_done <= '0';
      end case;
    end if;
  end process p_drive;

  ------------------------------------------------------------------------------
  -- Checker: the DUT echoes a pixel one clock after it was sent.
  ------------------------------------------------------------------------------
  p_check : process(clk, rst_n)
    variable expected         : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
    variable mismatch_reports : integer := 0;
  begin
    if rst_n = '0' then
      expected         := (others => '0');
      mismatch_reports := 0;
      mismatch_count   <= 0;
      pixel_count      <= 0;

    elsif rising_edge(clk) then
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

      if r_valid = '1' then
        expected := r_pixel;
      end if;
    end if;
  end process p_check;

  ------------------------------------------------------------------------------
  -- Final verdict.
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
