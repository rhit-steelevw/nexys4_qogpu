-- texture_pkg_tb: exhaustive checks of the E5 addressing rules (E5 plan).
-- Every input is small, so each function is checked over its whole domain
-- against an integer model written straight from the numeric contract.
--   uv_to_texel : c44 = 0..255   -> min(c44 / 15, 15)            (rule 19)
--   texel_word  : t = 1..6, tu, tv = 0..15, base = 180 and 1022-384 (rule 15)
--   texel_byte  : 4 lanes of a known word                           (rule 15)
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.raster_pkg.all;
use work.texture_pkg.all;

entity texture_pkg_tb is
end entity;

architecture sim of texture_pkg_tb is
begin
  process
    variable errors : natural := 0;
    variable exp    : natural;
  begin
    -- rule 19
    for c in 0 to 255 loop
      exp := c / 15;
      if exp > 15 then exp := 15; end if;
      if to_integer(uv_to_texel(to_unsigned(c, UV44_W))) /= exp then
        report "uv_to_texel(" & integer'image(c) & ") /= " & integer'image(exp) severity error;
        errors := errors + 1;
      end if;
    end loop;

    -- rule 15, word address: cube base (N = 12) and the largest legal base (N = 165)
    for b in 0 to 1 loop
      for t in 1 to 6 loop
        for tv in 0 to 15 loop
          for tu in 0 to 15 loop
            exp := (180 + b * (144 + 3 * 165 - 180)) + 64 * (t - 1) + 4 * tv + tu / 4;
            if to_integer(texel_word(to_unsigned(exp - 64 * (t - 1) - 4 * tv - tu / 4, 10),
                                     to_unsigned(t, TEX_ID_W),
                                     to_unsigned(tu, 4), to_unsigned(tv, 4))) /= exp then
              report "texel_word t=" & integer'image(t) & " tu=" & integer'image(tu) &
                     " tv=" & integer'image(tv) severity error;
              errors := errors + 1;
            end if;
          end loop;
        end loop;
      end loop;
    end loop;

    -- rule 15, lane: texture_format.md example word, lanes R G B W
    for tu in 0 to 15 loop
      case tu mod 4 is
        when 0 => exp := 16#E0#;
        when 1 => exp := 16#1C#;
        when 2 => exp := 16#03#;
        when others => exp := 16#FF#;
      end case;
      if to_integer(unsigned(texel_byte(x"FF031CE0", to_unsigned(tu, 4)))) /= exp then
        report "texel_byte lane " & integer'image(tu mod 4) severity error;
        errors := errors + 1;
      end if;
    end loop;

    if errors = 0 then
      report "texture_pkg_tb: ALL TESTS PASSED";
    else
      report "FAIL: errors=" & integer'image(errors) severity failure;
    end if;
    wait;
  end process;
end architecture;
