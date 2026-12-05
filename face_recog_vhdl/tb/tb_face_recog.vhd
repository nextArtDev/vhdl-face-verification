--------------------------------------------------------------------------------
-- tb_face_recog.vhd
--
-- Self-checking VHDL-93 testbench for PHASE 6 (full system).
--
-- Feeds all 10 images (img00.hex .. img09.hex, 4096 hex bytes each, raster
-- order) through face_recog_top.  For every image it:
--   1. waits for busy = '0' (start/busy handshake precondition),
--   2. presents img_index_i with img_index_valid and pulses start for one
--      cycle, then checks that busy asserts,
--   3. streams all 4096 pixels with pixel_valid,
--   4. waits for busy to fall and prints one line of the classification table:
--        image | best_id (face_id) | distance | match_flag
--      and checks that
--        * face_id equals the input image index (the gallery self-match),
--        * match_flag = '1' for the three "your_face" images (img00..img02).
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
use work.template_rom.all;   -- TEMP DEBUG

entity tb_face_recog is
  generic (
    IMG_DIR : string := "images"
  );
end entity tb_face_recog;

architecture sim of tb_face_recog is

  constant CLK_HALF : time := 5 ns;                       -- 100 MHz clock

  signal clk   : std_logic := '0';
  signal rst_n : std_logic := '0';

  -- DUT inputs.
  signal pixel_i         : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal pixel_valid     : std_logic := '0';
  signal img_index_valid : std_logic := '0';
  signal img_index_i     : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal start           : std_logic := '0';

  -- DUT outputs.
  signal busy       : std_logic := '0';
  signal match_flag : std_logic := '0';
  signal face_id    : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal distance_o : std_logic_vector(15 downto 0) := (others => '0');
  signal dbg_hist   : std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0) := (others => '0');  -- TEMP DEBUG
  signal dbg_code   : std_logic_vector(7 downto 0) := (others => '0');  -- TEMP DEBUG
  signal dbg_cv     : std_logic := '0';                                 -- TEMP DEBUG
  signal dbg_pix    : std_logic_vector(PIXEL_W-1 downto 0) := (others => '0'); -- TEMP DEBUG
  signal dbg_addr   : std_logic_vector(11 downto 0) := (others => '0'); -- TEMP DEBUG
  signal dbg_ext    : std_logic := '0';                                 -- TEMP DEBUG

  -- Checker / progress signals (kept as signals so they appear in the VCD).
  signal result_count   : integer := 0;
  signal mismatch_count : integer := 0;
  signal pixel_count_tb : integer := 0;
  signal images_done    : std_logic := '0';

  ----------------------------------------------------------------------------
  -- Hex conversion helpers.
  ----------------------------------------------------------------------------
  function hex_nibble(c : character) return integer is
  begin
    case c is
      when '0' to '9' => return character'pos(c) - character'pos('0');
      when 'A' to 'F' => return character'pos(c) - character'pos('A') + 10;
      when 'a' to 'f' => return character'pos(c) - character'pos('a') + 10;
      when others     => return -1;
    end case;
  end function hex_nibble;

  function hex2byte(s : string) return integer is
    variable hi : integer := 0;
    variable lo : integer := 0;
  begin
    hi := hex_nibble(s(s'left));
    lo := hex_nibble(s(s'left + 1));
    assert hi >= 0 and lo >= 0
      report "tb_face_recog: invalid hex byte in image file"
      severity failure;
    return hi * 16 + lo;
  end function hex2byte;

  function dec_digit(n : natural) return character is
  begin
    assert n < 10
      report "tb_face_recog: image index out of range"
      severity failure;
    return character'val(character'pos('0') + n);
  end function dec_digit;

  function class_label(idx : natural) return string is
  begin
    if idx < 3 then
      return "your_face";
    else
      return "other    ";
    end if;
  end function class_label;

begin

  clk <= not clk after CLK_HALF;

  dut : entity work.face_recog_top(rtl)
    port map (
      clk              => clk,
      rst_n            => rst_n,
      pixel_i          => pixel_i,
      pixel_valid      => pixel_valid,
      img_index_valid  => img_index_valid,
      img_index_i      => img_index_i,
      start            => start,
      busy             => busy,
      match_flag       => match_flag,
      face_id          => face_id,
      distance_o       => distance_o,
      debug_hist_o     => dbg_hist,
      debug_code_o     => dbg_code,
      debug_code_valid => dbg_cv,
      debug_pix_o      => dbg_pix,
      debug_addr_o     => dbg_addr,
      debug_extract_o  => dbg_ext
    );

  -- TEMP DEBUG: dump the pixel stream into feature_lbp during EXTRACT.
  p_dump_pix : process(clk, rst_n)
    file pf : text;
    variable ln : line;
    variable opened : boolean := false;
  begin
    if rst_n = '0' then
      opened := false;
    elsif rising_edge(clk) then
      if state_debug = "011" then
        if not opened then
          file_open(pf, "tb/dbg_pix.txt", append_mode);
          opened := true;
        end if;
        write(ln, result_count);
        write(ln, to_integer(unsigned(dbg_addr)));
        write(ln, to_integer(unsigned(dbg_pix)));
        writeline(pf, ln);
      elsif opened then
        file_close(pf);
        opened := false;
      end if;
    end if;
  end process;

  -- TEMP DEBUG: dump every LBP code produced by the top-level pipeline.
  p_dump_codes : process(clk, rst_n)
    file cf : text;
    variable ln : line;
    variable opened : boolean := false;
  begin
    if rst_n = '0' then
      opened := false;
    elsif rising_edge(clk) then
      if dbg_cv = '1' then
        if not opened then
          file_open(cf, "tb/dbg_top_codes.txt", write_mode);
          opened := true;
        end if;
        write(ln, to_integer(unsigned(dbg_code)));
        writeline(cf, ln);
      elsif busy = '0' and opened then
        file_close(cf);
        opened := false;
      end if;
    end if;
  end process;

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

  ----------------------------------------------------------------------------
  -- Stimulus: one complete start/busy handshake and one full image per file.
  ----------------------------------------------------------------------------
  p_stim : process(clk, rst_n)

    file f        : text;
    variable ln   : line;
    variable hs   : string(1 to 2);
    variable v    : integer := 0;
    variable img_i  : integer range 0 to NUM_IMAGES   := 0;
    variable pix_i  : integer range 0 to IMG_PIXELS   := 0;
    variable phase  : integer range 0 to 4            := 0;
    variable fname  : string(1 to IMG_DIR'length + 10);

  begin
    if rst_n = '0' then
      pixel_valid     <= '0';
      img_index_valid <= '0';
      img_index_i     <= (others => '0');
      start           <= '0';
      img_i     := 0;
      pix_i     := 0;
      phase     := 0;
      images_done    <= '0';
      pixel_count_tb <= 0;

    elsif rising_edge(clk) then

      case phase is

        when 0 =>
          pixel_valid     <= '0';
          start           <= '0';
          img_index_valid <= '0';
          if busy = '0' then
            phase := 1;
          end if;

        when 1 =>
          assert busy = '0'
            report "HANDSHAKE ERROR: start asserted while busy = '1'"
            severity error;
          img_index_i     <= std_logic_vector(to_unsigned(img_i, ID_W));
          img_index_valid <= '1';
          start           <= '1';
          pixel_valid     <= '0';

          fname := IMG_DIR & "\img" &
                   dec_digit(img_i / 10) & dec_digit(img_i mod 10) & ".hex";
          report "tb_face_recog: starting image " & fname severity note;
          file_open(f, fname, read_mode);
          pix_i := 0;
          phase := 2;

        when 2 =>
          if pix_i = 1 then
            assert busy = '1'
              report "HANDSHAKE ERROR: busy did not assert after start"
              severity error;
          end if;

          readline(f, ln);
          read(ln, hs);
          v := hex2byte(hs);
          pixel_i     <= std_logic_vector(to_unsigned(v, PIXEL_W));
          pixel_valid <= '1';
          pix_i       := pix_i + 1;
          pixel_count_tb <= pixel_count_tb + 1;

          if pix_i = IMG_PIXELS then
            file_close(f);
            phase := 3;
          end if;

        when 3 =>
          pixel_valid     <= '0';
          start           <= '0';
          img_index_valid <= '0';
          if busy = '0' then
            if img_i = NUM_IMAGES - 1 then
              images_done <= '1';
              phase := 4;
            else
              img_i := img_i + 1;
              phase := 0;
            end if;
          end if;

        when 4 =>
          pixel_valid     <= '0';
          start           <= '0';
          img_index_valid <= '0';

      end case;

    end if;
  end process p_stim;

  ----------------------------------------------------------------------------
  -- Checker: busy falling edge = one completed result.  Print the per-image
  -- classification table and verify gallery identification + positive class.
  ----------------------------------------------------------------------------
  p_check : process(clk, rst_n)

    variable prev_busy        : std_logic := '0';
    variable mismatch_reports : integer := 0;
    variable mf               : string(1 to 1) := "0";
    variable dbg_bins         : integer := 0;   -- TEMP DEBUG
    variable dbg_shown        : integer := 0;   -- TEMP DEBUG

  begin
    if rst_n = '0' then
      prev_busy        := '0';
      mismatch_reports := 0;
      result_count     <= 0;
      mismatch_count   <= 0;
      report "tb_face_recog: image  | best_id | distance | match_flag | class"
        severity note;
      report "tb_face_recog: -------+---------+----------+------------+----------"
        severity note;

    elsif rising_edge(clk) then

      if prev_busy = '1' and busy = '0' then
        result_count <= result_count + 1;

        -- The gallery contains the image itself, so every image must identify
        -- as its own index with distance 0 (unique self-match).
        if face_id /= std_logic_vector(to_unsigned(result_count, ID_W)) then
          mismatch_count <= mismatch_count + 1;
          if mismatch_reports < 3 then
            report "RESULT MISMATCH #" & integer'image(result_count + 1) &
                   ": face_id=" & integer'image(to_integer(unsigned(face_id))) &
                   ", expected=" & integer'image(result_count)
              severity error;
            mismatch_reports := mismatch_reports + 1;
          end if;
        end if;

        -- Acceptance: all three "your_face" images must be verified.
        if result_count < 3 then
          if match_flag /= '1' then
            mismatch_count <= mismatch_count + 1;
            if mismatch_reports < 3 then
              report "RESULT MISMATCH #" & integer'image(result_count + 1) &
                     ": your_face image did not set match_flag"
                severity error;
              mismatch_reports := mismatch_reports + 1;
            end if;
          end if;
        end if;

        if match_flag = '1' then
          mf := "1";
        else
          mf := "0";
        end if;

        report "tb_face_recog: img" &
               dec_digit(result_count / 10) & dec_digit(result_count mod 10) &
               "    |     " & integer'image(to_integer(unsigned(face_id))) &
               "    | " & integer'image(to_integer(unsigned(distance_o))) &
               "      |     " & mf & "      | " & class_label(result_count)
          severity note;

        -- TEMP DEBUG: histogram bin mismatches between live feature and ROM.
        dbg_bins := 0;
        for b in 0 to LBP_BINS - 1 loop
          if dbg_hist((b + 1) * FEATURE_W - 1 downto b * FEATURE_W) /=
             REF_FEATURE_ROM(result_count)(b) then
            dbg_bins := dbg_bins + 1;
          end if;
        end loop;
        report "DEBUG img" & integer'image(result_count) &
               ": differing bins = " & integer'image(dbg_bins)
          severity note;
        dbg_shown := 0;
        for b in 0 to LBP_BINS - 1 loop
          if dbg_shown < 12 and
             dbg_hist((b + 1) * FEATURE_W - 1 downto b * FEATURE_W) /=
             REF_FEATURE_ROM(result_count)(b) then
            report "   bin " & integer'image(b) & " live=" &
                   integer'image(to_integer(unsigned(
                     dbg_hist((b + 1) * FEATURE_W - 1 downto b * FEATURE_W)))) &
                   " rom=" & integer'image(to_integer(unsigned(REF_FEATURE_ROM(result_count)(b))))
              severity note;
            dbg_shown := dbg_shown + 1;
          end if;
        end loop;
      end if;

      prev_busy := busy;

    end if;
  end process p_check;

  ----------------------------------------------------------------------------
  -- Final verdict.
  ----------------------------------------------------------------------------
  p_finish : process(clk, rst_n)
    variable tail : integer range 0 to 3 := 0;
  begin
    if rst_n = '0' then
      tail := 0;
    elsif rising_edge(clk) then
      if tail = 0 then
        if images_done = '1' then
          tail := 1;
        end if;
      elsif tail < 3 then
        tail := tail + 1;
      else
        assert result_count = NUM_IMAGES
          report "WRONG RESULT COUNT: got " & integer'image(result_count) &
                 ", expected " & integer'image(NUM_IMAGES)
          severity failure;
        assert mismatch_count = 0
          report "RESULT MISMATCHES: " & integer'image(mismatch_count)
          severity failure;
        assert pixel_count_tb = NUM_IMAGES * IMG_PIXELS
          report "WRONG PIXEL COUNT: got " & integer'image(pixel_count_tb) &
                 ", expected " & integer'image(NUM_IMAGES * IMG_PIXELS)
          severity failure;
        report "tb_face_recog: checked " & integer'image(result_count) &
               " results, " & integer'image(mismatch_count) & " mismatches, " &
               integer'image(pixel_count_tb) & " pixels"
          severity note;
        assert false report "SIM OK" severity failure;
      end if;
    end if;
  end process p_finish;

end architecture sim;
