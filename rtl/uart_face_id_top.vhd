--------------------------------------------------------------------------------
-- uart_face_id_top.vhd
--
-- Optional hardware demo wrapper around face_id_top.
--
-- Serial protocol (PC -> FPGA, 8N1, LSB first):
--   0xA5, 0x5A, then exactly 256 pixel bytes in raster order (y*16 + x).
-- The two header bytes wake the wrapper up; no pixel is taken from them. The
-- first header byte is ignored, the second pulses `start` on face_id_top, and
-- the following 256 bytes are streamed in with one `pixel_valid` per byte.
--
-- Reply (FPGA -> PC): three ASCII bytes, two decimal digits of the person ID
-- followed by LF ("07\n" ... "40\n"). The same ID drives six LEDs and two
-- 7-segment displays (tens / ones); it is held until the next successful run.
--
-- No file I/O in this file; scripts/send_image.py does the PC side. VHDL-93,
-- single clock, synchronous reset, no latches/tri-states.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_face_id_top is
  generic (
    CLK_HZ_G : positive := 50000000;
    BAUD_G   : positive := 115200
  );
  port (
    clk        : in  std_logic;
    rst        : in  std_logic;                    -- synchronous reset
    rx_i       : in  std_logic;                    -- UART receive
    tx_o       : out std_logic;                    -- UART transmit
    led_o      : out std_logic_vector(5 downto 0); -- person ID in binary
    seg_tens_o : out std_logic_vector(6 downto 0); -- tens digit (a..g)
    seg_ones_o : out std_logic_vector(6 downto 0); -- ones digit (a..g)
    busy_o     : out std_logic                     -- '1' during a transaction
  );
end entity uart_face_id_top;

architecture rtl of uart_face_id_top is

  constant HDR1_C : std_logic_vector(7 downto 0) := x"A5";
  constant HDR2_C : std_logic_vector(7 downto 0) := x"5A";
  constant REPLY_LEN_C : natural := 3;             -- two digits + LF
  constant ZERO_ASCII_C : natural := 48;           -- character'pos('0')

  type demo_state_t is (WAIT_HDR1, WAIT_HDR2, LOAD_IMAGE, CLASSIFY, REPLY);

  signal state       : demo_state_t := WAIT_HDR1;
  signal byte_count  : integer range 0 to 255 := 0;
  signal tx_idx      : integer range 0 to REPLY_LEN_C - 1 := 0;

  signal rx_data     : std_logic_vector(7 downto 0) := (others => '0');
  signal rx_valid    : std_logic := '0';

  signal core_start  : std_logic := '0';
  signal core_valid  : std_logic := '0';
  signal core_done   : std_logic := '0';
  signal core_id     : std_logic_vector(5 downto 0) := (others => '0');
  signal result_id   : std_logic_vector(5 downto 0) := (others => '0');
  signal id_int      : integer range 0 to 63 := 0;

  signal tx_start    : std_logic := '0';
  signal tx_data     : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_busy     : std_logic := '0';
  signal tx_done     : std_logic := '0';

begin

  id_int <= to_integer(unsigned(result_id));
  busy_o <= '0' when state = WAIT_HDR1 else '1';

  -- Fixed-length reply: "NN\n". 48 is ASCII '0'; 10 is ASCII LF.
  with tx_idx select
    tx_data <= std_logic_vector(to_unsigned(ZERO_ASCII_C + id_int / 10, 8)) when 0,
               std_logic_vector(to_unsigned(ZERO_ASCII_C + id_int rem 10, 8)) when 1,
               x"0A" when others;

  -- The second header byte starts the core; image bytes follow with valid.
  core_start <= '1' when (state = WAIT_HDR2 and rx_valid = '1' and
                          rx_data = HDR2_C) else '0';
  core_valid <= rx_valid when state = LOAD_IMAGE else '0';

  u_rx : entity work.uart_rx(rtl)
    generic map (CLK_HZ_G => CLK_HZ_G, BAUD_G => BAUD_G)
    port map (clk => clk, rst => rst, rx_i => rx_i,
              data_o => rx_data, valid_o => rx_valid);

  u_core : entity work.face_id_top(rtl)
    port map (
      clk           => clk,
      rst           => rst,
      start         => core_start,
      pixel_i       => rx_data,
      pixel_valid   => core_valid,
      done          => core_done,
      person_id     => core_id,
      best_distance => open
    );

  u_tx : entity work.uart_tx(rtl)
    generic map (CLK_HZ_G => CLK_HZ_G, BAUD_G => BAUD_G)
    port map (clk => clk, rst => rst, start_i => tx_start, data_i => tx_data,
              tx_o => tx_o, busy_o => tx_busy, done_o => tx_done);

  u_display : entity work.person_display(rtl)
    port map (person_id_i => result_id, led_o => led_o,
              tens_o => seg_tens_o, ones_o => seg_ones_o);

  p_demo : process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state      <= WAIT_HDR1;
        byte_count <= 0;
        tx_idx     <= 0;
        tx_start   <= '0';
        result_id  <= (others => '0');
      else
        tx_start <= '0';                    -- default: one-clock pulse
        case state is
          when WAIT_HDR1 =>
            if rx_valid = '1' and rx_data = HDR1_C then
              state <= WAIT_HDR2;
            end if;

          when WAIT_HDR2 =>
            if rx_valid = '1' then
              if rx_data = HDR2_C then
                state      <= LOAD_IMAGE;
                byte_count <= 0;
              else
                state <= WAIT_HDR1;         -- bad header, resynchronise
              end if;
            end if;

          when LOAD_IMAGE =>
            if rx_valid = '1' then
              if byte_count = 255 then
                state <= CLASSIFY;          -- 256 pixels received
              else
                byte_count <= byte_count + 1;
              end if;
            end if;

          when CLASSIFY =>
            if core_done = '1' then
              result_id <= core_id;
              tx_idx    <= 0;
              tx_start  <= '1';             -- send the first reply byte
              state     <= REPLY;
            end if;

          when REPLY =>
            if tx_done = '1' and tx_busy = '0' then
              if tx_idx = REPLY_LEN_C - 1 then
                state  <= WAIT_HDR1;
                tx_idx <= 0;
              else
                tx_idx   <= tx_idx + 1;
                tx_start <= '1';            -- next reply byte
              end if;
            end if;

          when others =>
            state <= WAIT_HDR1;
        end case;
      end if;
    end if;
  end process p_demo;

end architecture rtl;
