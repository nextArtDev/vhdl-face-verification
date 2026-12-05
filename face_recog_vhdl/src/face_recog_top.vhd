--------------------------------------------------------------------------------
-- face_recog_top.vhd
--
-- PHASE 6: complete verification flow
--
--   IDLE -> LOAD_IMG -> PREPROCESS -> EXTRACT -> COMPARE -> DECIDE -> DONE -> IDLE
--
--   LOAD_IMG   stream the 64x64 raw image into img_buffer
--   PREPROCESS normalize + binarize into the second buffer (preprocess.vhd)
--   EXTRACT    stream the processed image into feature_lbp.vhd and latch its
--              256-bin LBP histogram
--   COMPARE    distance_unit.vhd compares that histogram with all 10 reference
--              histograms in template_rom.vhd, giving min distance + best id
--   DECIDE     match_flag <= '1' when min_distance < THRESHOLD else '0'
--   DONE       publish face_id = best_id and distance_o = min_distance
--
-- Handshake used by the testbench:
--   * In IDLE the core accepts `start` only while `img_index_valid` is high;
--     img_index_i is captured at that edge and busy asserts one cycle later.
--   * While busy is high, LOAD_IMG writes one pixel per clock on each
--     pixel_valid pulse, at addresses 0 .. 4095.
--   * busy deasserts when the flow returns to IDLE; that is the result pulse.
--
-- THRESHOLD is deliberately named and given an initial value here; Phase 7
-- will tune it with held-out images.  The initial 150 sits above the largest
-- pairwise distance among the three "your_face" captures (98) and below the
-- smallest distance from any "your_face" capture to an "other" reference
-- (260), so it has sensible headroom (gallery images match themselves at 0).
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

entity face_recog_top is
  port (
    clk              : in  std_logic;
    rst_n            : in  std_logic;
    pixel_i          : in  std_logic_vector(PIXEL_W - 1 downto 0);
    pixel_valid      : in  std_logic;
    img_index_valid  : in  std_logic;
    img_index_i      : in  std_logic_vector(ID_W - 1 downto 0);
    start            : in  std_logic;
    busy             : out std_logic;
    match_flag       : out std_logic;
    face_id          : out std_logic_vector(ID_W - 1 downto 0);
    distance_o       : out std_logic_vector(15 downto 0);
    debug_hist_o     : out std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0);  -- TEMP DEBUG
    debug_code_o     : out std_logic_vector(7 downto 0);                        -- TEMP DEBUG
    debug_code_valid : out std_logic;                                           -- TEMP DEBUG
    debug_pix_o      : out std_logic_vector(PIXEL_W - 1 downto 0);                -- TEMP DEBUG
    debug_addr_o     : out std_logic_vector(11 downto 0);                        -- TEMP DEBUG
    debug_extract_o  : out std_logic                                             -- TEMP DEBUG
  );
end entity face_recog_top;

architecture rtl of face_recog_top is

  constant ADDR_W : natural := 12;          -- log2(IMG_PIXELS) = log2(4096)

  -- Phase 7 will tune this.  See the header comment for the initial rationale.
  constant THRESHOLD : natural := 150;

  type fsm_state_t is
    (IDLE, LOAD_IMG, PREPROCESS, EXTRACT, COMPARE, DECIDE, DONE);

  signal state      : fsm_state_t := IDLE;
  signal next_state : fsm_state_t := IDLE;

  signal pixel_count : integer range 0 to IMG_PIXELS := 0;
  signal index_reg   : std_logic_vector(ID_W - 1 downto 0) := (others => '0');

  -- img_buffer interface: a clean registered address counter drives addr_i.
  signal buf_we   : std_logic := '0';
  signal buf_addr : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');
  signal buf_dout : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');

  -- The source buffer has one shared address bus: LOAD_IMG uses it for writes,
  -- PREPROCESS uses it to read the pixels back.
  signal src_we   : std_logic;
  signal src_addr : std_logic_vector(ADDR_W - 1 downto 0);

  -- preprocess handshake / buffering signals.
  signal pp_start   : std_logic := '0';
  signal pp_started : std_logic := '0';  -- one start pulse per image
  signal pp_busy    : std_logic := '0';
  signal pp_done    : std_logic := '0';
  signal pp_addr    : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');
  signal pp_dout    : std_logic_vector(PIXEL_W - 1 downto 0);
  signal pp_rd_addr : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');

  -- EXTRACT: address counter that walks the preprocessed image and the LBP
  -- feature-extractor handshake/histogram.
  signal ext_cnt   : integer range 0 to IMG_PIXELS := 0;
  signal lbp_start : std_logic := '0';
  signal lbp_done  : std_logic := '0';
  signal lbp_hist  : std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0)
                     := (others => '0');
  signal hist_reg  : std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0)
                     := (others => '0');

  -- COMPARE: distance-unit handshake and result.
  signal dist_start    : std_logic := '0';
  signal dist_started  : std_logic := '0';
  signal dist_done     : std_logic := '0';
  signal dist_min      : std_logic_vector(15 downto 0) := (others => '0');
  signal dist_best     : std_logic_vector(ID_W - 1 downto 0) := (others => '0');

  -- Registered outputs (stable for a whole cycle).
  signal busy_int  : std_logic := '0';
  signal match_int : std_logic := '0';
  signal face_int  : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal dist_int  : std_logic_vector(15 downto 0) := (others => '0');

  -- Debug shadow of the FSM state, for waveform inspection only.
  -- Encoding: IDLE=0, LOAD_IMG=1, PREPROCESS=2, EXTRACT=3,
  --           COMPARE=4, DECIDE=5, DONE=6.
  signal state_debug : std_logic_vector(2 downto 0) := "000";

