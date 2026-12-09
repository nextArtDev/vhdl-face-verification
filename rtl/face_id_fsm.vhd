--------------------------------------------------------------------------------
-- face_id_fsm.vhd
--
-- Controller for the serial SAD nearest-neighbour search.
--
-- States: IDLE -> LOAD_QUERY -> COMPARE -> CMP_LAST -> UPDATE_MIN -> DONE -> IDLE
--          CMP_LAST is the one-cycle pipeline drain of COMPARE (the registered
--          memories deliver the final pixel's difference one edge later).
--
-- Timings (defaults: 200 templates x 256 pixels):
--   LOAD_QUERY : 256 clocks, one pixel written per pixel_valid
--   COMPARE    : 256 clocks, one template pixel difference per clock after a
--                one-cycle fill (the address is presented one edge before the
--                registered ROM/RAM data is consumed)
--   CMP_LAST   : 1 clock, accumulates the final pixel difference
--   UPDATE_MIN : 1 clock per template, latches min + person ID
--   DONE       : 1 clock, done pulse
--
-- The flattened template address is template_index & pixel_index, i.e.
-- template_index * IMG_PIXELS + pixel_index. PERSON_ID_OF_TEMPLATE in
-- templates_pkg maps template_index -> person number (1..40); the top level
-- uses it, so no divider is needed in hardware.
--
-- VHDL-93 only, single clock, synchronous reset, no latches/tri-states, no
-- file I/O. PIXELS_PER_CLK=4 is reserved for a later parallel datapath.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity face_id_fsm is
  generic (
    TEMPLATES_N  : natural := 200;
    IMG_PIXELS   : natural := 256;
    PIXEL_ADDR_W : natural := 8;    -- log2(IMG_PIXELS)
    TPL_IDX_W    : natural := 8;    -- log2(TEMPLATES_N)
    ROM_ADDR_W   : natural := 16    -- TPL_IDX_W + PIXEL_ADDR_W
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;                       -- synchronous reset
    start   : in  std_logic;
    pixel_valid : in std_logic;

    pixel_count_o  : out std_logic_vector(PIXEL_ADDR_W - 1 downto 0) := (others => '0');
    pixel_addr_o   : out std_logic_vector(PIXEL_ADDR_W - 1 downto 0) := (others => '0');
    template_idx_o : out std_logic_vector(TPL_IDX_W - 1 downto 0) := (others => '0');
    rom_addr_o     : out std_logic_vector(ROM_ADDR_W - 1 downto 0) := (others => '0');

    load_we_o     : out std_logic := '0';
    acc_clear_o   : out std_logic := '0';
    acc_enable_o  : out std_logic := '0';
    min_clear_o   : out std_logic := '0';
    min_valid_o   : out std_logic := '0';
    done_o        : out std_logic := '0';
    busy_o        : out std_logic := '0';
    state_debug_o : out std_logic_vector(2 downto 0) := "000"
  );
end entity face_id_fsm;

architecture rtl of face_id_fsm is

  type fsm_state_t is (IDLE, LOAD_QUERY, COMPARE, CMP_LAST, UPDATE_MIN, DONE);

  signal state       : fsm_state_t := IDLE;
  signal next_state  : fsm_state_t := IDLE;
  signal load_count  : integer range 0 to IMG_PIXELS - 1 := 0;
  signal pixel_idx   : integer range 0 to IMG_PIXELS - 1 := 0;
  signal template_idx: integer range 0 to TEMPLATES_N - 1 := 0;
  signal cmp_valid   : std_logic := '0';   -- 0 on the first COMPARE edge

begin

  -- Combinational controls. All are sampled only on rising_edge(clk) by the
  -- datapath blocks in face_id_top.
  busy_o     <= '0' when state = IDLE else '1';
  done_o     <= '1' when state = DONE else '0';
  load_we_o  <= '1' when (state = LOAD_QUERY and pixel_valid = '1') else '0';
  acc_clear_o <= '1' when (state = LOAD_QUERY or state = UPDATE_MIN) else '0';
  acc_enable_o <= '1' when ((state = COMPARE and cmp_valid = '1') or
                            state = CMP_LAST) else '0';
  min_clear_o <= '1' when state = IDLE else '0';
  min_valid_o <= '1' when state = UPDATE_MIN else '0';

  pixel_count_o <= std_logic_vector(to_unsigned(load_count, PIXEL_ADDR_W))
                   when state = LOAD_QUERY else (others => '0');
  pixel_addr_o <= std_logic_vector(to_unsigned(pixel_idx, PIXEL_ADDR_W))
                  when (state = COMPARE or state = CMP_LAST) else (others => '0');
  template_idx_o <= std_logic_vector(to_unsigned(template_idx, TPL_IDX_W));
  rom_addr_o <= (std_logic_vector(to_unsigned(template_idx, TPL_IDX_W)) &
                 std_logic_vector(to_unsigned(pixel_idx, PIXEL_ADDR_W)))
                when (state = COMPARE or state = CMP_LAST) else (others => '0');

  state_debug_o <= "000" when state = IDLE else
                   "001" when state = LOAD_QUERY else
                   "010" when state = COMPARE else
                   "011" when state = CMP_LAST else
                   "100" when state = UPDATE_MIN else
                   "101";                              -- DONE

  p_next : process(state, start, pixel_valid, load_count, pixel_idx, template_idx)
  begin
    next_state <= state;
    case state is
      when IDLE =>
        if start = '1' then
          next_state <= LOAD_QUERY;
        end if;
      when LOAD_QUERY =>
        if pixel_valid = '1' and load_count = IMG_PIXELS - 1 then
          next_state <= COMPARE;
        end if;
      when COMPARE =>
        if pixel_idx = IMG_PIXELS - 1 then
          next_state <= CMP_LAST;
        end if;
      when CMP_LAST =>
        next_state <= UPDATE_MIN;
      when UPDATE_MIN =>
        if template_idx = TEMPLATES_N - 1 then
          next_state <= DONE;
        else
          next_state <= COMPARE;
        end if;
      when DONE =>
        next_state <= IDLE;
      when others =>
        next_state <= IDLE;
    end case;
  end process p_next;

  p_seq : process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state        <= IDLE;
        load_count   <= 0;
        pixel_idx    <= 0;
        template_idx <= 0;
        cmp_valid    <= '0';
      else
        state <= next_state;

        case state is
          when IDLE =>
            load_count  <= 0;
            cmp_valid   <= '0';

          when LOAD_QUERY =>
            if pixel_valid = '1' then
              if load_count < IMG_PIXELS - 1 then
                load_count <= load_count + 1;
              end if;
            end if;
            if next_state = COMPARE then
              pixel_idx    <= 0;
              template_idx <= 0;
              cmp_valid    <= '0';
            end if;

          when COMPARE =>
            cmp_valid <= '1';          -- data captured at this edge is usable next
            if pixel_idx < IMG_PIXELS - 1 then
              pixel_idx <= pixel_idx + 1;
            end if;

          when CMP_LAST =>
            cmp_valid <= '0';

          when UPDATE_MIN =>
            pixel_idx <= 0;
            cmp_valid <= '0';
            if template_idx < TEMPLATES_N - 1 then
              template_idx <= template_idx + 1;
            end if;

          when DONE =>
            null;

          when others =>
            state <= IDLE;
        end case;
      end if;
    end if;
  end process p_seq;

end architecture rtl;
