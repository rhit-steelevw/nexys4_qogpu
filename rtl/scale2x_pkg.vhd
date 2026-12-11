-- scale2x_pkg.vhd : Scale2x pixel rule for the VGA scan-out (display rule D1).
-- Plan: docs/memos/scale2x_texsize_plan.md.
--
-- Each source pixel E becomes a 2x2 block e0 e1 / e2 e3, chosen from its four
-- neighbours (B above, D left, F right, H below):
--
--        B              e0 = D if D = B, else E      (top-left,     dx=0 dy=0)
--      D E F    ->      e1 = F if B = F, else E      (top-right,    dx=1 dy=0)
--        H              e2 = D if D = H, else E      (bottom-left,  dx=0 dy=1)
--                       e3 = F if H = F, else E      (bottom-right, dx=1 dy=1)
--   ...but only if B /= H and D /= F; otherwise all four are E.
--
-- Borders: a neighbour outside the 320x240 frame is replaced by E's own row or
-- column clamped to the edge (clamp_x / clamp_y), so edge pixels never take a
-- colour from the other side of the frame.
--
-- The rule uses only equality tests on whole RGB332 bytes, so its output is
-- always one of the five input colours: no new colours, no arithmetic.
-- It is display-only: the framebuffer (what verification reads back) is untouched.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;

package scale2x_pkg is
  type s2x_window_t is record
    e, b, d, f, h : pixel_t;   -- centre, above, left, right, below
  end record;

  constant S2X_WINDOW_ZERO : s2x_window_t := (others => (others => '0'));

  -- dx, dy: position inside the 2x2 output block (screen x mod 2, y mod 2)
  function scale2x_pick(w : s2x_window_t; dx, dy : std_logic) return pixel_t;

  -- neighbour coordinates clamped to the frame (FB_W x FB_H from qogpu_pkg)
  function clamp_x(x : integer) return natural;
  function clamp_y(y : integer) return natural;
end package;

package body scale2x_pkg is
  function scale2x_pick(w : s2x_window_t; dx, dy : std_logic) return pixel_t is
  begin
    if w.b /= w.h and w.d /= w.f then
      if dx = '0' and dy = '0' and w.d = w.b then return w.d; end if;
      if dx = '1' and dy = '0' and w.b = w.f then return w.f; end if;
      if dx = '0' and dy = '1' and w.d = w.h then return w.d; end if;
      if dx = '1' and dy = '1' and w.h = w.f then return w.f; end if;
    end if;
    return w.e;
  end function;

  function clamp_x(x : integer) return natural is
  begin
    if x < 0 then return 0; end if;
    if x > FB_W - 1 then return FB_W - 1; end if;
    return x;
  end function;

  function clamp_y(y : integer) return natural is
  begin
    if y < 0 then return 0; end if;
    if y > FB_H - 1 then return FB_H - 1; end if;
    return y;
  end function;
end package body;
