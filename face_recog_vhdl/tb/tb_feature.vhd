--------------------------------------------------------------------------------
-- tb_feature.vhd
--
-- Self-checking VHDL-93 testbench for PHASE 5 feature extraction.
--
-- TEST VECTOR: a hand-checkable 8x8 "pyramid" (values 0..3):
--
--   y\x  0 1 2 3 4 5 6 7
--    0   0 0 0 0 0 0 0 0
--    1   0 1 1 1 1 1 1 0
--    2   0 1 2 2 2 2 1 0
--    3   0 1 2 3 3 2 1 0
--    4   0 1 2 3 3 2 1 0
--    5   0 1 2 2 2 2 1 0
--    6   0 1 1 1 1 1 1 0
--    7   0 0 0 0 0 0 0 0
--
-- HAND-COMPUTED SAD (reference template = constant 2):
--   row sums of |P - 2|:
--     16 + 10 + 6 + 8 + 8 + 6 + 10 + 16 = 80  (0x0050)
--   The SAD unit is asserted to output exactly x"0050".
--
-- HAND-COMPUTED LBP CODE OF ONE KNOWN 3x3 NEIGHBOURHOOD:
--   centre (2,3) = 2; neighbours TL,T,TR,R,BR,B,BL,L = 1,2,2,3,3,2,1,1
--   with bit=1 when neighbour >= centre:
--     0 1 1 1 1 1 0 0  =  0x7C  ("01111100")
--   The DUT exposes every code through code_o/code_valid_o; this testbench
--   checks the first window (centre (1,1) -> 0x1C) and the last window
--   (centre (6,6) -> 0xC1), and checks the complete hand-derived histogram:
--     0x07:3  0x1C:3  0x1F:6  0x70:3  0x7C:6  0xC1:3  0xC7:6  0xF1:6
--   (36 windows total; borders skipped).
--
-- Simulation ends with the project's required:
--     assert false report "SIM OK" severity failure;
-- (deliberately NOT std.env.stop, which is VHDL-2008 only).
--
-- VHDL-93 subset: explicit sensitivity lists; no file I/O (stimulus internal).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.pkg_face.all;

entity tb_feature is
end entity tb_feature;

architecture sim of tb_feature is

  constant CLK_HALF : time    := 5 ns;   -- 100 MHz clock
  constant W        : natural := 8;      -- test image width
  constant H        : natural := 8;      -- test image height
  constant N_PIX    : natural := W * H;  -- 64

  type img8_t is array (0 to N_PIX - 1) of natural;
  constant PAT : img8_t := (
     0, 0, 0, 0, 0, 0, 0, 0,
     0, 1, 1, 1, 1, 1, 1, 0,
     0, 1, 2, 2, 2, 2, 1, 0,
     0, 1, 2, 3, 3, 2, 1, 0,
     0, 1, 2, 3, 3, 2, 1, 0,
     0, 1, 2, 2, 2, 2, 1, 0,
     0, 1, 1, 1, 1, 1, 1, 0,
     0, 0, 0, 0, 0, 0, 0, 0
  );

  signal clk   : std_logic := '0';
  signal rst_n : std_logic := '0';

  -- Shared pixel stream / constant reference template.
  signal feed_idx : integer range 0 to N_PIX - 1 := 0;
  signal pix      : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal ref_pix  : std_logic_vector(PIXEL_W - 1 downto 0) := x"02";

  -- SAD DUT signals.
  signal sad_start : std_logic := '0';
  signal sad_done  : std_logic := '0';
  signal sad_o     : std_logic_vector(15 downto 0) := (others => '0');

  -- LBP DUT signals.
  signal lbp_start      : std_logic := '0';
  signal lbp_done       : std_logic := '0';
  signal lbp_hist       : std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0)
                          := (others => '0');
  signal lbp_code       : std_logic_vector(7 downto 0) := (others => '0');
  signal lbp_code_valid : std_logic := '0';
  signal code_count     : integer := 0;

  ----------------------------------------------------------------------------
  -- Extract histogram bin b from the packed output vector.
  ----------------------------------------------------------------------------
  function get_bin(hist_vec : std_logic_vector; b : natural)
    return std_logic_vector is
  begin
    return hist_vec((b + 1) * FEATURE_W - 1 downto b * FEATURE_W);
  end function get_bin;

  function hist_total(hist_vec : std_logic_vector) return natural is
    variable s : natural := 0;
  begin
    for b in 0 to LBP_BINS - 1 loop
      s := s + to_integer(unsigned(get_bin(hist_vec, b)));
    end loop;
    return s;
  end function hist_total;

