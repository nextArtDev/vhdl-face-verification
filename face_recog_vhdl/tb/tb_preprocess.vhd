--------------------------------------------------------------------------------
-- tb_preprocess.vhd
--
-- Self-checking VHDL-93 testbench for PHASE 4.
--
-- Feeds a known ramp pattern (0, 16, 32, ... 224, 255, repeating every 16
-- pixels) into preprocess and verifies the contents of its second buffer.
-- With GAIN = 128 (normalization is the identity) and THRESH = 128 the exact
-- expected output for the first 16 input samples is:
--
--   input :   0  16  32  48  64  80  96 112 128 144 160 176 192 208 224 255
--   output:  00  00  00  00  00  00  00  00  FF  FF  FF  FF  FF  FF  FF  FF
--
-- All 4096 locations are checked against a computed reference (the same ramp
-- repeats 256 times), so the test covers the full image, not just the ramp.
--
-- Simulation ends with the required:
--     assert false report "SIM OK" severity failure;
-- (deliberately NOT std.env.stop, which is VHDL-2008 only).
--
-- VHDL-93 subset: explicit sensitivity lists on every process; no file I/O is
-- needed here (the stimulus is generated internally).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.pkg_face.all;

entity tb_preprocess is
  generic (
    GAIN   : integer := 128;
    THRESH : integer := 128
  );
end entity tb_preprocess;

