--------------------------------------------------------------------------------
-- image_reader.vhd
--
-- PHASE 7: reusable testbench component that reads one gallery image file and
-- streams its 4096 pixels out one per clock.  Refactored out of
-- tb_image_reader.vhd so that tb_face_recog.vhd can use exactly the same
-- stimulus source (deliverable 1).
--
-- Handshake
-- ---------
--   * Pulse `start` for one cycle while `busy` is low; `img_index_i` selects
--     which imgNN.hex file to read (captured at that edge).
--   * `busy` rises one cycle later and stays high through OPEN_FILE /
--     STREAM / DONE.
--   * `pixel_o` and `pixel_valid` are both registered.  After the OPEN_FILE
--     cycle, 4096 bytes appear in raster order, one per cycle.  The final
--     byte is presented during the DONE cycle together with `img_done`.
--   * `busy` falls on the edge after DONE; the next `start` may then be given.
--
-- File I/O lives here (tb/ only); the RTL in src/ stays free of file reads.
-- VHDL-93 subset: explicit sensitivity lists, no process(all), no std.env.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.pkg_face.all;
use work.pkg_tb_image.all;

entity image_reader is
  generic (
    IMG_DIR : string := "images"
  );
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    start         : in  std_logic;                 -- one-cycle start pulse
    img_index_i   : in  std_logic_vector(ID_W - 1 downto 0);
    pixel_o       : out std_logic_vector(PIXEL_W - 1 downto 0);
    pixel_valid   : out std_logic;
    img_done      : out std_logic;                 -- one-cycle end-of-image pulse
    busy          : out std_logic
  );
end entity image_reader;

architecture rtl of image_reader is

  type rd_state_t is (IDLE, OPEN_FILE, STREAM, DONE);

  signal state      : rd_state_t := IDLE;
  signal next_state : rd_state_t := IDLE;
  signal idx        : integer range 0 to IMG_PIXELS := 0;
  signal index_q    : std_logic_vector(ID_W - 1 downto 0) := (others => '0');
  signal valid_q    : std_logic := '0';

begin

  busy        <= '0' when state = IDLE else '1';
  img_done    <= '1' when state = DONE else '0';
  pixel_valid <= valid_q;

  ----------------------------------------------------------------------------
  -- Next state (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_next_state : process(state, start, idx)
  begin
    next_state <= state;
    case state is
      when IDLE =>
        if start = '1' then
          next_state <= OPEN_FILE;
        end if;
      when OPEN_FILE =>
        next_state <= STREAM;
      when STREAM =>
        if idx = IMG_PIXELS - 1 then
          next_state <= DONE;
        end if;
      when DONE =>
        next_state <= IDLE;
      when others =>
        next_state <= IDLE;
    end case;
  end process p_next_state;

  ----------------------------------------------------------------------------
  -- File streaming FSM (explicit sensitivity list).
  ----------------------------------------------------------------------------
  p_reader : process(clk, rst_n)

    file f        : text;
    variable ln   : line;
    variable hs   : string(1 to 2);
    variable v    : integer := 0;
    variable fname: string(1 to IMG_DIR'length + 10);

  begin
    if rst_n = '0' then
      state    <= IDLE;
      idx      <= 0;
      index_q  <= (others => '0');
      valid_q  <= '0';
      pixel_o  <= (others => '0');

    elsif rising_edge(clk) then

      state <= next_state;

      case state is

        when IDLE =>
          idx     <= 0;
          valid_q <= '0';
          if start = '1' then
            index_q <= img_index_i;
          end if;

        when OPEN_FILE =>
          fname := image_name(to_integer(unsigned(index_q)), IMG_DIR);
          report "image_reader: reading " & fname severity note;
          file_open(f, fname, read_mode);
          idx     <= 0;
          valid_q <= '0';

        when STREAM =>
          readline(f, ln);                 -- VHDL-93 textio
          read(ln, hs);                    -- e.g. "A7"
          v := hex2byte(hs);
          -- Registered data + valid: the byte read here is presented on the
          -- following cycle, which is when a consumer samples it.
          pixel_o <= std_logic_vector(to_unsigned(v, PIXEL_W));
          valid_q <= '1';
          if idx = IMG_PIXELS - 1 then
            file_close(f);                 -- last byte is visible during DONE
          else
            idx <= idx + 1;
          end if;

        when DONE =>
          valid_q <= '0';                  -- img_done is combinational

        when others =>
          state <= IDLE;

      end case;
    end if;
  end process p_reader;

end architecture rtl;