begin

  clk <= not clk after CLK_HALF;

  pix <= std_logic_vector(to_unsigned(PAT(feed_idx), PIXEL_W));

  ----------------------------------------------------------------------------
  -- Devices under test (8x8 for hand-checkable values).
  ----------------------------------------------------------------------------
  u_sad : entity work.feature_template(rtl)
    generic map (
      IMG_W_G => W,
      IMG_H_G => H,
      LANES_G => 4
    )
    port map (
      clk      => clk,
      rst_n    => rst_n,
      start    => sad_start,
      pixel_in => pix,
      ref_in   => ref_pix,
      done     => sad_done,
      sad_o    => sad_o
    );

  u_lbp : entity work.feature_lbp(rtl)
    generic map (
      IMG_W_G => W,
      IMG_H_G => H
    )
    port map (
      clk          => clk,
      rst_n        => rst_n,
      start        => lbp_start,
      pixel_in     => pix,
      done         => lbp_done,
      hist_o       => lbp_hist,
      code_o       => lbp_code,
      code_valid_o => lbp_code_valid
    );

  ----------------------------------------------------------------------------
  -- Reset: hold low for the first two rising edges.
  ----------------------------------------------------------------------------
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
  -- Stimulus and assertions.  Each `start` is followed by ONE wait cycle
  -- (the edge at which the DUT samples it) before the 64 feed cycles begin;
  -- this keeps pix = PAT(feed_idx) aligned with the DUT's pixel index.
  -- phase 0: issue SAD start; 1: wait; 2: feed 64 pixels; 3: check SAD done;
  -- phase 4: issue LBP start; 5: wait; 6: feed 64 pixels; 7: check LBP done;
  -- 8..9: settle; 10: finish with "SIM OK".
  ----------------------------------------------------------------------------
  p_stim : process(clk, rst_n)
    variable phase : integer range 0 to 10 := 0;
    variable errs  : integer := 0;
  begin
    if rst_n = '0' then
      sad_start <= '0';
      lbp_start <= '0';
      feed_idx  <= 0;
      phase     := 0;

    elsif rising_edge(clk) then

      case phase is

        when 0 =>
          sad_start <= '1';
          lbp_start <= '0';
          feed_idx  <= 0;
          phase     := 1;

        when 1 =>
          -- One-cycle gap: the DUT samples `start` on this edge; no pixel is
          -- consumed yet, so pix stays at PAT(0) for the next edge.
          sad_start <= '0';
          phase     := 2;

        when 2 =>
          if feed_idx = N_PIX - 1 then
            feed_idx <= 0;
            phase    := 3;
          else
            feed_idx <= feed_idx + 1;
          end if;

        when 3 =>
          if sad_done = '1' then
            assert sad_o = x"0050"
              report "SAD MISMATCH: got " & integer'image(to_integer(unsigned(sad_o))) &
                     ", hand-computed expected 80 (0x50)"
              severity error;
            if sad_o /= x"0050" then
              errs := errs + 1;
            end if;
            report "tb_feature: SAD = " & integer'image(to_integer(unsigned(sad_o))) &
                   " (hand-computed: |P-2| row sums 16+10+6+8+8+6+10+16 = 80)"
              severity note;
            phase := 4;
          end if;

        when 4 =>
          lbp_start <= '1';
          sad_start <= '0';
          feed_idx  <= 0;
          phase     := 5;

        when 5 =>
          -- One-cycle gap while the LBP DUT samples `start`.
          lbp_start <= '0';
          phase     := 6;

        when 6 =>
          if feed_idx = N_PIX - 1 then
            feed_idx <= 0;
            phase    := 7;
          else
            feed_idx <= feed_idx + 1;
          end if;

        when 7 =>
          if lbp_done = '1' then
            -- Full hand-derived histogram of the 36 interior windows.
            assert get_bin(lbp_hist, 16#07#) = x"0003" report "LBP bin 07 mismatch" severity error;
            assert get_bin(lbp_hist, 16#1C#) = x"0003" report "LBP bin 1C mismatch" severity error;
            assert get_bin(lbp_hist, 16#1F#) = x"0006" report "LBP bin 1F mismatch" severity error;
            assert get_bin(lbp_hist, 16#70#) = x"0003" report "LBP bin 70 mismatch" severity error;
            assert get_bin(lbp_hist, 16#7C#) = x"0006" report "LBP bin 7C mismatch" severity error;
            assert get_bin(lbp_hist, 16#C1#) = x"0003" report "LBP bin C1 mismatch" severity error;
            assert get_bin(lbp_hist, 16#C7#) = x"0006" report "LBP bin C7 mismatch" severity error;
            assert get_bin(lbp_hist, 16#F1#) = x"0006" report "LBP bin F1 mismatch" severity error;
            assert hist_total(lbp_hist) = 36
              report "LBP total count mismatch: expected 36 interior windows"
              severity error;
            assert code_count = 36
              report "LBP code count mismatch: expected 36 codes, got " &
                     integer'image(code_count)
              severity error;

            if get_bin(lbp_hist, 16#7C#) /= x"0006" or
               hist_total(lbp_hist) /= 36 or code_count /= 36 then
              errs := errs + 1;
            end if;

            report "tb_feature: LBP bin 7C (01111100) count = " &
                   integer'image(to_integer(unsigned(get_bin(lbp_hist, 16#7C#)))) &
                   " (hand-computed: 6 occurrences)"
              severity note;
            report "tb_feature: LBP histogram total = " &
                   integer'image(hist_total(lbp_hist)) &
                   " (hand-computed: 36 windows, borders skipped)"
              severity note;
            phase := 8;
          end if;

        when 8 =>
          phase := 9;

        when 9 =>
          assert errs = 0
            report "FEATURE TEST FAILED with " & integer'image(errs) &
                   " hand-computed mismatches"
            severity failure;
          phase := 10;

        when 10 =>
          assert false report "SIM OK" severity failure;

      end case;
    end if;
  end process p_stim;

  ----------------------------------------------------------------------------
  -- Independent probe of the per-window LBP code.  First interior window has
  -- centre (1,1) -> 00011100 (0x1C); last has centre (6,6) -> 11000001 (0xC1).
  ----------------------------------------------------------------------------
  p_code_check : process(clk, rst_n)
  begin
    if rst_n = '0' then
      code_count <= 0;

    elsif rising_edge(clk) then
      if lbp_code_valid = '1' then
        code_count <= code_count + 1;
        if code_count = 0 then
          assert lbp_code = x"1C"
            report "FIRST LBP CODE MISMATCH: expected 00011100 (0x1C), got " &
                   integer'image(to_integer(unsigned(lbp_code)))
            severity error;
          report "tb_feature: first window centre (1,1): LBP = 00011100 (0x1C)"
            severity note;
        elsif code_count = 35 then
          assert lbp_code = x"C1"
            report "LAST LBP CODE MISMATCH: expected 11000001 (0xC1), got " &
                   integer'image(to_integer(unsigned(lbp_code)))
            severity error;
          report "tb_feature: last window centre (6,6): LBP = 11000001 (0xC1)"
            severity note;
        end if;
      end if;
    end if;
  end process p_code_check;

end architecture sim;