architecture sim of tb_preprocess is

  constant CLK_HALF : time    := 5 ns;   -- 100 MHz clock
  constant ADDR_W   : natural := 12;     -- log2(4096)

  signal clk   : std_logic := '0';
  signal rst_n : std_logic := '0';

  -- preprocess ports.
  signal start    : std_logic := '0';
  signal busy     : std_logic := '0';
  signal done     : std_logic := '0';
  signal addr     : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');
  signal pixel_i  : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal rd_addr  : std_logic_vector(ADDR_W - 1 downto 0) := (others => '0');
  signal dout     : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal proc_do  : std_logic_vector(PIXEL_W - 1 downto 0) := (others => '0');
  signal proc_val : std_logic := '0';

  -- Readback / verdict controls.
  signal rb_start : std_logic := '0';
  signal rb_active : std_logic := '0';
  signal rb_done  : std_logic := '0';
  signal check_count    : integer := 0;
  signal mismatch_count : integer := 0;

  ----------------------------------------------------------------------------
  -- Avoid numeric_std warnings during the time-zero delta cycles, when the
  -- driven address may still be unresolved.
  ----------------------------------------------------------------------------
  function safe_to_int(s : std_logic_vector) return natural is
    variable v : std_logic_vector(s'range);
  begin
    v := s;
    for i in v'range loop
      if v(i) /= '0' and v(i) /= '1' then
        return 0;
      end if;
    end loop;
    return to_integer(unsigned(v));
  end function safe_to_int;

  ----------------------------------------------------------------------------
  -- Ramp value for pixel index n: 0,16,32,...,224,255 repeating every 16.
  ----------------------------------------------------------------------------
  function ramp_value(n : natural) return natural is
    variable k : natural := n mod 16;
  begin
    if k = 15 then
      return 255;
    else
      return k * 16;
    end if;
  end function ramp_value;

  ----------------------------------------------------------------------------
  -- Independently computed reference: normalize (GAIN/128, clamped) then
  -- binarize against THRESH.  This mirrors the RTL but is written separately
  -- so it acts as a genuine check of the DUT.
  ----------------------------------------------------------------------------
  function expected_value(n : natural; g : integer; t : integer)
    return std_logic_vector is
    variable pix    : integer;
    variable scaled : integer;
    variable res    : std_logic_vector(PIXEL_W - 1 downto 0);
  begin
    pix := ramp_value(n);
    scaled := (pix * g) / 128;
    if scaled > 255 then
      scaled := 255;
    end if;
    if scaled < 0 then
      scaled := 0;
    end if;
    if scaled >= t then
      res := (others => '1');
    else
      res := (others => '0');
    end if;
    return res;
  end function expected_value;

begin

  clk <= not clk after CLK_HALF;

  -- Ramp generator: preprocess presents addr_o = idx during both FETCH and
  -- WRITE, so driving pixel_i combinationally from addr makes pixel_i = ramp
  -- at the edge where the DUT captures it (equivalent to the registered
  -- source buffer used in face_recog_top).
  pixel_i <= std_logic_vector(
               to_unsigned(ramp_value(safe_to_int(addr)), PIXEL_W));

  ----------------------------------------------------------------------------
  -- Device under test.
  ----------------------------------------------------------------------------
  dut : entity work.preprocess(rtl)
    generic map (
      ADDR_W => ADDR_W,
      GAIN   => GAIN,
      THRESH => THRESH
    )
    port map (
      clk          => clk,
      rst_n        => rst_n,
      start        => start,
      pixel_i      => pixel_i,
      addr_o       => addr,
      busy         => busy,
      done         => done,
      rd_addr_i    => rd_addr,
      dout_o       => dout,
      proc_data_o  => proc_do,
      proc_valid_o => proc_val
    );

  ----------------------------------------------------------------------------
  -- Reset generator: hold reset for the first three rising edges.
  ----------------------------------------------------------------------------
  p_reset : process(clk)
    variable cnt : integer range 0 to 2 := 0;
  begin
    if rising_edge(clk) then
      if cnt < 2 then
        cnt   := cnt + 1;
        rst_n <= '0';
      else
        rst_n <= '1';
      end if;
    end if;
  end process p_reset;

  ----------------------------------------------------------------------------
  -- Stimulus: start the block, wait for it to finish, then trigger readback.
  -- phase 0 = wait idle, 1 = start pulse, 2 = wait busy, 3 = wait done,
  -- 4 = readback started.
  ----------------------------------------------------------------------------
  p_stim : process(clk, rst_n)
    variable phase : integer range 0 to 4 := 0;
  begin
    if rst_n = '0' then
      start   <= '0';
      rb_start <= '0';
      phase   := 0;
    elsif rising_edge(clk) then
      case phase is
        when 0 =>
          start   <= '0';
          rb_start <= '0';
          if busy = '0' then
            phase := 1;
          end if;

        when 1 =>
          assert busy = '0'
            report "HANDSHAKE ERROR: start asserted while busy = '1'"
            severity error;
          start <= '1';
          phase := 2;

        when 2 =>
          start <= '0';
          if busy = '1' then
            phase := 3;
          end if;

        when 3 =>
          if done = '1' then
            rb_start <= '1';
            phase := 4;
          end if;

        when 4 =>
          rb_start <= '0';
      end case;
    end if;
  end process p_stim;

  ----------------------------------------------------------------------------
  -- Readback checker.  dout_o is registered, so after rd_addr is latched on
  -- one rising edge the byte appears during the following cycle and is
  -- compared on the next edge.  Every one of the 4096 bytes is checked.
  ----------------------------------------------------------------------------
  p_check : process(clk, rst_n)
    variable chk : integer range 0 to IMG_PIXELS - 1 := 0;
    variable mismatch_reports : integer := 0;
    variable exp : std_logic_vector(PIXEL_W - 1 downto 0);
  begin
    if rst_n = '0' then
      chk := 0;
      mismatch_reports := 0;
      rd_addr <= (others => '0');
      rb_active <= '0';
      rb_done   <= '0';
      check_count    <= 0;
      mismatch_count <= 0;

    elsif rising_edge(clk) then

      if rb_start = '1' then
        chk := 0;
        -- dout is registered: address N sampled here appears two edges later.
        rd_addr <= std_logic_vector(to_unsigned(1, ADDR_W));
        rb_active <= '1';
        rb_done   <= '0';
        check_count    <= 0;
        mismatch_count <= 0;

      elsif rb_active = '1' then
        -- dout currently holds the byte stored at address chk.
        exp := expected_value(chk, GAIN, THRESH);

        -- Exact, hard-coded expectations for the first 16 ramp samples.
        if GAIN = 128 and THRESH = 128 then
          if chk < 16 then
            if chk < 8 then
              assert dout = x"00"
                report "RAMP CHECK ERROR at address " & integer'image(chk) &
                       ": expected 00, got " & integer'image(to_integer(unsigned(dout)))
                severity error;
            else
              assert dout = x"FF"
                report "RAMP CHECK ERROR at address " & integer'image(chk) &
                       ": expected FF, got " & integer'image(to_integer(unsigned(dout)))
                severity error;
            end if;
          end if;
        end if;

        if dout /= exp then
          mismatch_count <= mismatch_count + 1;
          if mismatch_reports < 4 then
            report "PREPROCESS MISMATCH at address " & integer'image(chk) &
                   ": got " & integer'image(to_integer(unsigned(dout))) &
                   ", expected " & integer'image(to_integer(unsigned(exp)))
              severity error;
            mismatch_reports := mismatch_reports + 1;
          end if;
        end if;

        check_count <= check_count + 1;
        if chk = IMG_PIXELS - 1 then
          rb_active <= '0';
          rb_done   <= '1';
        else
          chk := chk + 1;
          -- Stage the next-but-one read address (chk is already advanced),
          -- compensating for the RAM's one-cycle registered read latency.
          rd_addr <= std_logic_vector(to_unsigned((chk + 1) mod IMG_PIXELS,
                                                  ADDR_W));
        end if;
      end if;

    end if;
  end process p_check;

  ----------------------------------------------------------------------------
  -- Final verdict.
  ----------------------------------------------------------------------------
  p_finish : process(clk, rst_n)
    variable tail : integer range 0 to 3 := 0;
  begin
    if rst_n = '0' then
      tail := 0;
    elsif rising_edge(clk) then
      if tail = 0 then
        if rb_done = '1' then
          tail := 1;
        end if;
      elsif tail < 3 then
        tail := tail + 1;
      else
        assert check_count = IMG_PIXELS
          report "WRONG CHECK COUNT: got " & integer'image(check_count) &
                 ", expected " & integer'image(IMG_PIXELS)
          severity failure;
        assert mismatch_count = 0
          report "PREPROCESS MISMATCHES: " & integer'image(mismatch_count)
          severity failure;

        report "tb_preprocess: ramp inputs   = 0,16,32,...,224,255 (x256)"
          severity note;
        report "tb_preprocess: checked outputs = 00 (input<128), FF (input>=128)"
          severity note;
        report "tb_preprocess: checked " & integer'image(check_count) &
               " bytes, " & integer'image(mismatch_count) & " mismatches, " &
               "GAIN=" & integer'image(GAIN) & ", THRESH=" & integer'image(THRESH)
          severity note;
        assert false report "SIM OK" severity failure;
      end if;
    end if;
  end process p_finish;

end architecture sim;
