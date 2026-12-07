--------------------------------------------------------------------------------
-- feature_template.vhd
--
-- PHASE 5: SAD (Sum of Absolute Differences) feature extraction.
--
-- Computes
--     SAD = sum over all pixels of |pixel_in(n) - ref_in(n)|
-- for an IMG_W_G x IMG_H_G image (64x64 by default, matching pkg_face).
-- One image pixel pair is consumed per clock.  `start` is a one-cycle pulse;
-- `done` is a one-cycle pulse and `sad_o` is valid in that same cycle.
--
-- PIPELINED / PARALLEL ACCUMULATOR
-- --------------------------------
-- The datapath has three registered stages:
--   stage 1 : sample pixel_in / ref_in and the lane selector
--   stage 2 : absolute difference
--   stage 3 : partial-sum accumulation
-- LANES_G independent partial-sum registers are updated in *parallel*; each
-- incoming pixel is routed to lane (index mod LANES_G).  In FINISH a small
-- combinational adder tree combines the lanes into the final SAD.  This keeps
-- the per-cycle critical path to one 8-bit subtractor plus one accumulator
-- add instead of a single long chain of IMG_PIXELS adds.
--
-- WIDTH NOTE
-- ----------
-- The required output is 16 bits.  For the shipped 64x64 image the true worst
-- case (4096 x 255 = 1,044,480) needs 21 bits, so the internal accumulators are
-- wide integers and sad_o saturates at 0xFFFF.  For the 8x8 test pattern the
-- hand-computed SAD (80) fits exactly and is not saturated.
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

entity feature_template is
  generic (
    IMG_W_G : natural := IMG_W;  -- 64 by default; 8 for the unit test
    IMG_H_G : natural := IMG_H;  -- 64 by default; 8 for the unit test
    LANES_G : natural := 4       -- number of parallel partial-sum lanes
  );
  port (
    clk      : in  std_logic;
    rst_n    : in  std_logic;
    start    : in  std_logic;                 -- one-cycle start pulse
    pixel_in : in  std_logic_vector(PIXEL_W - 1 downto 0);
    ref_in   : in  std_logic_vector(PIXEL_W - 1 downto 0);
    done     : out std_logic;                 -- one-cycle completion pulse
    sad_o    : out std_logic_vector(15 downto 0)
  );
end entity feature_template;

