--------------------------------------------------------------------------------
-- img_buffer.vhd
--
-- Synchronous single-port RAM holding one 64x64 grayscale image:
--   4096 locations x 8 bits, addressed by a 12-bit bus (log2(4096) = 12).
--   Storage uses pixel_image_t / pixel_array_t from pkg_face.
--
-- BRAM-friendly inference rules followed here:
--   * ONE address bus shared by read and write (true single-port RAM).
--   * Synchronous write and synchronous read, both on rising_edge(clk).
--   * Registered read data -- no asynchronous/combinational read path.
--   * NO initial value on the memory array (an initialised array infers
--     distributed RAM / LUTs instead of a block RAM in Xilinx tools).
--   * Clean, flat address: no address arithmetic inside the RAM; the caller
--     supplies a registered address counter directly.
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

entity img_buffer is
  generic (
    ADDR_W : natural := 12                 -- log2(IMG_PIXELS) = log2(4096)
  );
  port (
    clk    : in  std_logic;
    we_i   : in  std_logic;                 -- write enable (active high)
    addr_i : in  std_logic_vector(ADDR_W - 1 downto 0);
    din_i  : in  std_logic_vector(PIXEL_W - 1 downto 0);
    dout_o : out std_logic_vector(PIXEL_W - 1 downto 0)
  );
end entity img_buffer;

architecture rtl of img_buffer is

  -- Deliberately uninitialised: required for clean BRAM inference.
  signal mem      : pixel_image_t;
  signal dout_reg : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');

begin

  -- Registered output is driven from a plain internal register.
  dout_o <= dout_reg;

  ----------------------------------------------------------------------------
  -- Write path: one byte written per rising edge when we_i is high.
  ----------------------------------------------------------------------------
  p_write : process(clk)
  begin
    if rising_edge(clk) then
      if we_i = '1' then
        mem(to_integer(unsigned(addr_i))) <= din_i;
      end if;
    end if;
  end process p_write;

  ----------------------------------------------------------------------------
  -- Read path: same address bus, output registered on the rising edge.
  -- This two-process form is the canonical single-port synchronous-RAM
  -- template used by Xilinx ISE / Vivado for BRAM inference.
  ----------------------------------------------------------------------------
  p_read : process(clk)
  begin
    if rising_edge(clk) then
      dout_reg <= mem(to_integer(unsigned(addr_i)));
    end if;
  end process p_read;

end architecture rtl;
