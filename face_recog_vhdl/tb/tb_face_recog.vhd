--------------------------------------------------------------------------------
-- tb_face_recog.vhd
--
-- PHASE 7: complete self-checking verification of the 10-image gallery.
--
-- Uses the reusable tb/image_reader.vhd component and tb/pkg_tb_image.vhd
-- package (deliverable 1).  For each of the 10 images it:
--   * performs the start/busy handshake with face_recog_top,
--   * streams all 4096 pixels from imgNN.hex through the reader,
--   * collects (match_flag, face_id = best_id, min_distance),
--   * checks face_id against the image index and match_flag against the
--     class label read from images/labels.txt.
--
-- After the run it:
--   * writes sim/results.csv with columns image,label,best_id,distance,match,
--   * prints a formatted console table,
--   * performs a THRESHOLD SWEEP over a sensible range, printing accuracy,
--     false-accept and false-reject for every candidate threshold,
--   * asserts that the selected threshold (150) gives 100% accuracy with
--     zero false accepts and zero false rejects,
--   * ends with assert false report "SIM OK" severity failure.
--
-- VHDL-93 subset: explicit sensitivity lists on every process; file I/O is
-- confined to testbench files (tb/), never in synthesizable RTL (src/).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.pkg_face.all;
use work.pkg_tb_image.all;

entity tb_face_recog is
  generic (
    IMG_DIR      : string := "images";
    LABEL_FILE   : string := "images/labels.txt";
    RESULTS_FILE : string := "sim/results.csv"
  );
end entity tb_face_recog;

architecture sim of tb_face_recog is

  constant CLK_HALF : time := 5 ns;                       -- 100 MHz clock

  -- Selected threshold: must equal face_recog_top's THRESHOLD_G generic.
  constant CHOSEN_THRESHOLD : natural := 150;

  -- Threshold sweep candidates (L1 histogram-distance units).
  constant SWEEP_N : natural := 13;
  type threshold_array_t is array (0 to SWEEP_N - 1) of natural;
  constant SWEEP_T : threshold_array_t :=
    (0, 50, 100, 150, 200, 250, 300, 500, 1000, 1500, 2000, 3000, 4000);

  -- Labels read once at elaboration from images/labels.txt.
  constant LABELS : label_array_t := read_labels(LABEL_FILE);

  signal clk   : std_logic := '0';
  signal rst_n : std_logic := '0';

  -- Shared image-reader interface.
  signal r_start   : std_logic := '0';
  signal r_index   : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal r_pixel   : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal r_valid   : std_logic := '0';
  signal r_done    : std_logic := '0';
  signal r_busy    : std_logic := '0';

  -- DUT inputs / outputs.
  signal pixel_i         : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal pixel_valid     : std_logic := '0';
  signal img_index_valid : std_logic := '0';
  signal img_index_i     : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal start           : std_logic := '0';
  signal busy            : std_logic := '0';
  signal match_flag      : std_logic := '0';
  signal face_id         : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal distance_o      : std_logic_vector(15 downto 0) := (others => '0');

  -- Collected results for the 10 images.
  type distance_array_t is array (0 to NUM_IMAGES - 1) of natural;
  signal res_distance : distance_array_t := (others => 0);
  signal res_best     : distance_array_t := (others => 0);
  signal res_match    : std_logic_vector(0 to NUM_IMAGES - 1) := (others => '0');

  -- Checker / progress signals (kept as signals so they appear in the VCD).
  signal result_count   : integer := 0;
  signal mismatch_count : integer := 0;
  signal pixel_count_tb : integer := 0;
  signal images_done    : std_logic := '0';

  function img_name(idx : natural) return string is
  begin
    return "img" & dec_digit(idx / 10) & dec_digit(idx mod 10);
  end function img_name;

  function flag_char(f : std_logic) return string is
  begin
    if f = '1' then
      return "1";
    else
      return "0";
    end if;
  end function flag_char;

