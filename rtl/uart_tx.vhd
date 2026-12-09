--------------------------------------------------------------------------------
-- uart_tx.vhd
--
-- Optional-hardware-demo UART transmitter: 8N1, LSB first. One start bit ('0'),
-- eight data bits, one stop bit ('1'), each one baud period long.
--
-- start_i is a one-clock pulse sampled when busy_o = '0'; data_i is latched at
-- that edge. done_o is a one-clock pulse in the cycle after the stop bit has
-- completed, which the demo wrapper uses to advance through its reply.
--
-- VHDL-93 only, single clock, synchronous reset, no latches/tri-states.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_tx is
  generic (
    CLK_HZ_G : positive := 50000000;
    BAUD_G   : positive := 115200
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;                    -- synchronous reset
    start_i : in  std_logic;                    -- send data_i (idle when busy)
    data_i  : in  std_logic_vector(7 downto 0);
    tx_o    : out std_logic;                    -- serial output (idle high)
    busy_o  : out std_logic;
    done_o  : out std_logic                     -- one-clock end-of-frame strobe
  );
end entity uart_tx;

architecture rtl of uart_tx is

  constant CLKS_PER_BIT_C : natural := CLK_HZ_G / BAUD_G;

  type tx_state_t is (IDLE, START_BIT, DATA_BITS, STOP_BIT);

  signal state     : tx_state_t := IDLE;
  signal bit_count : integer range 0 to 7 := 0;
  signal clk_count : integer range 0 to CLKS_PER_BIT_C - 1 := 0;
  signal shift_reg : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_s      : std_logic := '1';
  signal busy_s    : std_logic := '0';
  signal done_s    : std_logic := '0';

begin

  assert CLKS_PER_BIT_C >= 4
    report "uart_tx: CLK_HZ_G / BAUD_G must be at least 4" severity failure;

  tx_o   <= tx_s;
  busy_o <= busy_s;
  done_o <= done_s;

  p_tx : process(clk)
  begin
    if rising_edge(clk) then
      done_s <= '0';                        -- default: one-clock strobe
      if rst = '1' then
        state     <= IDLE;
        bit_count <= 0;
        clk_count <= 0;
        shift_reg <= (others => '0');
        tx_s      <= '1';
        busy_s    <= '0';
      else
        case state is
          when IDLE =>
            if start_i = '1' then
              shift_reg <= data_i;
              bit_count <= 0;
              clk_count <= 0;
              state     <= START_BIT;
              busy_s    <= '1';
              tx_s      <= '0';             -- start bit
            else
              tx_s   <= '1';                -- idle high
              busy_s <= '0';
            end if;

          when START_BIT =>
            if clk_count = CLKS_PER_BIT_C - 1 then
              clk_count <= 0;
              state     <= DATA_BITS;
              tx_s      <= shift_reg(0);    -- first data bit (LSB)
              shift_reg <= '0' & shift_reg(7 downto 1);
            else
              clk_count <= clk_count + 1;
            end if;

          when DATA_BITS =>
            if clk_count = CLKS_PER_BIT_C - 1 then
              clk_count <= 0;
              if bit_count = 7 then
                state <= STOP_BIT;
                tx_s  <= '1';               -- stop bit
              else
                bit_count <= bit_count + 1;
                tx_s      <= shift_reg(0);
                shift_reg <= '0' & shift_reg(7 downto 1);
              end if;
            else
              clk_count <= clk_count + 1;
            end if;

          when STOP_BIT =>
            if clk_count = CLKS_PER_BIT_C - 1 then
              clk_count <= 0;
              state     <= IDLE;
              busy_s    <= '0';
              done_s    <= '1';
              tx_s      <= '1';
            else
              clk_count <= clk_count + 1;
            end if;

          when others =>
            state <= IDLE;
        end case;
      end if;
    end if;
  end process p_tx;

end architecture rtl;
