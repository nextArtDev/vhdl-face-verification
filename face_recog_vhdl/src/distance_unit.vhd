--------------------------------------------------------------------------------
-- distance_unit.vhd
--
-- PHASE 6 / 7: compares the current 256-bin LBP feature vector against all ten
-- reference vectors in template_rom.vhd.
--
-- Metric: L1 (sum of absolute differences) over the 256 histogram bins:
--
--     dist(i) = sum_b | live(b) - REF_FEATURE_ROM(i)(b) |
--
-- One bin of one reference is processed per clock.  `done` pulses for one
-- cycle in FINISH; in that same cycle all outputs are valid.  Ties are
-- resolved in favour of the lowest reference index.  Distances are saturated
-- to 16 bits on the outputs (internal integer accumulators are wide enough
-- for the true worst case 256 * 65535).
--
-- TWO OUTPUTS, TWO MEANINGS (Phase 7 refinement)
-- ----------------------------------------------
--   * best_id_o      : globally nearest reference over ALL 10 lanes.  This is
--                      the *identification* result (face_id in the top level).
--   * global_min_o   : the global minimum distance (all 10 lanes), useful in
--                      waveforms for inspecting confidence.
--   * min_distance_o : the minimum distance over the POSITIVE-class references
--                      (IDs 0 .. POSITIVE_COUNT_G-1, i.e. "your_face").  This
--                      is the *verification score* that DECIDE compares with
--                      THRESHOLD.  Restricting the minimum to the positive
--                      class is what makes a THRESHOLD SWEEP meaningful: the
--                      gallery images are all stored as references, so the
--                      global minimum would be 0 for every image.
--
-- IMPLEMENTATION CHOICE -- GENERATE LOOP (chosen, ISE-compatible)
-- ---------------------------------------------------------------
-- Ten independent accumulator lanes are created with a static
--   `for i in 0 to NUM_IMAGES-1 generate`
-- loop.  The bound is a compile-time constant from pkg_face.vhd and the body
-- uses only VHDL-93 constructs (no process(all), no VHDL-2008 packages, no
-- real arithmetic), so Xilinx ISE 14.7 / XST accepts it unchanged.  Each lane
-- is a plain synchronous accumulator; the final minima are small static
-- combinational reductions over the ten lane outputs.  A sequential FSM that
-- reused a single accumulator would need 10x256 cycles per image; the
-- generate form needs only 256 cycles.
--
-- Language target: VHDL-93 subset (compatible with Xilinx ISE 14.7):
--   explicit sensitivity lists, no process(all), no VHDL-2008-only syntax,
--   only ieee.std_logic_1164 / ieee.numeric_std, no file I/O.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.pkg_face.all;
use work.template_rom.all;

entity distance_unit is
  generic (
    POSITIVE_COUNT_G : natural := 3   -- refs 0..2 are labelled "your_face"
  );
  port (
    clk            : in  std_logic;
    rst_n          : in  std_logic;
    start          : in  std_logic;                 -- one-cycle start pulse
    hist_i         : in  std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0);
    done           : out std_logic;                 -- one-cycle completion pulse
    min_distance_o : out std_logic_vector(15 downto 0); -- nearest POSITIVE ref
    best_id_o      : out std_logic_vector(ID_W - 1 downto 0);
    global_min_o   : out std_logic_vector(15 downto 0)  -- nearest of all 10
  );
end entity distance_unit;

architecture rtl of distance_unit is

  type fsm_state_t is (IDLE, RUN, FINISH);

  signal state      : fsm_state_t := IDLE;
  signal next_state : fsm_state_t := IDLE;
  signal bin_idx    : integer range 0 to LBP_BINS := 0;

  -- True worst-case bin distance is 65535; 256 bins -> 16,776,960 total.
  type dist_array_t is array (0 to NUM_IMAGES - 1)
    of integer range 0 to LBP_BINS * 65535;
  signal acc : dist_array_t := (others => 0);

  -- Unpack the incoming packed vector into individually indexable bins.
  -- Static slices here keep XST happy; the dynamic index is applied later.
  signal live_bins : lbp_hist_t := (others => (others => '0'));

  function sat16(v : integer) return std_logic_vector is
  begin
    if v > 65535 then
      return "1111111111111111";
    else
      return std_logic_vector(to_unsigned(v, 16));
    end if;
  end function sat16;

