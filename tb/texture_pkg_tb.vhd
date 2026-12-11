-- texture_pkg_tb: exhaustive checks of the E5 addressing rules for variable
-- texture size N (texture-size plan; contract rules 15, 19, 21). Every input
-- is small, so each function is checked against an integer model written
-- straight from the rule text:
--   uv_to_texel : c44 = 0..255 x N = 1..256 -> min(c44*N/240, N-1)   (65,536 cases)
--   texel_index / texel_word / texel_lane : N in {1, 3, 16, 17, 64, 255, 256}, every
--     tu, tv < N, every t = 1..6, data base 181                       (rule 15)
--   texel_byte  : 4 lanes of a known word
--   N = 16 regression: the new rules give today's addresses (base + 1 for the header)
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
    type n_list_t is array (natural range <>) of positive;
    constant NS : n_list_t := (1, 3, 16, 17, 64, 255, 256);
    variable errors : natural := 0;
    variable exp, p, s, n : natural;
    variable got_p : texel_index_t;

    procedure fail(msg : string) is
    begin
      if errors < 10 then report msg severity error; end if;
      errors := errors + 1;
    end procedure;
  begin
    -- rule 19
    for nn in 1 to 256 loop
      for c in 0 to 255 loop
        exp := (c * nn) / 240;
        if exp > nn - 1 then exp := nn - 1; end if;
        if to_integer(uv_to_texel(to_unsigned(c, UV44_W), to_unsigned(nn, 9))) /= exp then
          fail("uv_to_texel(" & integer'image(c) & ", N=" & integer'image(nn) & ")");
        end if;
      end loop;
    end loop;

    -- rule 15
    for i in NS'range loop
      n := NS(i);
      s := tex_stride(to_unsigned(n, 9));
      for t in 1 to 6 loop
        for tv in 0 to n - 1 loop
          for tu in 0 to n - 1 loop
            p := n * tv + tu;
            got_p := texel_index(to_unsigned(n, 9), to_unsigned(tu, 8), to_unsigned(tv, 8));
            if to_integer(got_p) /= p then
              fail("texel_index N=" & integer'image(n));
            end if;
            exp := 181 + s * (t - 1) + p / 4;
            if to_integer(texel_word(to_unsigned(181, ROM_ADDR_MAX_W), to_unsigned(s, ROM_ADDR_MAX_W),
                                     to_unsigned(t, TEX_ID_W), to_unsigned(p, 16))) /= exp then
              fail("texel_word N=" & integer'image(n) & " t=" & integer'image(t));
            end if;
            if to_integer(texel_lane(to_unsigned(p, 16))) /= p mod 4 then
              fail("texel_lane");
            end if;
          end loop;
        end loop;
      end loop;
    end loop;

    -- N = 16 regression: same word as the 16x16-only rule, shifted by the header word
    for tv in 0 to 15 loop
      for tu in 0 to 15 loop
        if to_integer(texel_word(to_unsigned(181, ROM_ADDR_MAX_W), to_unsigned(64, ROM_ADDR_MAX_W),
                                 to_unsigned(3, TEX_ID_W), to_unsigned(16 * tv + tu, 16)))
           /= (180 + 1) + 64 * 2 + 4 * tv + tu / 4 then
          fail("N=16 regression");
        end if;
      end loop;
    end loop;

    -- lanes: texture_format.md example word, R G B W
    for l in 0 to 3 loop
      case l is
        when 0 => exp := 16#E0#;
        when 1 => exp := 16#1C#;
        when 2 => exp := 16#03#;
        when others => exp := 16#FF#;
      end case;
      if to_integer(unsigned(texel_byte(x"FF031CE0", to_unsigned(l, 2)))) /= exp then
        fail("texel_byte lane " & integer'image(l));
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