architecture rtl of feature_template is

  constant PIXELS_C : natural := IMG_W_G * IMG_H_G;
  constant LANES_C  : natural := LANES_G;

  subtype acc_t is integer range 0 to PIXELS_C * 255;
  type acc_array_t is array (0 to LANES_C - 1) of acc_t;

  type fsm_state_t is (IDLE, RUN, DRAIN, FINISH);

  signal state      : fsm_state_t := IDLE;
  signal next_state : fsm_state_t := IDLE;
  signal idx        : integer range 0 to PIXELS_C := 0;
  signal drain_cnt  : integer range 0 to 2 := 0;

  -- Stage 1: registered inputs + lane selector.
  signal p1_valid : std_logic := '0';
  signal p1_pix   : integer range 0 to 255 := 0;
  signal p1_ref   : integer range 0 to 255 := 0;
  signal p1_lane  : integer range 0 to LANES_C - 1 := 0;

  -- Stage 2: registered absolute difference.
  signal p2_valid : std_logic := '0';
  signal p2_diff  : integer range 0 to 255 := 0;
  signal p2_lane  : integer range 0 to LANES_C - 1 := 0;

  -- Stage 3: parallel partial sums.
  signal acc : acc_array_t := (others => 0);

  ----------------------------------------------------------------------------
  -- Treat any unresolved bit (e.g. 'U' at time zero) as black, so GHDL never
  -- tries to convert a metavalue with numeric_std.
  ----------------------------------------------------------------------------
  function safe_pixel(s : std_logic_vector) return integer is
    variable v : std_logic_vector(s'range);
  begin
    v := s;
    for i in v'range loop
      if v(i) /= '0' and v(i) /= '1' then
        return 0;
      end if;
    end loop;
    return to_integer(unsigned(v));
  end function safe_pixel;

begin

  done <= '1' when state = FINISH else '0';

  ----------------------------------------------------------------------------
  -- Parallel lane tree + 16-bit saturating output.  Valid during FINISH.
  ----------------------------------------------------------------------------
  p_sad_out : process(acc, state)
    variable sum : integer range 0 to PIXELS_C * 255 := 0;
  begin
    sum := 0;
    for i in 0 to LANES_C - 1 loop
      sum := sum + acc(i);
    end loop;

    if state /= FINISH then
      sad_o <= (others => '0');
    elsif sum > 65535 then
      sad_o <= (others => '1');           -- saturate: interface is only 16-bit
    else
      sad_o <= std_logic_vector(to_unsigned(sum, 16));
    end if;
  end process p_sad_out;

  ----------------------------------------------------------------------------
  -- Next state.  DRAIN flushes the two pipeline stages after the final pixel.
  ----------------------------------------------------------------------------
  p_next_state : process(state, start, idx, drain_cnt)
  begin
    next_state <= state;
    case state is
      when IDLE =>
        if start = '1' then
          next_state <= RUN;
        end if;
      when RUN =>
        if idx = PIXELS_C - 1 then
          next_state <= DRAIN;
        end if;
      when DRAIN =>
        if drain_cnt = 1 then
          next_state <= FINISH;
        end if;
      when FINISH =>
        next_state <= IDLE;
      when others =>
        next_state <= IDLE;
    end case;
  end process p_next_state;

  ----------------------------------------------------------------------------
  -- Stage 1: sample image/reference pair while RUN.
  ----------------------------------------------------------------------------
  p_stage1 : process(clk, rst_n)
  begin
    if rst_n = '0' then
      p1_valid <= '0';
      p1_pix   <= 0;
      p1_ref   <= 0;
      p1_lane  <= 0;

    elsif rising_edge(clk) then
      if state = RUN then
        p1_pix   <= safe_pixel(pixel_in);
        p1_ref   <= safe_pixel(ref_in);
        p1_lane  <= idx mod LANES_C;
        p1_valid <= '1';
      else
        p1_valid <= '0';
      end if;
    end if;
  end process p_stage1;

  ----------------------------------------------------------------------------
  -- Stage 2: absolute difference (integer arithmetic only).
  ----------------------------------------------------------------------------
  p_stage2 : process(clk, rst_n)
    variable d : integer := 0;   -- must be unconstrained: may be negative
  begin
    if rst_n = '0' then
      p2_valid <= '0';
      p2_diff  <= 0;
      p2_lane  <= 0;

    elsif rising_edge(clk) then
      d := p1_pix - p1_ref;
      if d < 0 then
        p2_diff <= -d;
      else
        p2_diff <= d;
      end if;
      p2_lane  <= p1_lane;
      p2_valid <= p1_valid;
    end if;
  end process p_stage2;

  ----------------------------------------------------------------------------
  -- Stage 3: one add per lane, all lanes updated in the same clock edge.
  ----------------------------------------------------------------------------
  p_acc : process(clk, rst_n)
  begin
    if rst_n = '0' then
      acc <= (others => 0);

    elsif rising_edge(clk) then
      if p2_valid = '1' then
        for i in 0 to LANES_C - 1 loop
          if i = p2_lane then
            acc(i) <= acc(i) + p2_diff;
          end if;
        end loop;
      end if;
    end if;
  end process p_acc;

  ----------------------------------------------------------------------------
  -- FSM / counters (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_seq : process(clk, rst_n)
  begin
    if rst_n = '0' then
      state     <= IDLE;
      idx       <= 0;
      drain_cnt <= 0;

    elsif rising_edge(clk) then
      state <= next_state;

      case state is
        when IDLE =>
          idx       <= 0;
          drain_cnt <= 0;
        when RUN =>
          idx <= idx + 1;
        when DRAIN =>
          drain_cnt <= drain_cnt + 1;
        when FINISH =>
          null;                          -- done/sad_o are combinational here
        when others =>
          state <= IDLE;
      end case;
    end if;
  end process p_seq;

end architecture rtl;
