--------------------------------------------------------------------------------
-- pkg_tb_image.vhd
--
-- PHASE 7: reusable testbench-only helpers for the gallery image files.
--
-- Refactors the hex parsing / file-name building / label parsing that used to
-- live inside tb_image_reader.vhd so that both tb_image_reader and
-- tb_face_recog can share exactly the same code.
--
-- Contains ONLY textio access and pure functions -- no synthesizable RTL and
-- no simulator-specific calls beyond standard VHDL-93 textio.
--
-- VHDL-93 subset: explicit sensitivity lists in processes (none here), no
-- process(all), no VHDL-2008-only constructs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.pkg_face.all;

package pkg_tb_image is

  constant LABEL_W : natural := 16;  -- fixed width of a stored label field

  type label_array_t is array (0 to NUM_IMAGES - 1)
    of string(1 to LABEL_W);

  -- Hex text conversion (same format as images/README.md).
  function hex_nibble(c : character) return integer;
  function hex2byte(s : string) return integer;

  -- Decimal digit and gallery file name: "<dir>\imgNN.hex".
  function dec_digit(n : natural) return character;
  function image_name(idx : natural; dir : string) return string;

  -- Read "<imgNN> <label>" lines from images/labels.txt into a fixed array.
  -- Impure in VHDL-93: the function opens/reads a file, so it must be declared
  -- impure (strict VHDL-93 forbids a file declaration in a pure function).
  impure function read_labels(fname : string) return label_array_t;

  -- Trim trailing blanks/CR/LF, and pad a string to a fixed column width.
  function trim_text(s : string) return string;
  function pad_text(s : string; width : natural) return string;

  -- True when the label field identifies the positive ("your_face") class.
  function is_your_face(s : string) return boolean;

end package pkg_tb_image;

package body pkg_tb_image is

  function hex_nibble(c : character) return integer is
  begin
    case c is
      when '0' to '9' => return character'pos(c) - character'pos('0');
      when 'A' to 'F' => return character'pos(c) - character'pos('A') + 10;
      when 'a' to 'f' => return character'pos(c) - character'pos('a') + 10;
      when others     => return -1;
    end case;
  end function hex_nibble;

  function hex2byte(s : string) return integer is
    variable hi : integer := 0;
    variable lo : integer := 0;
  begin
    assert s'length >= 2
      report "pkg_tb_image: hex byte must have at least two characters"
      severity failure;
    hi := hex_nibble(s(s'left));
    lo := hex_nibble(s(s'left + 1));
    assert hi >= 0 and lo >= 0
      report "pkg_tb_image: invalid hex byte in image file"
      severity failure;
    return hi * 16 + lo;
  end function hex2byte;

  function dec_digit(n : natural) return character is
  begin
    assert n < 10
      report "pkg_tb_image: image index out of range"
      severity failure;
    return character'val(character'pos('0') + n);
  end function dec_digit;

  function image_name(idx : natural; dir : string) return string is
  begin
    return dir & "\img" & dec_digit(idx / 10) & dec_digit(idx mod 10) & ".hex";
  end function image_name;

  impure function read_labels(fname : string) return label_array_t is
    file f        : text;
    variable ln   : line;
    variable res  : label_array_t := (others => (others => ' '));
    variable buf  : string(1 to 128) := (others => ' ');
    variable p, q, n, idx : integer := 0;
  begin
    file_open(f, fname, read_mode);
    while not endfile(f) loop
      readline(f, ln);
      -- Copy the line into a fixed-width buffer (handles CRLF safely).
      for k in buf'range loop
        if k <= ln.all'length then
          buf(k) := ln.all(k);
        else
          buf(k) := ' ';
        end if;
      end loop;

      -- Token 1 must be "imgNN".
      p := 1;
      while p <= buf'right and buf(p) = ' ' loop
        p := p + 1;
      end loop;
      if p + 4 <= buf'right and
         buf(p) = 'i' and buf(p + 1) = 'm' and buf(p + 2) = 'g' and
         buf(p + 3) >= '0' and buf(p + 3) <= '9' and
         buf(p + 4) >= '0' and buf(p + 4) <= '9' then

        idx := (character'pos(buf(p + 3)) - character'pos('0')) * 10 +
               (character'pos(buf(p + 4)) - character'pos('0'));

        -- Token 2 is the class label; stop at whitespace or CR/LF.
        q := p + 5;
        while q <= buf'right and buf(q) = ' ' loop
          q := q + 1;
        end loop;
        n := 0;
        while q + n <= buf'right and buf(q + n) > ' ' loop
          n := n + 1;
        end loop;

        if idx >= 0 and idx < NUM_IMAGES and n > 0 then
          for k in 1 to LABEL_W loop
            if k <= n then
              res(idx)(k) := buf(q + k - 1);
            else
              res(idx)(k) := ' ';
            end if;
          end loop;
        end if;
      end if;
    end loop;
    file_close(f);
    return res;
  end function read_labels;

  function trim_text(s : string) return string is
    variable last : natural := s'left - 1;
  begin
    for i in s'range loop
      if s(i) /= ' ' and s(i) /= character'val(13) and s(i) /= character'val(10) then
        last := i;
      end if;
    end loop;
    if last < s'left then
      return "";
    else
      return s(s'left to last);
    end if;
  end function trim_text;

  function pad_text(s : string; width : natural) return string is
    variable t : string(1 to width) := (others => ' ');
    variable n : natural := 0;
  begin
    for i in s'range loop
      if n < width then
        n := n + 1;
        t(n) := s(i);
      end if;
    end loop;
    return t;
  end function pad_text;

  function is_your_face(s : string) return boolean is
    constant POS : string(1 to 9) := "your_face";
  begin
    if s'length >= POS'length then
      return s(s'left to s'left + POS'length - 1) = POS;
    else
      return false;
    end if;
  end function is_your_face;

end package body pkg_tb_image;
