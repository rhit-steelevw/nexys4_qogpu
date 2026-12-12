--Helen Xu
--Last Updated: 11/8/2026
-- VGA scan-out: reads the 320x240 framebuffer and shows it on 640x480
-- with 2x2 pixel doubling. Output is RGB332.
--
-- Pipeline (clk_i cycles):
--   0: vga_timing gives (x, y); fb_raddr_o is computed from them
--   1: fb_rdata_i arrives (framebuffer has 1-cycle read latency);
--      active and the syncs are delayed one cycle to match
--   2: RGB and syncs leave from registers, so every VGA pin is driven
--      straight from a flip-flop
-- pix_en_i is the pixel-rate enable passed to vga_timing (see there).
-- The board's 4-4-4 VGA pins are mapped from RGB332 at the top level.
--
-- UPSCALE (plan: docs/memos/scale2x_texsize_plan.md):
--   "DOUBLE"  each source pixel is a 2x2 block (above). Default; every existing
--             testbench and the fallback bitstream use it.
--   "SCALE2X" each 2x2 block is chosen by scale2x_pick from the source pixel and
--             its four neighbours. A fetch sequencer reads the 5-pixel window of
--             the NEXT source pixel (8 clocks ahead) through the same read port,
--             so no line buffers are needed. Needs pix_en_i at most 1 in 4
--             clocks (the board rate); stage timing and syncs are identical to DOUBLE.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.scale2x_pkg.all;

entity vga_scanout is
  generic (
    UPSCALE : string := "DOUBLE"        -- "DOUBLE" | "SCALE2X"
  );
  port (
    clk_i      : in  std_logic;
    rst_n_i    : in  std_logic;
    pix_en_i   : in  std_logic := '1';
    fb_raddr_o : out fb_addr_t;
    fb_rdata_i : in  pixel_t;
    vga_r_o    : out std_logic_vector(2 downto 0); --3 bits red
    vga_g_o    : out std_logic_vector(2 downto 0); --3 bits green
    vga_b_o    : out std_logic_vector(1 downto 0); --2 bits blue
    vga_hs_n_o : out std_logic;
    vga_vs_n_o : out std_logic;
    vblank_start_o : out std_logic := '0'
  );
end entity;

architecture rtl of vga_scanout is

  signal x, y     : unsigned(9 downto 0);
  signal active   : std_logic;
  signal hs_n     : std_logic;
  signal vs_n     : std_logic;
  signal row_base : fb_addr_t;
  signal active_d : std_logic;
  signal hs_n_d   : std_logic;
  signal vs_n_d   : std_logic;
  -- colour that stage 2 registers onto the pins
  signal pix_color : pixel_t;

