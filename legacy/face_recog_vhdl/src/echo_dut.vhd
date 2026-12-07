--------------------------------------------------------------------------------
-- echo_dut.vhd
--
-- Minimal synchronous echo DUT used by tb/tb_image_reader.vhd.
-- It registers the incoming pixel whenever pixel_valid is high and presents
-- the registered value on echo_o together with a registered echo_valid pulse
-- one clock later.  This gives the image-reader testbench a real device to
-- check every transmitted pixel against.
--
-- Language target: VHDL-93 subset (compatible with Xilinx ISE 14.7).
--   * explicit sensitivity lists, no process(all)
--   * no VHDL-2008-only constructs, no real/float, no simulator calls
--   * only ieee.std_logic_1164 / ieee.numeric_std / work.pkg_face
--   * no file I/O in this RTL unit
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.pkg_face.all;

entity echo_dut is
  port (
    clk         : in  std_logic;                          -- system clock
    rst_n       : in  std_logic;                          -- async active-low reset
    pixel_i     : in  std_logic_vector(PIXEL_W - 1 downto 0);
    pixel_valid : in  std_logic;                          -- pixel_i is valid this cycle
    echo_o      : out std_logic_vector(PIXEL_W - 1 downto 0);
    echo_valid  : out std_logic                           -- echo_o is valid this cycle
  );
end entity echo_dut;

architecture rtl of echo_dut is

  signal echo_data_reg : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal echo_val_reg  : std_logic := '0';

begin

  -- Registered outputs (stable for the whole cycle after the sampling edge).
  echo_o     <= echo_data_reg;
  echo_valid <= echo_val_reg;

  ----------------------------------------------------------------------------
  -- Sample one pixel per clock when pixel_valid is asserted.
  ----------------------------------------------------------------------------
  p_echo : process(clk, rst_n)
  begin
    if rst_n = '0' then
      echo_data_reg <= (others => '0');
      echo_val_reg  <= '0';
    elsif rising_edge(clk) then
      if pixel_valid = '1' then
        echo_data_reg <= pixel_i;
        echo_val_reg  <= '1';
      else
        echo_val_reg  <= '0';
      end if;
    end if;
  end process p_echo;

end architecture rtl;
