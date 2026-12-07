--------------------------------------------------------------------------------
-- feature_lbp.vhd
--
-- PHASE 5: Local Binary Pattern (LBP) feature extraction.
--
-- Operation
-- ---------
--   1. LOAD   : the IMG_W_G x IMG_H_G image is streamed in, one 8-bit pixel
--               per clock, into an on-chip pixel memory (64x64 by default).
--   2. SCAN   : every interior 3x3 window is visited.  Each of the 8
--               neighbours is compared with the centre pixel and contributes
--               one bit to an 8-bit LBP code.  The corresponding bin of a
--               256-bin, 16-bit-wide histogram is incremented.
--   3. FINISH : `done` pulses for one cycle; `hist_o` is valid in that cycle.
--
-- Bit ordering (documented, and used by tb_feature.vhd)
-- -----------------------------------------------------
--   neighbour :  TL   T  TR   R  BR   B  BL   L
--   bit       :   7   6   5   4   3   2   1   0
--   weight    : 128  64  32  16   8   4   2   1
--
--   A bit is '1' when neighbour >= centre (equality counts as 1).
--   Example: centre (2,3) of the 8x8 test pyramid has value 2; its neighbours
--   are 1,2,2,3,3,2,1,1 -> code 01111100 = 0x7C.
--
-- BORDER POLICY
-- -------------
--   Borders are SKIPPED.  Only centres with 1 <= x <= W-2 and
--   1 <= y <= H-2 are evaluated, so every 3x3 window lies fully inside the
--   image.  No mirroring/padding is performed.  A 64x64 image therefore
--   contributes 62*62 = 3844 samples; an 8x8 image contributes 6*6 = 36.
--
-- MEMORY / OBSERVATION PORTS
-- --------------------------
--   `hist_o` packs bin b into bits (b+1)*FEATURE_W-1 downto b*FEATURE_W.
--   `code_o` / `code_valid_o` expose each computed code for one cycle so a
--   testbench can assert a hand-computed single-window bit pattern directly;
--   they can be left open when integrating the block.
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

entity feature_lbp is
  generic (
    IMG_W_G : natural := IMG_W;  -- 64 by default; 8 for the unit test
    IMG_H_G : natural := IMG_H   -- 64 by default; 8 for the unit test
  );
  port (
    clk          : in  std_logic;
    rst_n        : in  std_logic;
    start        : in  std_logic;                 -- one-cycle start pulse
    pixel_in     : in  std_logic_vector(PIXEL_W - 1 downto 0);
    done         : out std_logic;                 -- one-cycle completion pulse
    hist_o       : out std_logic_vector(LBP_BINS * FEATURE_W - 1 downto 0);
    code_o       : out std_logic_vector(7 downto 0);  -- observation
    code_valid_o : out std_logic                      -- observation
  );
end entity feature_lbp;

