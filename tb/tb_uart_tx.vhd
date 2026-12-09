--------------------------------------------------------------------------------
-- tb_uart_tx.vhd
--
-- Self-checking VHDL-93 testbench for rtl/uart_tx.vhd. Four bytes are sent and
-- the serial line is decoded bit by bit: start bit low, eight LSB-first data
-- bits, stop bit high. A monitor also counts the one-clock done_o strobes.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_uart_tx is
  generic (
    CLK_HZ_G : positive := 50000000;
    BAUD_G   : positive := 115200
  );
end entity tb_uart_tx;

architecture sim of tb_uart_tx is

  constant CLK_PERIOD_C : time := 20 ns;
  constant BIT_PERIOD_C : time := (CLK_HZ_G / BAUD_G) * CLK_PERIOD_C;
  constant FRAME_PERIOD_C : time := 10 * BIT_PERIOD_C;

  type byte_array_t is array (natural range <>) of std_logic_vector(7 downto 0);
  constant SEND_C : byte_array_t(0 to 3) := (x"00", x"FF", x"A5", x"3C");

  signal clk       : std_logic := '0';
  signal rst       : std_logic := '0';
  signal start     : std_logic := '0';
  signal data      : std_logic_vector(7 downto 0) := (others => '0');
  signal tx        : std_logic := '1';
  signal busy      : std_logic := '0';
  signal done_pulse: std_logic := '0';
  signal done_seen : integer := 0;

begin

  clk <= not clk after CLK_PERIOD_C / 2;

  dut : entity work.uart_tx(rtl)
    generic map (CLK_HZ_G => CLK_HZ_G, BAUD_G => BAUD_G)
    port map (clk => clk, rst => rst, start_i => start, data_i => data,
              tx_o => tx, busy_o => busy, done_o => done_pulse);

  p_monitor : process(clk)
  begin
    if rising_edge(clk) then
      if done_pulse = '1' then
        done_seen <= done_seen + 1;
      end if;
    end if;
  end process p_monitor;

  p_stim : process

    procedure check_frame(constant value : in std_logic_vector(7 downto 0);
                          variable errors : inout integer) is
      variable got : std_logic_vector(7 downto 0) := (others => '0');
    begin
      wait until tx = '0' for 2 * FRAME_PERIOD_C;
      if tx /= '0' then
        errors := errors + 1;
        report "FAIL: uart_tx start bit never appeared" severity error;
        return;
      end if;
      wait for BIT_PERIOD_C / 2;               -- centre of the start bit
      if tx /= '0' then
        errors := errors + 1;
        report "FAIL: uart_tx start bit too short" severity error;
      end if;
      wait for BIT_PERIOD_C / 2;               -- start of data bit 0
      for i in 0 to 7 loop
        wait for BIT_PERIOD_C / 2;             -- centre of data bit i
        got(i) := tx;
        wait for BIT_PERIOD_C / 2;
      end loop;
      wait for BIT_PERIOD_C / 2;               -- centre of the stop bit
      if tx /= '1' then
        errors := errors + 1;
        report "FAIL: uart_tx stop bit is not high" severity error;
      end if;
      if got /= value then
        errors := errors + 1;
        report "FAIL: uart_tx sent " &
               integer'image(to_integer(unsigned(got))) & ", expected " &
               integer'image(to_integer(unsigned(value))) severity error;
      end if;
    end procedure check_frame;

    variable errors : integer := 0;
  begin
    rst <= '1';
    data <= (others => '0');
    wait for 2 * CLK_PERIOD_C;
    wait until rising_edge(clk);
    rst <= '0';
    wait until rising_edge(clk);

    for i in SEND_C'range loop
      data <= SEND_C(i);
      wait until rising_edge(clk);
      start <= '1';
      wait until rising_edge(clk);
      start <= '0';
      check_frame(SEND_C(i), errors);
      wait until busy = '0' for FRAME_PERIOD_C;
      if busy /= '0' then
        errors := errors + 1;
        report "FAIL: uart_tx busy stuck high after frame " &
               integer'image(i) severity error;
      end if;
      wait until rising_edge(clk);
    end loop;

    wait for 2 * CLK_PERIOD_C;           -- let the final done strobe be counted
    if done_seen /= SEND_C'length then
      errors := errors + 1;
      report "FAIL: uart_tx emitted " & integer'image(done_seen) &
             " done strobes, expected " & integer'image(SEND_C'length)
        severity error;
    end if;

    assert errors = 0
      report "FAIL: tb_uart_tx mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: uart_tx sent " & integer'image(SEND_C'length) &
           " frames, LSB first, with correct start/stop bits" severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_stim;

end architecture sim;
