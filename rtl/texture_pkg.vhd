-- texture_pkg.vhd : E5 texel addressing rules, variable texture size
-- (texture-size plan: docs/memos/scale2x_texsize_plan.md; contract rules 15, 19, 21)
--
-- One texture size N (1..256) for all six textures, read by Block B from the
-- texture header word at TEXTURE_BASE (rule 21). Textures are N x N RGB332,
-- row-major, four texels per word, packed back to back after the header word.
--
--   uv_to_texel (rule 19): texel = min(floor(c44 * N / 240), N - 1)
--     c44 is E3's 4.4 coordinate of a vertex UV in 0..15 (a fraction of the
--     texture). N = 16 gives floor(c44 / 15), today's rule, so N = 16 renders
--     exactly as before. c44 * N <= 255 * 256 = 65,280 (16 bits).
--     Split into uv_scale (c44 * N) and uv_div240 so texture_unit can register
--     between them. uv_div240 uses floor(x * 34953 / 2**23), equal to
--     floor(x / 240) for all x in 0..65,280, instead of a "/ 240" divider.
--   texel_index (rule 15): p = N * tv + tu                      (<= 65,535)
--   texel_word  (rule 15): DATA_BASE + S * (t - 1) + floor(p / 4),  S = ceil(N*N/4)
--   texel_lane  (rule 15): p mod 4 (no longer tu mod 4 once N is not a multiple of 4)
--   texel_byte  (rule 15): lane 0 = bits 7..0
--
-- ROM addresses are carried at ROM_ADDR_MAX_W = 17 bits (128 Ki words: six
-- 256 x 256 textures need 98,304 words); asset_memory decodes the low
-- ASSET_ADDR_W bits, and Block B's capacity check guarantees the upper bits are zero.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.raster_pkg.all;

package texture_pkg is
  constant TEX_ID_W       : positive := 3;
  constant TEX_COUNT      : positive := 6;
  constant ROM_ADDR_MAX_W : positive := 17;

  subtype tex_size_t    is unsigned(8 downto 0);              -- N, 1..256
  subtype texel_coord_t is unsigned(7 downto 0);              -- 0..N-1
  subtype texel_index_t is unsigned(15 downto 0);             -- p = N*tv + tu
  subtype tex_id_t      is unsigned(TEX_ID_W - 1 downto 0);
  subtype rom_addr_t    is unsigned(ROM_ADDR_MAX_W - 1 downto 0);
  subtype lane_t        is unsigned(1 downto 0);
  subtype uv_prod_t     is unsigned(15 downto 0);             -- c44 * N <= 65,280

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

  function uv_scale(c44 : uv44_t; n : tex_size_t) return uv_prod_t;
  function uv_div240(prod : uv_prod_t; n : tex_size_t) return texel_coord_t;
  function uv_to_texel(c44 : uv44_t; n : tex_size_t) return texel_coord_t;
  function texel_index(n : tex_size_t; tu, tv : texel_coord_t) return texel_index_t;
  function texel_word(data_base, stride : rom_addr_t; tex_id : tex_id_t;
                      p : texel_index_t) return rom_addr_t;
  function texel_lane(p : texel_index_t) return lane_t;
  function texel_byte(word : std_logic_vector(31 downto 0); lane : lane_t) return pixel_t;
  function tex_stride(n : tex_size_t) return natural;          -- ceil(N*N/4), for B and tests
end package;

package body texture_pkg is
  function uv_scale(c44 : uv44_t; n : tex_size_t) return uv_prod_t is
  begin
    return resize(c44 * n, uv_prod_t'length);
  end function;

  -- min(floor(prod / 240), N - 1). 34953 = ceil(2**23 / 240).
  function uv_div240(prod : uv_prod_t; n : tex_size_t) return texel_coord_t is
    constant RECIP_240 : unsigned(15 downto 0) := to_unsigned(34953, 16);
    variable q : unsigned(31 downto 0);
    variable t : unsigned(8 downto 0);
  begin
    q := prod * RECIP_240;
    t := resize(q(31 downto 23), 9);
    if t > n - 1 then t := n - 1; end if;
    return t(7 downto 0);
  end function;

  function uv_to_texel(c44 : uv44_t; n : tex_size_t) return texel_coord_t is
  begin
    return uv_div240(uv_scale(c44, n), n);
  end function;

  function texel_index(n : tex_size_t; tu, tv : texel_coord_t) return texel_index_t is
  begin
    return to_unsigned(to_integer(n) * to_integer(tv) + to_integer(tu), texel_index_t'length);
  end function;

  function texel_word(data_base, stride : rom_addr_t; tex_id : tex_id_t;
                      p : texel_index_t) return rom_addr_t is
  begin
    return to_unsigned(to_integer(data_base) + to_integer(stride) * (to_integer(tex_id) - 1)
                       + to_integer(p(15 downto 2)), ROM_ADDR_MAX_W);
  end function;

  function texel_lane(p : texel_index_t) return lane_t is
  begin
    return p(1 downto 0);
  end function;

  function texel_byte(word : std_logic_vector(31 downto 0); lane : lane_t) return pixel_t is
  begin
    case to_integer(lane) is
      when 0      => return word(7 downto 0);
      when 1      => return word(15 downto 8);
      when 2      => return word(23 downto 16);
      when others => return word(31 downto 24);
    end case;
  end function;

  function tex_stride(n : tex_size_t) return natural is
  begin
    return (to_integer(n) * to_integer(n) + 3) / 4;
  end function;
end package body;
