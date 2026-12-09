--------------------------------------------------------------------------------
-- tb_uart_rx.vhd
--
-- Self-checking VHDL-93 testbench for rtl/uart_rx.vhd. A local UART stimulus
-- sends six representative bytes (including 0x00, 0xFF and the demo header)
-- and an intentionally corrupted frame; the checker independently verifies
-- every received byte and that the bad frame is discarded.
--
-- No VHDL-2008, no file I/O. Ends with the project's SIM OK failing assert.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_uart_rx is
  generic (
    CLK_HZ_G : positive := 50000000;
    BAUD_G   : positive := 115200
  );
end entity tb_uart_rx;

architecture sim of tb_uart_rx is

  constant CLK_PERIOD_C : time := 20 ns;  -- matches CLK_HZ_G = 50 MHz
  constant BIT_PERIOD_C : time := (CLK_HZ_G / BAUD_G) * CLK_PERIOD_C;
  constant FRAME_PERIOD_C : time := 10 * BIT_PERIOD_C;

  type byte_array_t is array (natural range <>) of std_logic_vector(7 downto 0);
  constant EXPECTED_C : byte_array_t(0 to 5) := (
    x"00", x"FF", x"A5", x"5A", x"55", x"80"
  );

  signal clk        : std_logic := '0';
  signal rst        : std_logic := '0';
  signal rx         : std_logic := '1';
  signal rx_data    : std_logic_vector(7 downto 0) := (others => '0');
  signal rx_valid   : std_logic := '0';
  signal valid_seen : integer := 0;
  signal captured   : std_logic_vector(7 downto 0) := (others => '0');

begin

  clk <= not clk after CLK_PERIOD_C / 2;

  dut : entity work.uart_rx(rtl)
    generic map (CLK_HZ_G => CLK_HZ_G, BAUD_G => BAUD_G)
    port map (clk => clk, rst => rst, rx_i => rx,
              data_o => rx_data, valid_o => rx_valid);

  -- Independent pulse counter: also detects frames that should NOT be accepted.
  p_monitor : process(clk)
  begin
    if rising_edge(clk) then
      if rx_valid = '1' then
        valid_seen <= valid_seen + 1;
        captured   <= rx_data;
      end if;
    end if;
  end process p_monitor;

  p_stim : process

    procedure send_frame(constant value : in std_logic_vector(7 downto 0);
                         signal line : out std_logic) is
    begin
      line <= '0';                       -- start bit
      wait for BIT_PERIOD_C;
      for i in 0 to 7 loop                -- data, LSB first
        line <= value(i);
        wait for BIT_PERIOD_C;
      end loop;
      line <= '1';                       -- stop bit
      wait for BIT_PERIOD_C;
    end procedure send_frame;

    variable errors : integer := 0;
  begin
    rst <= '1';
    wait for 2 * CLK_PERIOD_C;
    wait until rising_edge(clk);
    rst <= '0';
    wait for 200 ns;                     -- let the input synchroniser settle

    for i in EXPECTED_C'range loop
      send_frame(EXPECTED_C(i), rx);
      wait until rising_edge(clk);
      wait for 1 ns;                     -- let the monitor capture the strobe
      if valid_seen /= i + 1 then
        errors := errors + 1;
        report "FAIL: uart_rx timeout waiting for byte " &
               integer'image(i) severity error;
      elsif captured /= EXPECTED_C(i) then
        errors := errors + 1;
        report "FAIL: uart_rx byte " & integer'image(i) & " = " &
               integer'image(to_integer(unsigned(captured))) & ", expected " &
               integer'image(to_integer(unsigned(EXPECTED_C(i))))
          severity error;
      end if;
    end loop;

    -- Corrupted frame: data 0x3C but the stop bit is held low.
    rx <= '0';
    wait for BIT_PERIOD_C;
    for i in 0 to 7 loop
      rx <= '0';
      wait for BIT_PERIOD_C;
    end loop;
    rx <= '0';                           -- invalid stop bit
    wait for BIT_PERIOD_C;
    rx <= '1';
    wait for 2 * FRAME_PERIOD_C;
    wait until rising_edge(clk);
    wait for 1 ns;

    if valid_seen /= EXPECTED_C'length then
      errors := errors + 1;
      report "FAIL: uart_rx accepted " & integer'image(valid_seen) &
             " frames, expected " & integer'image(EXPECTED_C'length) &
             " (bad stop bit must be dropped)" severity error;
    end if;

    assert errors = 0
      report "FAIL: tb_uart_rx mismatches = " & integer'image(errors)
      severity failure;
    report "PASS: uart_rx decoded " & integer'image(EXPECTED_C'length) &
           " frames and rejected the bad stop bit" severity note;
    assert false report "SIM OK" severity failure;
    wait;
  end process p_stim;

end architecture sim;