begin

  done <= '1' when state = FINISH else '0';

  g_unpack : for b in 0 to LBP_BINS - 1 generate
    live_bins(b) <= hist_i((b + 1) * FEATURE_W - 1 downto b * FEATURE_W);
  end generate g_unpack;

  ----------------------------------------------------------------------------
  -- Global minimum (identification) and positive-class minimum (verification).
  -- Valid during FINISH.  Equal distances pick the lowest reference index.
  ----------------------------------------------------------------------------
  p_min : process(acc, state)
    variable best_v : integer range 0 to LBP_BINS * 65535 := 0;
    variable best_i : integer range 0 to NUM_IMAGES - 1 := 0;
    variable pos_v  : integer range 0 to LBP_BINS * 65535 := 0;
  begin
    best_v := acc(0);
    best_i := 0;
    for i in 1 to NUM_IMAGES - 1 loop
      if acc(i) < best_v then
        best_v := acc(i);
        best_i := i;
      end if;
    end loop;

    pos_v := acc(0);
    for i in 1 to POSITIVE_COUNT_G - 1 loop
      if acc(i) < pos_v then
        pos_v := acc(i);
      end if;
    end loop;

    if state /= FINISH then
      min_distance_o <= (others => '0');
      best_id_o      <= (others => '0');
      global_min_o   <= (others => '0');
    else
      min_distance_o <= sat16(pos_v);
      best_id_o      <= std_logic_vector(to_unsigned(best_i, ID_W));
      global_min_o   <= sat16(best_v);
    end if;
  end process p_min;

  ----------------------------------------------------------------------------
  -- Next-state logic (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_next_state : process(state, start, bin_idx)
  begin
    next_state <= state;
    case state is
      when IDLE =>
        if start = '1' then
          next_state <= RUN;
        end if;
      when RUN =>
        if bin_idx = LBP_BINS - 1 then
          next_state <= FINISH;
        end if;
      when FINISH =>
        next_state <= IDLE;
      when others =>
        next_state <= IDLE;
    end case;
  end process p_next_state;

  ----------------------------------------------------------------------------
  -- Ten parallel L1 accumulator lanes.  See the Implementation Choice comment
  -- at the top of this file for why a generate loop is used here.
  ----------------------------------------------------------------------------
  g_lanes : for i in 0 to NUM_IMAGES - 1 generate
    p_acc : process(clk, rst_n)
      variable d  : integer := 0;   -- unconstrained: may be negative
      variable lv : integer range 0 to 65535 := 0;
      variable rv : integer range 0 to 65535 := 0;
    begin
      if rst_n = '0' then
        acc(i) <= 0;

      elsif rising_edge(clk) then
        if state = IDLE then
          -- Clear the lane before every comparison (including on the edge
          -- that samples `start`), otherwise distances accumulate across
          -- successive images.
          acc(i) <= 0;
        elsif state = RUN then
          lv := to_integer(unsigned(live_bins(bin_idx)));
          rv := to_integer(unsigned(REF_FEATURE_ROM(i)(bin_idx)));
          d  := lv - rv;
          if d < 0 then
            d := -d;
          end if;
          acc(i) <= acc(i) + d;
        end if;
      end if;
    end process p_acc;
  end generate g_lanes;

  ----------------------------------------------------------------------------
  -- FSM state and shared bin counter (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_seq : process(clk, rst_n)
  begin
    if rst_n = '0' then
      state   <= IDLE;
      bin_idx <= 0;

    elsif rising_edge(clk) then
      state <= next_state;

      case state is
        when IDLE =>
          bin_idx <= 0;
        when RUN =>
          if bin_idx < LBP_BINS - 1 then
            bin_idx <= bin_idx + 1;
          end if;
        when FINISH =>
          null;                        -- done / mins / best are combinational
        when others =>
          state <= IDLE;
      end case;
    end if;
  end process p_seq;

end architecture rtl;