begin
  timing : entity work.vga_timing
    port map (
      clk_i     => clk_i,
      rst_n_i   => rst_n_i,
      pix_en_i  => pix_en_i,
      x_o       => x,
      y_o       => y,
      active_o  => active,
      hsync_n_o => hs_n,
      vsync_n_o => vs_n
    );

  vblank_start_o <= '1' when rst_n_i = '1' and pix_en_i = '1' and x = 0 and y = 480
                    else '0';

  assert UPSCALE = "DOUBLE" or UPSCALE = "SCALE2X"
    report "vga_scanout: UPSCALE must be DOUBLE or SCALE2X" severity failure;

  g_double : if UPSCALE = "DOUBLE" generate
    -- screen pixel (x, y) reads framebuffer pixel (x/2, y/2)
    row_base <= resize(resize(y(9 downto 1), FB_ADDR_W) * FB_W, FB_ADDR_W);

    -- outside the picture this would go past the end of the framebuffer, so use 0
    fb_raddr_o <= row_base + resize(x(9 downto 1), FB_ADDR_W) when active = '1'
                  else (others => '0');
    pix_color <= fb_rdata_i;
  end generate;

  g_scale2x : if UPSCALE = "SCALE2X" generate
    -- cur: window of the source pixel on screen now (x/2, y/2)
    -- nxt: window of the next source pixel, filled by the fetch sequencer
    signal cur, nxt : s2x_window_t := S2X_WINDOW_ZERO;
    -- clocks since this source pixel started on screen
    signal phase    : unsigned(3 downto 0) := (others => '0');
    signal pick_d   : pixel_t := (others => '0');
    -- Two address stages isolate neighbour/clamp logic from the row multiply
    -- and from the heavily loaded BRAM address bus. Five reads still fit in
    -- the eight clocks available per source pixel.
    signal fetch_x : natural range 0 to FB_W - 1 := 0;
    signal fetch_y : natural range 0 to FB_H - 1 := 0;
    signal fetch_addr : fb_addr_t := (others => '0');
  begin
    -- address of the next source pixel's window: E, B, H, D, F at phase 0..4
    process (clk_i)
      variable tx, ty, sx, sy : integer;
    begin
      if rising_edge(clk_i) then
        tx := to_integer(x) + 2;
        ty := to_integer(y);
        if tx >= 800 then
          tx := tx - 800;
          ty := ty + 1;
          if ty >= 525 then ty := 0; end if;
        end if;
        sx := tx / 2;
        sy := ty / 2;
        case to_integer(phase) is
          when 1      => sy := sy - 1;
          when 2      => sy := sy + 1;
          when 3      => sx := sx - 1;
          when 4      => sx := sx + 1;
          when others => null;
        end case;
        fetch_x <= clamp_x(sx);
        fetch_y <= clamp_y(sy);
        fetch_addr <= to_unsigned(fetch_y * FB_W + fetch_x, FB_ADDR_W);
      end if;
    end process;

    fb_raddr_o <= fetch_addr;

    process (clk_i)
      variable gap : natural range 0 to 15 := 15;
    begin
      if rising_edge(clk_i) then
        if gap < 15 then gap := gap + 1; end if;
        if pix_en_i = '1' then
          assert gap >= 4
            report "vga_scanout: SCALE2X needs pix_en_i at most 1 in 4 clocks" severity failure;
          gap := 0;
        end if;

        if phase < 15 then phase <= phase + 1; end if;
        case to_integer(phase) is
          when 3      => nxt.e <= fb_rdata_i;
          when 4      => nxt.b <= fb_rdata_i;
          when 5      => nxt.h <= fb_rdata_i;
          when 6      => nxt.d <= fb_rdata_i;
          when 7      => nxt.f <= fb_rdata_i;
          when others => null;
        end case;

        if pix_en_i = '1' and x(0) = '1' then
          cur   <= nxt;
          -- The fifth read arrives on the same edge as the window handoff.
          -- Bypass its next-window register rather than use the previous F.
          if phase = 7 then cur.f <= fb_rdata_i; end if;
          phase <= (others => '0');
        end if;
      end if;
    end process;

    -- stage 1: pick the colour for this screen pixel; same latency as DOUBLE's read
    process (clk_i)
    begin
      if rising_edge(clk_i) then
        pick_d <= scale2x_pick(cur, x(0), y(0));
      end if;
    end process;
    pix_color <= pick_d;
  end generate;

  process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_n_i = '0' then
        active_d   <= '0';
        hs_n_d     <= '1';
        vs_n_d     <= '1';
        vga_r_o    <= (others => '0');
        vga_g_o    <= (others => '0');
        vga_b_o    <= (others => '0');
        vga_hs_n_o <= '1';
        vga_vs_n_o <= '1';
      else
        -- stage 1: line up with fb_rdata_i
        active_d <= active;
        hs_n_d   <= hs_n;
        vs_n_d   <= vs_n;
        -- stage 2: registered outputs, black while blanked
        if active_d = '1' then
          vga_r_o <= pix_color(7 downto 5);
          vga_g_o <= pix_color(4 downto 2);
          vga_b_o <= pix_color(1 downto 0);
        else
          vga_r_o <= (others => '0');
          vga_g_o <= (others => '0');
          vga_b_o <= (others => '0');
        end if;
        vga_hs_n_o <= hs_n_d;
        vga_vs_n_o <= vs_n_d;
      end if;
    end if;
  end process;

end architecture rtl;
