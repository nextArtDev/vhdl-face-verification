--------------------------------------------------------------------------------
-- face_id_top.vhd
--
-- Top level of the 40-person identification core.
--
-- Protocol: pulse start for one clock, stream exactly 256 pixels with
-- pixel_valid (raster order), then wait for the one-cycle done pulse. While
-- done is high, person_id (1..40) and best_distance are valid.
--
-- One serial SAD datapath:
--   query RAM (256x8, distributed) ---> abs_diff ---> sad_accumulator
--   template ROM (51200x8, from templates_pkg) --->  |
--   min_tracker <-- accumulator sum + PERSON_ID_OF_TEMPLATE(template_index)
--
-- Template index -> person mapping is explicit: the generated package
-- provides PERSON_ID_OF_TEMPLATE(t), so no divider by K is needed in hardware.
--
-- PIXELS_PER_CLK_G is a placeholder for a future 4-pixel-wide datapath. Only
-- the serial value (1) is implemented; other values fail at elaboration.
--
-- VHDL-93 only, single clock, synchronous reset, no latches/tri-states, no
-- file I/O in synthesizable code.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.templates_pkg.all;

entity face_id_top is
  generic (
    PIXELS_PER_CLK_G : natural := 1   -- 1 now; 4 reserved for a later variant
  );
  port (
    clk           : in  std_logic;
    rst           : in  std_logic;                    -- synchronous reset
    start         : in  std_logic;
    pixel_i       : in  std_logic_vector(PIXEL_W - 1 downto 0);
    pixel_valid   : in  std_logic;
    done          : out std_logic;
    person_id     : out std_logic_vector(5 downto 0);  -- 1..40, 0 = idle
    best_distance : out std_logic_vector(15 downto 0)
  );
end entity face_id_top;

architecture rtl of face_id_top is

  function bits_needed(n : natural) return natural is
    variable v     : natural := n;
    variable count : natural := 0;
  begin
    if n <= 1 then
      return 1;
    end if;
    while v > 0 loop
      count := count + 1;
      v := v / 2;
    end loop;
    return count;
  end function bits_needed;

  constant PIXEL_ADDR_W_C : natural := bits_needed(IMG_PIXELS - 1);     -- 8
  constant TPL_IDX_W_C    : natural := bits_needed(TEMPLATES_N - 1);   -- 8
  constant ROM_ADDR_W_C   : natural := TPL_IDX_W_C + PIXEL_ADDR_W_C;   -- 16

  -- Query image memory: 256 x 8 distributed RAM, synchronous write and read.
  signal query_mem : pixel_vector_t(0 to IMG_PIXELS - 1) := (others => (others => '0'));
  signal query_dout : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal rom_dout   : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal diff       : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal sad_sum    : std_logic_vector(15 downto 0) := (others => '0');
  signal min_dist   : std_logic_vector(15 downto 0);

  -- FSM / datapath control
  signal load_we    : std_logic := '0';
  signal acc_clear  : std_logic := '0';
  signal acc_enable : std_logic := '0';
  signal min_clear  : std_logic := '0';
  signal min_valid  : std_logic := '0';
  signal pixel_count : std_logic_vector(PIXEL_ADDR_W_C - 1 downto 0) := (others => '0');
  signal pixel_addr  : std_logic_vector(PIXEL_ADDR_W_C - 1 downto 0) := (others => '0');
  signal template_idx : std_logic_vector(TPL_IDX_W_C - 1 downto 0) := (others => '0');
  signal rom_addr     : std_logic_vector(ROM_ADDR_W_C - 1 downto 0) := (others => '0');
  signal person_from_rom : std_logic_vector(5 downto 0) := (others => '0');

begin

  assert PIXELS_PER_CLK_G = 1
    report "face_id_top: only the serial (PIXELS_PER_CLK_G = 1) datapath is implemented"
    severity failure;

  best_distance  <= min_dist;
  -- Explicit template-index -> person lookup: no divide-by-K in hardware.
  person_from_rom <= PERSON_ID_OF_TEMPLATE(to_integer(unsigned(template_idx)));

  u_fsm : entity work.face_id_fsm(rtl)
    generic map (
      TEMPLATES_N  => TEMPLATES_N,
      IMG_PIXELS   => IMG_PIXELS,
      PIXEL_ADDR_W => PIXEL_ADDR_W_C,
      TPL_IDX_W    => TPL_IDX_W_C,
      ROM_ADDR_W   => ROM_ADDR_W_C
    )
    port map (
      clk            => clk,
      rst            => rst,
      start          => start,
      pixel_valid    => pixel_valid,
      pixel_count_o  => pixel_count,
      pixel_addr_o   => pixel_addr,
      template_idx_o => template_idx,
      rom_addr_o     => rom_addr,
      load_we_o      => load_we,
      acc_clear_o    => acc_clear,
      acc_enable_o   => acc_enable,
      min_clear_o    => min_clear,
      min_valid_o    => min_valid,
      done_o         => done,
      busy_o         => open,
      state_debug_o  => open
    );

  p_query_mem : process(clk)
  begin
    if rising_edge(clk) then
      if load_we = '1' then
        query_mem(to_integer(unsigned(pixel_count))) <= pixel_i;
      end if;
      query_dout <= query_mem(to_integer(unsigned(pixel_addr)));
    end if;
  end process p_query_mem;

  u_rom : entity work.template_rom(rtl)
    generic map (ADDR_W => ROM_ADDR_W_C)
    port map (clk => clk, rst => rst, addr_i => rom_addr, dout_o => rom_dout);

  u_abs : entity work.abs_diff(rtl)
    generic map (DATA_W => PIXEL_W)
    port map (a => query_dout, b => rom_dout, y => diff);

  u_sad : entity work.sad_accumulator(rtl)
    generic map (N => IMG_PIXELS, DATA_W => PIXEL_W, ACC_W => 16)
    port map (clk => clk, rst => rst, clear => acc_clear, enable => acc_enable,
              data_i => diff, sum_o => sad_sum);

  u_min : entity work.min_tracker(rtl)
    generic map (DIST_W => 16, PERSON_ID_W => 6)
    port map (
      clk      => clk,
      rst      => rst,
      clear    => min_clear,
      valid    => min_valid,
      dist_i   => sad_sum,
      id_i     => person_from_rom,
      min_o    => min_dist,
      person_o => person_id
    );

end architecture rtl;