begin

  busy       <= busy_int;
  match_flag <= match_int;
  face_id    <= face_int;
  distance_o <= dist_int;
  debug_hist_o <= hist_reg;  -- TEMP DEBUG
  debug_pix_o  <= pp_dout;   -- TEMP DEBUG
  debug_addr_o <= pp_rd_addr;-- TEMP DEBUG
  debug_extract_o <= '1' when state = EXTRACT else '0';  -- TEMP DEBUG

  ----------------------------------------------------------------------------
  -- Image buffer (4096 x 8-bit synchronous single-port RAM).
  ----------------------------------------------------------------------------
  u_img_buffer : entity work.img_buffer(rtl)
    port map (
      clk    => clk,
      we_i   => src_we,
      addr_i => src_addr,
      din_i  => pixel_i,
      dout_o => buf_dout
    );

  src_we   <= buf_we   when state = LOAD_IMG else '0';
  src_addr <= buf_addr when state = LOAD_IMG else pp_addr;

  ----------------------------------------------------------------------------
  -- PHASE 4: preprocessing stage (normalize + binarize).
  ----------------------------------------------------------------------------
  u_preprocess : entity work.preprocess(rtl)
    generic map (
      ADDR_W => ADDR_W,
      GAIN   => 128,
      THRESH => 128
    )
    port map (
      clk          => clk,
      rst_n        => rst_n,
      start        => pp_start,
      pixel_i      => buf_dout,
      addr_o       => pp_addr,
      busy         => pp_busy,
      done         => pp_done,
      rd_addr_i    => pp_rd_addr,
      dout_o       => pp_dout,
      proc_data_o  => open,
      proc_valid_o => open
    );

  ----------------------------------------------------------------------------
  -- PHASE 6: feature extraction.  During EXTRACT the preprocessed image is
  -- streamed from the preprocess readback port (registered RAM, one-cycle
  -- latency) into the LBP block: pp_rd_addr = 0 is presented in the first
  -- EXTRACT cycle, so mem(0) appears on pp_dout at the following edge, which
  -- is exactly when the LBP block (started one cycle earlier) samples it.
  ----------------------------------------------------------------------------
  u_lbp : entity work.feature_lbp(rtl)
    port map (
      clk          => clk,
      rst_n        => rst_n,
      start        => lbp_start,
      pixel_in     => pp_dout,
      done         => lbp_done,
      hist_o       => lbp_hist,
      code_o       => debug_code_o,
      code_valid_o => debug_code_valid
    );

  ----------------------------------------------------------------------------
  -- PHASE 6: comparator against all ten stored reference histograms.
  ----------------------------------------------------------------------------
  u_dist : entity work.distance_unit(rtl)
    port map (
      clk            => clk,
      rst_n          => rst_n,
      start          => dist_start,
      hist_i         => hist_reg,
      done           => dist_done,
      min_distance_o => dist_min,
      best_id_o      => dist_best
    );

  -- Combinational control strobes.
  pp_rd_addr <= std_logic_vector(to_unsigned(ext_cnt mod IMG_PIXELS, ADDR_W));
  lbp_start  <= '1' when state = EXTRACT and ext_cnt = 0 else '0';
  dist_start <= '1' when state = COMPARE and dist_started = '0' else '0';

  ----------------------------------------------------------------------------
  -- Combinational next-state logic (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_next_state : process(state, pixel_count, pixel_valid, start,
                         img_index_valid, pp_done, lbp_done, dist_done)
  begin
    next_state <= state;
    case state is
      when IDLE =>
        if start = '1' and img_index_valid = '1' then
          next_state <= LOAD_IMG;
        end if;

      when LOAD_IMG =>
        if pixel_valid = '1' and pixel_count = IMG_PIXELS - 1 then
          next_state <= PREPROCESS;
        end if;

      when PREPROCESS =>
        if pp_done = '1' then
          next_state <= EXTRACT;
        end if;

      when EXTRACT =>
        if lbp_done = '1' then
          next_state <= COMPARE;
        end if;

      when COMPARE =>
        if dist_done = '1' then
          next_state <= DECIDE;
        end if;

      when DECIDE =>
        next_state <= DONE;

      when DONE =>
        next_state <= IDLE;

      when others =>
        next_state <= IDLE;
    end case;
  end process p_next_state;

  ----------------------------------------------------------------------------
  -- Sequential state register and datapath (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_state : process(clk, rst_n)
  begin
    if rst_n = '0' then
      state       <= IDLE;
      pixel_count <= 0;
      index_reg   <= (others => '0');
      buf_we      <= '0';
      buf_addr    <= (others => '0');
      pp_start    <= '0';
      pp_started  <= '0';
      ext_cnt     <= 0;
      dist_started <= '0';
      busy_int    <= '0';
      match_int   <= '0';
      face_int    <= (others => '0');
      dist_int    <= (others => '0');
      state_debug <= "000";

    elsif rising_edge(clk) then

      state <= next_state;

      buf_we <= '0';

      case state is

        when IDLE =>
          busy_int     <= '0';
          pixel_count  <= 0;
          pp_start     <= '0';
          pp_started   <= '0';
          ext_cnt      <= 0;
          dist_started <= '0';
          if start = '1' and img_index_valid = '1' then
            index_reg <= img_index_i;
            busy_int  <= '1';
          end if;

        when LOAD_IMG =>
          busy_int <= '1';
          if pixel_valid = '1' then
            buf_we      <= '1';
            buf_addr    <= std_logic_vector(to_unsigned(pixel_count, ADDR_W));
            pixel_count <= pixel_count + 1;
          end if;

        when PREPROCESS =>
          busy_int <= '1';
          if pp_started = '0' then
            pp_start   <= '1';
            pp_started <= '1';
          else
            pp_start <= '0';
          end if;

        when EXTRACT =>
          busy_int <= '1';
          if ext_cnt < IMG_PIXELS then
            ext_cnt <= ext_cnt + 1;
          end if;
          -- The LBP histogram is only valid in the FINISH cycle; latch it for
          -- the following COMPARE state before the LBP block clears it.
          if lbp_done = '1' then
            hist_reg <= lbp_hist;
          end if;

        when COMPARE =>
          busy_int     <= '1';
          dist_started <= '1';
          if dist_done = '1' then
            dist_int <= dist_min;
            face_int <= dist_best;
            if unsigned(dist_min) < to_unsigned(THRESHOLD, 16) then
              match_int <= '1';
            else
              match_int <= '0';
            end if;
          end if;

        when DECIDE =>
          busy_int <= '1';
          -- Result registers were latched in COMPARE on the dist_done edge.

        when DONE =>
          busy_int <= '0';

        when others =>
          state <= IDLE;

      end case;

      case next_state is
        when IDLE       => state_debug <= "000";
        when LOAD_IMG   => state_debug <= "001";
        when PREPROCESS => state_debug <= "010";
        when EXTRACT    => state_debug <= "011";
        when COMPARE    => state_debug <= "100";
        when DECIDE     => state_debug <= "101";
        when DONE       => state_debug <= "110";
        when others     => state_debug <= "111";
      end case;

    end if;
  end process p_state;

end architecture rtl;
