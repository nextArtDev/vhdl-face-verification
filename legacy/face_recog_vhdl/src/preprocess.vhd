--------------------------------------------------------------------------------
-- preprocess.vhd
--
-- PHASE 4: configurable preprocessing stage between LOAD_IMG and EXTRACT.
--
--   (a) lighting normalization : pixel := pixel * GAIN / 128  (integer math)
--       GAIN = 128 -> no change; GAIN > 128 brightens, GAIN < 128 darkens.
--       The result is clamped to 0 .. 255 before the next step.
--   (b) binarization           : normalized >= THRESH -> 0xFF, else 0x00.
--
-- Both steps are independently configurable via the NORM_EN / BIN_EN generics.
-- With NORM_EN = false the raw 8-bit pixel is passed on; with BIN_EN = false
-- the (optionally normalized) 8-bit grayscale value is kept instead of 0/255.
--
-- The block reads the source image from img_buffer through pixel_i / addr_o
-- and writes the result into its own internal img_buffer (the "second
-- buffer").  A two-phase FETCH / WRITE handshake covers the registered read
-- latency of the source RAM: FETCH presents a stable address, WRITE captures
-- pixel_i = mem(idx) and writes the processed byte at the same index.
-- The destination buffer can be read back through rd_addr_i / dout_o; the
-- self-checking testbench uses this to verify every output byte.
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

entity preprocess is
  generic (
    ADDR_W  : natural := 12;   -- log2(IMG_PIXELS) = log2(4096)
    GAIN    : integer := 128;  -- normalization gain; 128 = identity
    THRESH  : integer := 128;  -- binarization threshold (0 .. 255)
    NORM_EN : boolean := true; -- enable lighting normalization
    BIN_EN  : boolean := true  -- enable binarization
  );
  port (
    clk          : in  std_logic;
    rst_n        : in  std_logic;
    start        : in  std_logic;                 -- one-cycle start pulse
    pixel_i      : in  std_logic_vector(PIXEL_W - 1 downto 0); -- source dout
    addr_o       : out std_logic_vector(ADDR_W - 1 downto 0);  -- source addr
    busy         : out std_logic;
    done         : out std_logic;                 -- one-cycle completion pulse
    rd_addr_i    : in  std_logic_vector(ADDR_W - 1 downto 0);  -- readback addr
    dout_o       : out std_logic_vector(PIXEL_W - 1 downto 0); -- readback data
    proc_data_o  : out std_logic_vector(PIXEL_W - 1 downto 0); -- streaming out
    proc_valid_o : out std_logic                               -- write strobe
  );
end entity preprocess;

architecture rtl of preprocess is

  type pp_state_t is (IDLE, FETCH, WRITE, FINISH);

  signal state      : pp_state_t := IDLE;
  signal next_state : pp_state_t := IDLE;

  -- Pixel index: 0 .. IMG_PIXELS-1 while streaming, IMG_PIXELS in FINISH.
  signal idx : integer range 0 to IMG_PIXELS := 0;

  -- Destination buffer interface.
  signal dst_we    : std_logic := '0';
  signal dst_addr  : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');
  signal dst_din   : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal dst_dout  : std_logic_vector(PIXEL_W - 1 downto 0);

  signal proc_d    : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');

begin

  -- Outputs are derived combinationally from the current state so that they
  -- are stable for the whole cycle in which a synchronous consumer samples
  -- them (the destination RAM writes on the rising edge ending WRITE).
  busy         <= '0' when state = IDLE else '1';
  done         <= '1' when state = FINISH else '0';
  proc_valid_o <= '1' when state = WRITE else '0';

  -- idx = IMG_PIXELS in FINISH is outside the 12-bit address space; wrap it.
  addr_o      <= std_logic_vector(to_unsigned(idx mod IMG_PIXELS, ADDR_W));
  dout_o      <= dst_dout;
  proc_data_o <= proc_d;

  ----------------------------------------------------------------------------
  -- Destination ("second") buffer: 4096 x 8-bit synchronous single-port RAM.
  -- While busy the address follows the pixel index; when idle rd_addr_i
  -- selects the location to read back.
  ----------------------------------------------------------------------------
  u_dst_buffer : entity work.img_buffer(rtl)
    generic map (
      ADDR_W => ADDR_W
    )
    port map (
      clk    => clk,
      we_i   => dst_we,
      addr_i => dst_addr,
      din_i  => dst_din,
      dout_o => dst_dout
    );

  dst_we   <= '1' when state = WRITE else '0';
  dst_addr <= std_logic_vector(to_unsigned(idx mod IMG_PIXELS, ADDR_W))
              when state /= IDLE else rd_addr_i;
  dst_din  <= proc_d;

  ----------------------------------------------------------------------------
  -- Datapath: normalize, clamp, then binarize.  Integer arithmetic only.
  ----------------------------------------------------------------------------
  p_datapath : process(pixel_i)
    variable pix    : integer range 0 to 255;
    variable scaled : integer;
    variable bad    : boolean;
  begin
    -- The source RAM is deliberately uninitialized; before the first image is
    -- loaded its output can hold 'U'.  Treat any metavalue as black (0) so the
    -- integer conversion never sees a non-binary input (important in GHDL).
    bad := false;
    for i in pixel_i'range loop
      if pixel_i(i) /= '0' and pixel_i(i) /= '1' then
        bad := true;
      end if;
    end loop;

    if bad then
      pix := 0;
    else
      pix := to_integer(unsigned(pixel_i));
    end if;

    if NORM_EN then
      scaled := (pix * GAIN) / 128;   -- integer division: truncate toward 0
      if scaled > 255 then
        scaled := 255;                -- saturate brightening
      end if;
      if scaled < 0 then
        scaled := 0;                  -- guard against a negative GAIN
      end if;
    else
      scaled := pix;
    end if;

    if BIN_EN then
      if scaled >= THRESH then
        proc_d <= (others => '1');    -- 0xFF
      else
        proc_d <= (others => '0');    -- 0x00
      end if;
    else
      proc_d <= std_logic_vector(to_unsigned(scaled, PIXEL_W));
    end if;
  end process p_datapath;

  ----------------------------------------------------------------------------
  -- Next-state logic (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_next_state : process(state, idx, start)
  begin
    next_state <= state;
    case state is
      when IDLE =>
        if start = '1' then
          next_state <= FETCH;
        end if;

      when FETCH =>
        next_state <= WRITE;

      when WRITE =>
        if idx = IMG_PIXELS - 1 then
          next_state <= FINISH;
        else
          next_state <= FETCH;
        end if;

      when FINISH =>
        next_state <= IDLE;

      when others =>
        next_state <= IDLE;
    end case;
  end process p_next_state;

  ----------------------------------------------------------------------------
  -- Sequential state / datapath registers (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_seq : process(clk, rst_n)
  begin
    if rst_n = '0' then
      state <= IDLE;
      idx   <= 0;

    elsif rising_edge(clk) then

      state <= next_state;

      case state is

        when IDLE =>
          -- Arm the index for a fresh image.  busy/done are combinational.
          idx <= 0;

        when FETCH =>
          -- addr_o (= idx) stays stable for this whole cycle, so the source
          -- RAM latches it on the rising edge and shows mem(idx) in WRITE.
          null;

        when WRITE =>
          -- pixel_i is mem(idx) here; dst_we / dst_addr / dst_din are sampled
          -- by the destination RAM on this edge -> dest(idx) = f(mem(idx)).
          idx <= idx + 1;

        when FINISH =>
          null;                        -- done is high for this one cycle

        when others =>
          state <= IDLE;

      end case;

    end if;
  end process p_seq;

end architecture rtl;
