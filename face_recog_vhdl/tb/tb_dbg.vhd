library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
library work;
use work.pkg_face.all;
use work.template_rom.all;

entity tb_dbg is
end entity;

architecture sim of tb_dbg is
  constant CLK_HALF : time := 5 ns;
  signal clk : std_logic := '0';
  signal rst_n : std_logic := '0';
  signal start : std_logic := '0';
  signal done : std_logic := '0';
  signal pix : std_logic_vector(PIXEL_W-1 downto 0) := (others => '0');
  signal hist : std_logic_vector(LBP_BINS*FEATURE_W-1 downto 0) := (others => '0');
  signal code : std_logic_vector(7 downto 0) := (others => '0');
  signal code_valid : std_logic := '0';
begin
  clk <= not clk after CLK_HALF;
  u : entity work.feature_lbp(rtl)
    generic map (IMG_W_G => IMG_W, IMG_H_G => IMG_H)
    port map (clk=>clk, rst_n=>rst_n, start=>start, pixel_in=>pix,
              done=>done, hist_o=>hist, code_o=>code, code_valid_o=>code_valid);

  p_dump : process(clk)
    file cf : text;
    variable ln : line;
    variable opened : boolean := false;
  begin
    if rising_edge(clk) then
      if code_valid = '1' then
        if not opened then
          file_open(cf, "tb/dbg_codes.txt", write_mode);
          opened := true;
        end if;
        write(ln, to_integer(unsigned(code)));
        writeline(cf, ln);
      elsif done = '1' and opened then
        file_close(cf);
        opened := false;
      end if;
    end if;
  end process;

  p_rst : process(clk)
    variable c : integer range 0 to 2 := 0;
  begin
    if rising_edge(clk) then
      if c < 2 then c := c+1; rst_n <= '0'; else rst_n <= '1'; end if;
    end if;
  end process;

  p_stim : process(clk, rst_n)
    file f : text;
    variable ln : line;
    variable hs : string(1 to 2);
    variable v : integer;
    variable idx : integer range 0 to IMG_PIXELS := 0;
    variable phase : integer range 0 to 3 := 0;
    variable bad : integer := 0;
    function hex_nibble(ch : character) return integer is
    begin
      case ch is
        when '0' to '9' => return character'pos(ch)-character'pos('0');
        when 'A' to 'F' => return character'pos(ch)-character'pos('A')+10;
        when others => return -1;
      end case;
    end function;
  begin
    if rst_n = '0' then
      start <= '0'; idx := 0; phase := 0;
    elsif rising_edge(clk) then
      case phase is
        when 0 =>
          file_open(f, "tb/dbg_img05_pre.hex", read_mode);
          readline(f, ln); read(ln, hs);
          v := hex_nibble(hs(1))*16 + hex_nibble(hs(2));
          pix <= std_logic_vector(to_unsigned(v, PIXEL_W));
          start <= '1'; idx := 1; phase := 1;
        when 1 =>
          start <= '0'; phase := 2;
        when 2 =>
          readline(f, ln); read(ln, hs);
          v := hex_nibble(hs(1))*16 + hex_nibble(hs(2));
          pix <= std_logic_vector(to_unsigned(v, PIXEL_W));
          if idx = IMG_PIXELS-1 then file_close(f); phase := 3; else idx := idx+1; end if;
        when 3 =>
          if done = '1' then
            for b in 0 to LBP_BINS-1 loop
              if hist((b+1)*FEATURE_W-1 downto b*FEATURE_W) /= REF_FEATURE_ROM(5)(b) then
                bad := bad + 1;
                if bad < 12 then
                  report "bin " & integer'image(b) &
                    " live=" & integer'image(to_integer(unsigned(hist((b+1)*FEATURE_W-1 downto b*FEATURE_W)))) &
                    " rom=" & integer'image(to_integer(unsigned(REF_FEATURE_ROM(5)(b)))) severity note;
                end if;
              end if;
            end loop;
            report "isolated LBP differing bins = " & integer'image(bad) severity note;
            phase := 3;
          end if;
      end case;
    end if;
  end process;
end architecture;