architecture rtl of feature_lbp is

  constant PIXELS_C : natural := IMG_W_G * IMG_H_G;

  type fsm_state_t is (IDLE, LOAD, SCAN_INIT, SCAN, FINISH);

  -- Neighbour offsets in scan order: TL, T, TR, R, BR, B, BL, L, centre.
  type int_array9_t is array (0 to 8) of integer;
  constant DX : int_array9_t := (-1,  0,  1, 1,  1,  0, -1, -1,  0);
  constant DY : int_array9_t := (-1, -1, -1, 0,  1,  1,  1,  0,  0);

  type weight_array_t is array (0 to 7) of integer;
  constant WEIGHT : weight_array_t := (128, 64, 32, 16, 8, 4, 2, 1);

  type byte_array8_t is array (0 to 7)
    of std_logic_vector(PIXEL_W - 1 downto 0);

  signal state      : fsm_state_t := IDLE;
  signal idx        : integer range 0 to PIXELS_C := 0;

  -- Image memory: one 8-bit byte per pixel, synchronous write / read.
  signal img_mem : pixel_array_t(0 to PIXELS_C - 1);
  signal rd_addr : integer range 0 to PIXELS_C - 1 := 0;
  signal rd_data : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');

  -- Current window centre and 10-step neighbour read sequencer.
  signal cx         : integer range 1 to IMG_W_G - 1 := 1;
  signal cy         : integer range 1 to IMG_H_G - 1 := 1;
  signal read_step  : integer range 0 to 10 := 0;
  signal nb         : byte_array8_t := (others => (others => '0'));

  -- The 256-bin on-chip histogram.
  signal hist : lbp_hist_t := (others => (others => '0'));

  -- Combinational code for the window currently in `nb` (centre = rd_data).
  signal lbp_code  : integer range 0 to 255 := 0;
  signal lbp_valid : std_logic := '0';

  ----------------------------------------------------------------------------
  -- Metavalue-safe byte -> integer conversion (time-zero 'U' inputs).
  ----------------------------------------------------------------------------
  function to_pix(s : std_logic_vector) return integer is
    variable v : std_logic_vector(s'range);
  begin
    v := s;
    for i in v'range loop
      if v(i) /= '0' and v(i) /= '1' then
        return 0;
      end if;
    end loop;
    return to_integer(unsigned(v));
  end function to_pix;

  function win_addr(c : integer; r : integer; k : integer) return integer is
  begin
    return (r + DY(k)) * IMG_W_G + (c + DX(k));
  end function win_addr;

begin

  done         <= '1' when state = FINISH else '0';
  code_o       <= std_logic_vector(to_unsigned(lbp_code, 8));
  code_valid_o <= lbp_valid;

  ----------------------------------------------------------------------------
  -- Histogram packing: bin b is bits (b+1)*16-1 downto b*16.
  ----------------------------------------------------------------------------
  g_hist_out : for b in 0 to LBP_BINS - 1 generate
    hist_o((b + 1) * FEATURE_W - 1 downto b * FEATURE_W) <= hist(b);
  end generate g_hist_out;

  ----------------------------------------------------------------------------
  -- Registered memory read.  An address presented at edge N is captured into
  -- rd_data at edge N+1, so the byte is usable from the cycle after that.
  ----------------------------------------------------------------------------
  p_mem_read : process(clk)
  begin
    if rising_edge(clk) then
      rd_data <= img_mem(rd_addr);
    end if;
  end process p_mem_read;

  ----------------------------------------------------------------------------
  -- LBP code of the window held in nb(0..7) with centre = rd_data.
  -- Valid for exactly the step-10 cycle of each window (the registered RAM
  -- needs two clock edges between presenting an address and using the data).
  ----------------------------------------------------------------------------
  p_lbp_code : process(nb, rd_data, state, read_step)
    variable c      : integer range 0 to 255 := 0;
    variable centre : integer range 0 to 255 := 0;
  begin
    lbp_code  <= 0;
    lbp_valid <= '0';

    if state = SCAN and read_step = 10 then
      centre := to_pix(rd_data);
      c := 0;
      for k in 0 to 7 loop
        if to_pix(nb(k)) >= centre then
          c := c + WEIGHT(k);
        end if;
      end loop;
      lbp_code  <= c;
      lbp_valid <= '1';
    end if;
  end process p_lbp_code;

  ----------------------------------------------------------------------------
  -- Main state machine and datapath (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_seq : process(clk, rst_n)
    variable next_cx : integer range 1 to IMG_W_G - 1 := 1;
    variable next_cy : integer range 1 to IMG_H_G - 1 := 1;
  begin
    if rst_n = '0' then
      state      <= IDLE;
      idx        <= 0;
      cx         <= 1;
      cy         <= 1;
      read_step  <= 0;
      rd_addr    <= 0;
      nb         <= (others => (others => '0'));
      hist       <= (others => (others => '0'));

    elsif rising_edge(clk) then

      case state is

        when IDLE =>
          hist      <= (others => (others => '0'));
          idx       <= 0;
          read_step <= 0;
          if start = '1' then
            state <= LOAD;
          end if;

        when LOAD =>
          img_mem(idx) <= pixel_in;
          if idx = PIXELS_C - 1 then
            state <= SCAN_INIT;
          else
            idx <= idx + 1;
          end if;

        when SCAN_INIT =>
          cx        <= 1;
          cy        <= 1;
          rd_addr   <= win_addr(1, 1, 0);   -- request TL of the first window
          read_step <= 1;
          state     <= SCAN;

        when SCAN =>
          -- NOTE: the registered RAM presents data two edges after its address
          -- is issued.  Step k therefore captures the byte requested at step
          -- k-2, and step 10 captures the centre requested at step 8.
          case read_step is
            when 1 =>
              rd_addr <= win_addr(cx, cy, 1);
              read_step <= 2;
            when 2 =>
              nb(0) <= rd_data;               -- TL
              rd_addr <= win_addr(cx, cy, 2);
              read_step <= 3;
            when 3 =>
              nb(1) <= rd_data;               -- T
              rd_addr <= win_addr(cx, cy, 3);
              read_step <= 4;
            when 4 =>
              nb(2) <= rd_data;               -- TR
              rd_addr <= win_addr(cx, cy, 4);
              read_step <= 5;
            when 5 =>
              nb(3) <= rd_data;               -- R
              rd_addr <= win_addr(cx, cy, 5);
              read_step <= 6;
            when 6 =>
              nb(4) <= rd_data;               -- BR
              rd_addr <= win_addr(cx, cy, 6);
              read_step <= 7;
            when 7 =>
              nb(5) <= rd_data;               -- B
              rd_addr <= win_addr(cx, cy, 7);
              read_step <= 8;
            when 8 =>
              nb(6) <= rd_data;               -- BL
              rd_addr <= win_addr(cx, cy, 8); -- centre
              read_step <= 9;
            when 9 =>
              nb(7) <= rd_data;               -- L
              read_step <= 10;
            when 10 =>
              -- rd_data now holds the centre; lbp_code is valid this cycle.
              hist(lbp_code) <= std_logic_vector(unsigned(hist(lbp_code)) + 1);

              if cx = IMG_W_G - 2 and cy = IMG_H_G - 2 then
                state <= FINISH;
              else
                if cx = IMG_W_G - 2 then
                  next_cx := 1;
                  next_cy := cy + 1;
                  cx      <= 1;
                  cy      <= next_cy;
                else
                  next_cx := cx + 1;
                  next_cy := cy;
                  cx      <= next_cx;
                end if;
                rd_addr   <= win_addr(next_cx, next_cy, 0);  -- next window TL
                read_step <= 1;
              end if;

            when others =>
              read_step <= 0;
          end case;

        when FINISH =>
          state <= IDLE;

        when others =>
          state <= IDLE;

      end case;
    end if;
  end process p_seq;

end architecture rtl;