begin

  clk <= not clk after CLK_HALF;

  ----------------------------------------------------------------------------
  -- Reusable image reader (refactored from tb_image_reader.vhd).
  ----------------------------------------------------------------------------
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

  dut : entity work.face_recog_top(rtl)
    generic map (THRESHOLD_G => CHOSEN_THRESHOLD)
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
      distance_o       => distance_o
    );

  -- The reader's registered pixel stream drives the DUT directly.
  pixel_i     <= r_pixel;
  pixel_valid <= r_valid;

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
  -- Stimulus: start reader and DUT together, wait for the image, then result.
  --   phase 0 = idle / issue start, 1 = deassert start,
  --   2 = wait for reader img_done, 3 = wait for DUT result, 4 = finished.
  ----------------------------------------------------------------------------
  p_stim : process(clk, rst_n)
    variable img_i : integer range 0 to NUM_IMAGES   := 0;
    variable phase : integer range 0 to 4           := 0;
  begin
    if rst_n = '0' then
      r_start         <= '0';
      r_index         <= (others => '0');
      start           <= '0';
      img_index_valid <= '0';
      images_done     <= '0';
      pixel_count_tb  <= 0;
      img_i := 0;
      phase := 0;

    elsif rising_edge(clk) then

      if r_valid = '1' then
        pixel_count_tb <= pixel_count_tb + 1;
      end if;

      case phase is
        when 0 =>
          r_start         <= '0';
          start           <= '0';
          img_index_valid <= '0';
          if busy = '0' and r_busy = '0' then
            r_index         <= std_logic_vector(to_unsigned(img_i, ID_W));
            img_index_i     <= std_logic_vector(to_unsigned(img_i, ID_W));
            r_start         <= '1';
            start           <= '1';
            img_index_valid <= '1';
            phase := 1;
          end if;

        when 1 =>
          r_start         <= '0';
          start           <= '0';
          img_index_valid <= '0';
          phase := 2;

        when 2 =>
          if r_done = '1' then
            phase := 3;
          end if;

        when 3 =>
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
          r_start         <= '0';
          start           <= '0';
          img_index_valid <= '0';
      end case;
    end if;
  end process p_stim;

  ----------------------------------------------------------------------------
  -- Checker: busy falling edge = one completed result.  Collect the result,
  -- verify identification and verify the class against images/labels.txt.
  ----------------------------------------------------------------------------
  p_check : process(clk, rst_n)
    variable prev_busy        : std_logic := '0';
    variable mismatch_reports : integer := 0;
    variable expected         : std_logic := '0';
  begin
    if rst_n = '0' then
      prev_busy        := '0';
      mismatch_reports := 0;
      result_count     <= 0;
      mismatch_count   <= 0;
      report "tb_face_recog: image    label         best_id  distance  match"
        severity note;
      report "tb_face_recog: -------  ------------  -------  --------  -----"
        severity note;

    elsif rising_edge(clk) then

      if prev_busy = '1' and busy = '0' then
        result_count <= result_count + 1;
        res_distance(result_count) <= to_integer(unsigned(distance_o));
        res_best(result_count)     <= to_integer(unsigned(face_id));
        res_match(result_count)    <= match_flag;

        -- Identification: the nearest of the 10 stored references is itself.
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

        -- Verification: expected class comes from images/labels.txt.
        if is_your_face(LABELS(result_count)) then
          expected := '1';
        else
          expected := '0';
        end if;
        if match_flag /= expected then
          mismatch_count <= mismatch_count + 1;
          if mismatch_reports < 3 then
            report "RESULT MISMATCH #" & integer'image(result_count + 1) &
                   ": match_flag=" & flag_char(match_flag) &
                   ", expected=" & flag_char(expected) &
                   " from labels.txt"
              severity error;
            mismatch_reports := mismatch_reports + 1;
          end if;
        end if;

        report "tb_face_recog: " &
               pad_text(img_name(result_count), 8) &
               pad_text(trim_text(LABELS(result_count)), 13) &
               pad_text(integer'image(to_integer(unsigned(face_id))), 9) &
               pad_text(integer'image(to_integer(unsigned(distance_o))), 10) &
               flag_char(match_flag)
          severity note;
      end if;

      prev_busy := busy;
    end if;
  end process p_check;

  ----------------------------------------------------------------------------
  -- Final verdict: CSV, formatted table, threshold sweep and assertions.
  ----------------------------------------------------------------------------
  p_finish : process(clk, rst_n)

    file cf        : text;
    variable ln    : line;
    variable tail  : integer range 0 to 3 := 0;
    variable correct, fa, fr, acc_pct : integer := 0;
    variable expected, predicted : std_logic := '0';
    variable sel_txt : string(1 to 17) := (others => ' ');
    variable found   : boolean := false;

    procedure sweep_one(t : in natural;
                        correct_o : out integer;
                        fa_o : out integer;
                        fr_o : out integer) is
      variable c, a, r : integer := 0;
      variable e, p : std_logic := '0';
    begin
      c := 0; a := 0; r := 0;
      for i in 0 to NUM_IMAGES - 1 loop
        if is_your_face(LABELS(i)) then e := '1'; else e := '0'; end if;
        if res_distance(i) < t then p := '1'; else p := '0'; end if;
        if e = p then
          c := c + 1;
        elsif e = '0' and p = '1' then
          a := a + 1;
        else
          r := r + 1;
        end if;
      end loop;
      correct_o := c;
      fa_o := a;
      fr_o := r;
    end procedure sweep_one;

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

        -- Validate the label file contents before using them for self-checks.
        for i in 0 to NUM_IMAGES - 1 loop
          assert is_your_face(LABELS(i)) or trim_text(LABELS(i)) = "other"
            report "LABEL READ ERROR for image " & integer'image(i)
            severity failure;
        end loop;

        ----------------------------------------------------------------------
        -- sim/results.csv
        ----------------------------------------------------------------------
        file_open(cf, RESULTS_FILE, write_mode);
        write(ln, string'("image,label,best_id,distance,match"));
        writeline(cf, ln);
        for i in 0 to NUM_IMAGES - 1 loop
          write(ln, img_name(i));
          write(ln, character'(','));
          write(ln, trim_text(LABELS(i)));
          write(ln, ',');
          write(ln, res_best(i));
          write(ln, ',');
          write(ln, res_distance(i));
          write(ln, ',');
          write(ln, flag_char(res_match(i)));
          writeline(cf, ln);
        end loop;
        file_close(cf);

        report "tb_face_recog: wrote " & RESULTS_FILE &
               " (1 header + " & integer'image(NUM_IMAGES) & " rows)"
          severity note;

        ----------------------------------------------------------------------
        -- Formatted console table (final results).
        ----------------------------------------------------------------------
        report "tb_face_recog: === CLASSIFICATION TABLE ===" severity note;
        report "tb_face_recog: image    label         best_id  distance  match"
          severity note;
        report "tb_face_recog: -------  ------------  -------  --------  -----"
          severity note;
        for i in 0 to NUM_IMAGES - 1 loop
          report "tb_face_recog: " &
                 pad_text(img_name(i), 8) &
                 pad_text(trim_text(LABELS(i)), 13) &
                 pad_text(integer'image(res_best(i)), 9) &
                 pad_text(integer'image(res_distance(i)), 10) &
                 flag_char(res_match(i))
            severity note;
        end loop;

        ----------------------------------------------------------------------
        -- Threshold sweep (recomputed from the measured, T-independent
        -- distances).  FA = other classified as your_face; FR = opposite.
        ----------------------------------------------------------------------
        report "tb_face_recog: === THRESHOLD SWEEP ===" severity note;
        report "tb_face_recog: threshold   accuracy   false_accept  false_reject"
          severity note;
        for t_i in 0 to SWEEP_N - 1 loop
          sweep_one(SWEEP_T(t_i), correct, fa, fr);
          acc_pct := correct * 100 / NUM_IMAGES;
          sel_txt := (others => ' ');
          if SWEEP_T(t_i) = CHOSEN_THRESHOLD then
            sel_txt := pad_text("<-- selected", 17);
          end if;
          report "tb_face_recog: " &
                 pad_text(integer'image(SWEEP_T(t_i)), 12) &
                 pad_text(integer'image(acc_pct) & "%", 11) &
                 pad_text(integer'image(fa), 15) &
                 pad_text(integer'image(fr), 8) & sel_txt
            severity note;
        end loop;

        -- The chosen threshold must be one of the swept candidates and must
        -- classify every gallery image correctly against labels.txt.
        found := false;
        for t_i in 0 to SWEEP_N - 1 loop
          if SWEEP_T(t_i) = CHOSEN_THRESHOLD then
            found := true;
          end if;
        end loop;
        assert found
          report "SWEEP TABLE does not contain the selected threshold"
          severity failure;
        sweep_one(CHOSEN_THRESHOLD, correct, fa, fr);
        assert correct = NUM_IMAGES
          report "SELECTED THRESHOLD accuracy error: " & integer'image(correct) &
                 " / " & integer'image(NUM_IMAGES)
          severity failure;
        assert fa = 0
          report "SELECTED THRESHOLD false accepts: " & integer'image(fa)
          severity failure;
        assert fr = 0
          report "SELECTED THRESHOLD false rejects: " & integer'image(fr)
          severity failure;

        report "tb_face_recog: chosen threshold=" &
               integer'image(CHOSEN_THRESHOLD) &
               ", accuracy=" & integer'image(correct * 100 / NUM_IMAGES) &
               "%, false_accept=" & integer'image(fa) &
               ", false_reject=" & integer'image(fr)
          severity note;
        report "tb_face_recog: checked " & integer'image(result_count) &
               " results, " & integer'image(mismatch_count) & " mismatches, " &
               integer'image(pixel_count_tb) & " pixels"
          severity note;
        assert false report "SIM OK" severity failure;
      end if;
    end if;
  end process p_finish;

end architecture sim;
