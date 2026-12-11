-- scale2x_pkg_tb: exhaustive check of scale2x_pick (display rule D1).
-- The rule depends only on which of E, B, D, F, H are equal, so five distinct
-- colours cover every case: 5^5 = 3125 windows x 4 positions in the 2x2 block.
-- The expected value comes from a model written here from the rule text, not
-- from the package. 
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.scale2x_pkg.all;

entity scale2x_pkg_tb is
end entity;

architecture sim of scale2x_pkg_tb is
  type palette_t is array (0 to 4) of pixel_t;
  constant PAL : palette_t := (x"00", x"E0", x"1C", x"03", x"FF");

  function model(e, b, d, f, h : natural; dx, dy : natural) return natural is
  begin
    if b /= h and d /= f then
      if dx = 0 and dy = 0 then if d = b then return d; end if; end if;
      if dx = 1 and dy = 0 then if b = f then return f; end if; end if;
      if dx = 0 and dy = 1 then if d = h then return d; end if; end if;
      if dx = 1 and dy = 1 then if h = f then return f; end if; end if;
    end if;
    return e;
  end function;
begin
  process
    variable w      : s2x_window_t;
    variable errors : natural := 0;
    variable got    : pixel_t;
    variable bx, by : std_logic;
  begin
    for e in 0 to 4 loop for b in 0 to 4 loop for d in 0 to 4 loop
    for f in 0 to 4 loop for h in 0 to 4 loop
      w := (e => PAL(e), b => PAL(b), d => PAL(d), f => PAL(f), h => PAL(h));
      for dy in 0 to 1 loop
        for dx in 0 to 1 loop
          if dx = 1 then bx := '1'; else bx := '0'; end if;
          if dy = 1 then by := '1'; else by := '0'; end if;
          got := scale2x_pick(w, bx, by);
          if got /= PAL(model(e, b, d, f, h, dx, dy)) then
            if errors < 10 then
              report "scale2x_pick E,B,D,F,H=" & integer'image(e) & integer'image(b) &
                     integer'image(d) & integer'image(f) & integer'image(h) &
                     " dx,dy=" & integer'image(dx) & integer'image(dy) severity error;
            end if;
            errors := errors + 1;
          end if;
        end loop;
      end loop;
    end loop; end loop; end loop; end loop; end loop;

    -- clamps
    assert clamp_x(-1) = 0 and clamp_x(FB_W) = FB_W - 1 and clamp_x(5) = 5
      report "clamp_x" severity error;
    assert clamp_y(-1) = 0 and clamp_y(FB_H) = FB_H - 1 and clamp_y(7) = 7
      report "clamp_y" severity error;

    if errors = 0 then
      report "scale2x_pkg_tb: ALL TESTS PASSED";
    else
      report "FAIL: errors=" & integer'image(errors) severity failure;
    end if;
    wait;
  end process;
end architecture;
