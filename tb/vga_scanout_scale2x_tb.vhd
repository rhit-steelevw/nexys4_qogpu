-- vga_scanout_scale2x_tb: UPSCALE = "SCALE2X" at the board rate (100 MHz clock,
-- pixel enable 1 in 4), one full frame, every screen pixel checked.
--
--  * A DOUBLE instance and a SCALE2X instance run side by side from the same
--    clock and enable; their hsync/vsync must match on every clock (same stage
--    timing, so every other testbench's capture timing stays valid).
--  * Each SCALE2X screen pixel must equal the Scale2x rule applied to the
--    framebuffer, computed by a model in this file (not by scale2x_pkg), with
--    neighbours clamped at the frame edges. Blanking must be black.
--  * The framebuffer pattern has 45-degree staircases, single-pixel dots,
--    flat areas and lines on all four edges, so every rule branch and every
--    clamp is exercised.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;

entity vga_scanout_scale2x_tb is
end entity;

architecture sim of vga_scanout_scale2x_tb is
  constant PIX_DIV   : positive := 4;
  constant H_VISIBLE : natural := 640;
  constant H_SYNC    : natural := 96;
  constant H_BACK    : natural := 48;
  constant H_TOTAL   : natural := 800;
  constant V_VISIBLE : natural := 480;
  constant V_BACK    : natural := 33;
  constant V_TOTAL   : natural := 525;

  type mem_t is array (0 to FB_PIXELS - 1) of pixel_t;

  function pattern(x, y : natural) return pixel_t is
  begin
    if x = 0 or y = 0 or x = FB_W - 1 or y = FB_H - 1 then
      return x"03";                                   -- edge lines (clamps)
    elsif x < 160 and y < 120 then
      if x > y then return x"E0"; else return x"1C"; end if;   -- diagonal split
    elsif x >= 160 and y < 120 then
      if (x / 8 + y / 8) mod 2 = 0 then return x"FF"; else return x"00"; end if;
    elsif x < 160 then
      if x mod 13 = 0 and y mod 11 = 0 then return x"E3"; else return x"00"; end if;  -- dots
    else
      return std_logic_vector(to_unsigned(((x + y) / 4) mod 256, 8));  -- ramps
    end if;
  end function;

  function init_fb return mem_t is
    variable m : mem_t;
  begin
    for i in 0 to FB_PIXELS - 1 loop m(i) := pattern(i mod FB_W, i / FB_W); end loop;
    return m;
  end function;
  constant mem : mem_t := init_fb;

  function at(x, y : integer) return pixel_t is
    variable cx, cy : integer;
  begin
    cx := x; cy := y;
    if cx < 0 then cx := 0; elsif cx > FB_W - 1 then cx := FB_W - 1; end if;
    if cy < 0 then cy := 0; elsif cy > FB_H - 1 then cy := FB_H - 1; end if;
    return mem(cy * FB_W + cx);
  end function;

  -- expected screen pixel (sx, sy) on the 640x480 output, from the rule text
  function expected(sx, sy : natural) return pixel_t is
    variable x, y : integer;
    variable e, b, d, f, h : pixel_t;
  begin
    x := sx / 2; y := sy / 2;
    e := at(x, y); b := at(x, y - 1); h := at(x, y + 1); d := at(x - 1, y); f := at(x + 1, y);
    if b /= h and d /= f then
      if sx mod 2 = 0 and sy mod 2 = 0 and d = b then return d; end if;
      if sx mod 2 = 1 and sy mod 2 = 0 and b = f then return f; end if;
      if sx mod 2 = 0 and sy mod 2 = 1 and d = h then return d; end if;
      if sx mod 2 = 1 and sy mod 2 = 1 and h = f then return f; end if;
    end if;
    return e;
  end function;

  signal clk    : std_logic := '0';
  signal rst_n  : std_logic := '0';
  signal pix_en : std_logic := '0';
  signal done   : boolean := false;

  signal a_raddr, b_raddr : fb_addr_t;
  signal a_rdata, b_rdata : pixel_t := (others => '0');
  signal a_r, b_r, a_g, b_g : std_logic_vector(2 downto 0);
  signal a_b, b_b : std_logic_vector(1 downto 0);
  signal a_hs, b_hs, a_vs, b_vs : std_logic;
begin
  clk <= not clk after 5 ns when not done;
  rst_n <= '1' after 200 ns;

  process (clk)
    variable n : natural range 0 to PIX_DIV - 1 := 0;
  begin
    if rising_edge(clk) then
      if n = PIX_DIV - 1 then n := 0; pix_en <= '1'; else n := n + 1; pix_en <= '0'; end if;
    end if;
  end process;

  -- two framebuffer models, 1-cycle read latency
  process (clk)
  begin
    if rising_edge(clk) then
      assert to_integer(b_raddr) < FB_PIXELS report "SCALE2X read address out of range" severity failure;
      a_rdata <= mem(to_integer(a_raddr));
      b_rdata <= mem(to_integer(b_raddr));
    end if;
  end process;

  u_double : entity work.vga_scanout
    generic map (UPSCALE => "DOUBLE")
    port map (clk_i => clk, rst_n_i => rst_n, pix_en_i => pix_en,
              fb_raddr_o => a_raddr, fb_rdata_i => a_rdata,
              vga_r_o => a_r, vga_g_o => a_g, vga_b_o => a_b, vga_hs_n_o => a_hs, vga_vs_n_o => a_vs);

  u_s2x : entity work.vga_scanout
    generic map (UPSCALE => "SCALE2X")
    port map (clk_i => clk, rst_n_i => rst_n, pix_en_i => pix_en,
              fb_raddr_o => b_raddr, fb_rdata_i => b_rdata,
              vga_r_o => b_r, vga_g_o => b_g, vga_b_o => b_b, vga_hs_n_o => b_hs, vga_vs_n_o => b_vs);

  -- syncs must match on every clock
  process (clk)
  begin
    if rising_edge(clk) and rst_n = '1' and not done then
      assert a_hs = b_hs and a_vs = b_vs report "SCALE2X syncs differ from DOUBLE" severity failure;
    end if;
  end process;

  checker : process
    variable errors : natural := 0;
    variable x, y   : natural;
    variable pix    : pixel_t;

    procedure next_pixel is
    begin
      for k in 1 to PIX_DIV loop wait until falling_edge(clk); end loop;
    end procedure;
  begin
    wait until rst_n = '1';
    -- same alignment as vga_scanout_tb: vsync rise, hsync rise, back porches
    -- (the first frame after reset is skipped so the window pipeline is full)
    wait until rising_edge(b_vs);
    wait until rising_edge(b_vs);
    wait until rising_edge(b_hs);
    wait until falling_edge(clk);
    for i in 1 to H_BACK + (V_BACK - 1) * H_TOTAL loop next_pixel; end loop;

    for p in 0 to H_TOTAL * V_TOTAL - 1 loop
      x := p mod H_TOTAL;
      y := p / H_TOTAL;
      pix := b_r & b_g & b_b;
      if x < H_VISIBLE and y < V_VISIBLE then
        if pix /= expected(x, y) then
          if errors < 10 then
            report "pixel (" & integer'image(x) & "," & integer'image(y) & ") = " & to_hstring(pix) &
                   ", expected " & to_hstring(expected(x, y)) severity error;
          end if;
          errors := errors + 1;
        end if;
      elsif pix /= x"00" then
        if errors < 10 then report "blanking not black" severity error; end if;
        errors := errors + 1;
      end if;
      next_pixel;
    end loop;

    done <= true;
    if errors = 0 then
      report "vga_scanout_scale2x_tb: ALL TESTS PASSED";
    else
      report "FAIL: errors=" & integer'image(errors) severity failure;
    end if;
    wait;
  end process;
end architecture;
