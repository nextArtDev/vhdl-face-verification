--------------------------------------------------------------------------------
-- uart_rx.vhd
--
-- Optional-hardware-demo UART receiver: 8 data bits, no parity, 1 stop bit
-- (8N1), LSB first, 16x oversampling. No VHDL-2008, no file I/O, one clock,
-- synchronous reset -- safe for XST 14.7.
--
-- The line is synchronised with two flip-flops. A falling edge starts a frame;
-- the centre of the start bit is sampled 8 baud ticks later, then each data bit
-- is sampled at its centre (every 16 ticks). A frame is accepted only when the
-- stop bit reads '1'; glitches shorter than half a start bit are ignored.
-- data_o/valid_o are registered: valid_o is a one-clock strobe.
--
-- Default 50 MHz / 115200 baud gives 434 clocks per bit and 27 clocks per
-- oversampling tick (0.47% baud error, well inside the 8N1 tolerance).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_rx is
  generic (
    CLK_HZ_G : positive := 50000000;  -- system clock in Hz
    BAUD_G   : positive := 115200     -- serial baud rate
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;                    -- synchronous reset
    rx_i    : in  std_logic;                    -- serial input (idle high)
    data_o  : out std_logic_vector(7 downto 0);
    valid_o : out std_logic                     -- one-clock data strobe
  );
end entity uart_rx;

architecture rtl of uart_rx is

  constant CLKS_PER_BIT_C : natural := CLK_HZ_G / BAUD_G;
  constant TICKS_PER_BIT_C : natural := 16;
  constant TICK_DIV_C     : natural := CLKS_PER_BIT_C / TICKS_PER_BIT_C;

  type rx_state_t is (IDLE, START_BIT, DATA_BITS, STOP_BIT);

  signal state       : rx_state_t := IDLE;
  signal rx_sync     : std_logic_vector(1 downto 0) := "11";
  signal tick_count  : integer range 0 to TICK_DIV_C - 1 := 0;
  signal tick_s      : std_logic := '0';
  signal sample_cnt  : integer range 0 to TICKS_PER_BIT_C - 1 := 0;
  signal bit_cnt     : integer range 0 to 7 := 0;
  signal shift_reg   : std_logic_vector(7 downto 0) := (others => '0');
  signal data_s      : std_logic_vector(7 downto 0) := (others => '0');
  signal valid_s     : std_logic := '0';

begin

  assert CLKS_PER_BIT_C >= 32
    report "uart_rx: CLK_HZ_G / BAUD_G must be at least 32 for 16x oversampling"
    severity failure;
  assert TICK_DIV_C >= 1
    report "uart_rx: baud rate too high for CLK_HZ_G" severity failure;

  data_o  <= data_s;
  valid_o <= valid_s;

  -- Baud tick: one pulse every TICK_DIV_C clock cycles (16 per serial bit).
  p_baud_tick : process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        tick_count <= 0;
        tick_s     <= '0';
      elsif tick_count = TICK_DIV_C - 1 then
        tick_count <= 0;
        tick_s     <= '1';
      else
        tick_count <= tick_count + 1;
        tick_s     <= '0';
      end if;
    end if;
  end process p_baud_tick;

  -- Two-flop synchroniser for the asynchronous serial input.
  p_sync : process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        rx_sync <= "11";
      else
        rx_sync <= rx_sync(0) & rx_i;
      end if;
    end if;
  end process p_sync;

  p_rx : process(clk)
  begin
    if rising_edge(clk) then
      valid_s <= '0';                       -- default: strobe lasts one clock
      if rst = '1' then
        state      <= IDLE;
        sample_cnt <= 0;
        bit_cnt    <= 0;
        shift_reg  <= (others => '0');
        data_s     <= (others => '0');
      else
        case state is
          when IDLE =>
            if rx_sync(1) = '1' and rx_sync(0) = '0' then
              state      <= START_BIT;     -- start-bit falling edge
              sample_cnt <= 0;
            end if;

          when START_BIT =>
            if tick_s = '1' then
              if rx_sync(1) = '1' then
                state <= IDLE;             -- glitch, not a real start bit
              elsif sample_cnt = TICKS_PER_BIT_C / 2 - 1 then
                state      <= DATA_BITS;   -- centre of the start bit reached
                sample_cnt <= 0;
                bit_cnt    <= 0;
              else
                sample_cnt <= sample_cnt + 1;
              end if;
            end if;

          when DATA_BITS =>
            if tick_s = '1' then
              if sample_cnt = TICKS_PER_BIT_C - 1 then
                -- Sample at the centre of the current data bit (LSB first).
                shift_reg <= rx_sync(1) & shift_reg(7 downto 1);
                if bit_cnt = 7 then
                  state      <= STOP_BIT;
                  sample_cnt <= 0;
                else
                  bit_cnt    <= bit_cnt + 1;
                  sample_cnt <= 0;
                end if;
              else
                sample_cnt <= sample_cnt + 1;
              end if;
            end if;

          when STOP_BIT =>
            if tick_s = '1' then
              if sample_cnt = TICKS_PER_BIT_C - 1 then
                if rx_sync(1) = '1' then
                  data_s  <= shift_reg;    -- valid frame
                  valid_s <= '1';
                end if;                    -- stop bit low: drop the frame
                state <= IDLE;
              else
                sample_cnt <= sample_cnt + 1;
              end if;
            end if;

          when others =>
            state <= IDLE;
        end case;
      end if;
    end if;
  end process p_rx;

end architecture rtl;
