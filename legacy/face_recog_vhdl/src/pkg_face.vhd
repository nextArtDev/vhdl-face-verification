--------------------------------------------------------------------------------
-- pkg_face.vhd
--
-- Shared constants and types for the face-recognition VHDL project.
--
-- Language target: VHDL-93 subset (compatible with Xilinx ISE 14.7).
--   * no process(all), no ieee.fixed_pkg, no std.env.stop
--   * no VHDL-2008-only constructs, no real/float types
--   * explicit sensitivity lists everywhere (no processes here)
--   * IEEE libraries limited to std_logic_1164 / numeric_std usage
--
-- NOTE: This package contains no file I/O and no simulator tool calls; it is
--       safe for synthesis. File I/O belongs in tb/ only.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

package pkg_face is

  ------------------------------------------------------------------------------
  -- Fixed project constants (frozen in PROJECT_CONTEXT.md)
  ------------------------------------------------------------------------------
  constant IMG_W       : natural := 64;  -- image width  (pixels)
  constant IMG_H       : natural := 64;  -- image height (pixels)
  constant PIXEL_W     : natural := 8;   -- bits per grayscale pixel
  constant NUM_IMAGES  : natural := 10;  -- reference images in the gallery
  constant ID_W        : natural := 4;   -- width of the reported identity index

  ------------------------------------------------------------------------------
  -- Derived constants
  ------------------------------------------------------------------------------
  constant IMG_PIXELS  : natural := IMG_W * IMG_H;  -- 4096 pixels per image

  -- LBP / feature-space sizing (used by the upgrade algorithm).
  constant LBP_BINS    : natural := 256;            -- 8-bit LBP -> 256 bins
  constant FEATURE_W   : natural := 16;             -- width of a histogram bin

  ------------------------------------------------------------------------------
  -- Shared types
  ------------------------------------------------------------------------------

  -- A flat image: pixels indexed 0 .. IMG_PIXELS-1, row-major order.
  -- Unconstrained array declared with VHDL-93 syntax (natural range <>).
  type pixel_array_t is array (natural range <>)
    of std_logic_vector(PIXEL_W - 1 downto 0);

  -- Constrained subtype representing exactly one 64x64 grayscale image.
  subtype pixel_image_t is pixel_array_t(0 to IMG_PIXELS - 1);

  -- A feature vector (e.g. an LBP histogram): bins indexed 0 .. N-1.
  -- Each bin is FEATURE_W bits wide so counters cannot overflow in VHDL-93.
  type feature_array_t is array (natural range <>)
    of std_logic_vector(FEATURE_W - 1 downto 0);

  -- Constrained subtype for the full 256-bin LBP histogram.
  subtype lbp_hist_t is feature_array_t(0 to LBP_BINS - 1);

end package pkg_face;

package body pkg_face is
end package body pkg_face;
