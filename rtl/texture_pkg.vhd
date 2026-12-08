-- texture_pkg.vhd : E5 texel addressing rules (E5 plan, numeric contract 15, 18-20)
--
-- Pure functions only, so the Ada reference (Qogpu_Texture) can mirror each one
-- and tb/texture_pkg_tb.vhd can check them exhaustively (every input fits in
-- 8 bits or less).
--
--   uv_to_texel (rule 19): texel = min(floor(c44 / 15), 15)
--     c44 is E3's 4.4 coordinate, 16 * (corner coordinate 0..15). Dividing by 15
--     rescales the 0..15 corner range onto 16 texels. floor(floor(x)/15) =
--     floor(x/15), so the two floors (E3, here) equal one floor of the exact value.
--   texel_word (rule 15): TEXTURE_BASE + 64*(t-1) + 4*tv + tu/4
--   texel_byte (rule 15): byte lane tu mod 4, lane 0 = bits 7..0
--   FLAT_PALETTE: one RGB332 colour per texture ID, the E5 FLAT fallback.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.raster_pkg.all;

package texture_pkg is
  constant TEX_SIZE      : positive := 16;
  constant WORDS_PER_TEX : positive := 64;
  constant TEX_ID_W      : positive := 3;

  subtype texel_coord_t is unsigned(3 downto 0);
  subtype tex_id_t      is unsigned(TEX_ID_W - 1 downto 0);
  subtype rom_addr_t    is unsigned(9 downto 0);

  -- Index = texture ID. 0 and 7 are never valid IDs: magenta shows on screen
  -- when the ID plumbing (B -> C -> tag byte) is not connected yet.
  type palette_t is array (0 to 7) of pixel_t;
  constant FLAT_PALETTE : palette_t := (
    0 => x"E3",   -- magenta: no texture ID (debug)
    1 => x"3C",   -- grass top: green      (r1 g7 b0)
    2 => x"88",   -- dirt bottom: brown    (r4 g2 b0)
    3 => x"AC",   -- grass side: tan       (r5 g3 b0)
    4 => x"0B",   -- placeholder: teal     (r0 g2 b3)
    5 => x"92",   -- placeholder: grey     (r4 g4 b2)
    6 => x"F4",   -- placeholder: yellow   (r7 g5 b0)
    7 => x"E3"    -- magenta: invalid ID (debug)
  );

  function uv_to_texel(c44 : uv44_t) return texel_coord_t;
  function texel_word(base : rom_addr_t; tex_id : tex_id_t;
                      tu, tv : texel_coord_t) return rom_addr_t;
  function texel_byte(word : std_logic_vector(31 downto 0);
                      tu : texel_coord_t) return pixel_t;
end package;

package body texture_pkg is
  function uv_to_texel(c44 : uv44_t) return texel_coord_t is
    variable n : natural range 0 to 255;
    variable t : natural range 0 to 15;
  begin
    -- compare chain instead of "/ 15"
    n := to_integer(c44);
    t := 0;
    for i in 1 to 15 loop
      if n >= 15 * i then
        t := i;
      end if;
    end loop;
    return to_unsigned(t, 4);
  end function;

  function texel_word(base : rom_addr_t; tex_id : tex_id_t;
                      tu, tv : texel_coord_t) return rom_addr_t is
    variable slot : tex_id_t;
  begin
    slot := tex_id - 1;
    return base + resize(slot & "000000", 10) + resize(tv & tu(3 downto 2), 10);
  end function;

  function texel_byte(word : std_logic_vector(31 downto 0);
                      tu : texel_coord_t) return pixel_t is
  begin
    case tu(1 downto 0) is
      when "00"   => return word(7 downto 0);
      when "01"   => return word(15 downto 8);
      when "10"   => return word(23 downto 16);
      when others => return word(31 downto 24);
    end case;
  end function;
end package body;
