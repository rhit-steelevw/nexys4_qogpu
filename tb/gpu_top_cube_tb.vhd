-- gpu_top_cube_tb: end to end (SCENE = "CUBE"), checked at the VGA pins.
-- Full chain A -> asset ROM -> B (all header faces) -> triangle_transform -> D..E4
-- -> E5 (E5_MODE, depth cue on) -> E6 -> framebuffer -> VGA. Default +15-degree
-- X/Y rotation. Same capture method as gpu_top_tb (below).
-- E5 plan: the MVP's five pixel checks (faces 1 and 12) were removed with
-- FACE_MASK. gpu_top_cube_flat_tb reruns this in FLAT mode.
-- Starts one frame, waits for frame_done_o, then samples vga_r/g/b over one
-- full active frame (every second pixel of every second line undoes the 2x
-- doubling) and writes the 320x240 image to gpu_top.hex, same format as
-- draw_pipeline.hex and two_triangles.hex.
-- Pixel (x, y) leaves the registered outputs 4 * ((V_TOTAL - V_SYNC_START + y)
-- * H_TOTAL + x) clocks after vga_vs_n falls.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.std_logic_textio.all;
use std.textio.all;
use work.qogpu_pkg.all;

entity gpu_top_cube_tb is
  generic (
    E5_MODE   : string := "TEXTURE";
    DUMP_FILE : string := "gpu_top_cube.hex";
    TB_NAME   : string := "gpu_top_cube_tb"
  );
end entity;

architecture sim of gpu_top_cube_tb is
  constant CLK_PERIOD : time := 10 ns;
  constant PIX_DIV    : natural := 4;
  constant H_TOTAL    : natural := 800;
  constant LINES_TO_FRAME : natural := 525 - 490;
  constant BLACK   : pixel_t := x"00";
  constant MAGENTA : pixel_t := x"E3";   -- FLAT_PALETTE debug colour: texture ID missing

  type image_t is array (0 to FB_PIXELS - 1) of pixel_t;

  signal clk, rst_n, start : std_logic := '0';
  signal vga_r, vga_g : std_logic_vector(2 downto 0);
  signal vga_b : std_logic_vector(1 downto 0);
  signal vga_hs_n, vga_vs_n : std_logic;
  signal busy, frame_done, err : std_logic;
  signal done : boolean := false;
begin
  clk <= not clk after CLK_PERIOD / 2 when not done;

  dut : entity work.gpu_top
    generic map (SCENE => "CUBE", E5_MODE => E5_MODE)
    port map (
      clk => clk, rst_n => rst_n, start_i => start,
      vga_r => vga_r, vga_g => vga_g, vga_b => vga_b,
      vga_hs_n => vga_hs_n, vga_vs_n => vga_vs_n,
      busy_o => busy, frame_done_o => frame_done, error_o => err
    );

  stim : process
    variable errors : natural := 0;
    variable img    : image_t;
    variable n, prev_n : natural;
    variable row    : line;
    file output     : text open write_mode is DUMP_FILE;

    procedure expect_pixel(x, y : natural; exp : pixel_t; name : string) is
    begin
      if img(y * FB_W + x) /= exp then
        report name & " pixel (" & integer'image(x) & "," & integer'image(y) & ") = " &
               to_hstring(img(y * FB_W + x)) & ", expected " & to_hstring(exp) severity error;
        errors := errors + 1;
      end if;
    end procedure;
  begin
    rst_n <= '0';
    wait for 10 * CLK_PERIOD;
    wait until rising_edge(clk);
    rst_n <= '1';
    for i in 1 to 20 loop wait until rising_edge(clk); end loop;

    assert frame_done = '0' report "frame_done_o high before start" severity failure;
    assert busy = '0' report "busy_o high before start" severity failure;

    start <= '1';
    wait until rising_edge(clk);
    start <= '0';
    wait until rising_edge(clk);
    wait for 1 ns;
    assert busy = '1' report "busy_o did not rise after start" severity failure;

    wait until frame_done = '1' for 20 ms;
    if frame_done /= '1' then
      report "FAIL: frame_done_o never rose" severity failure;
    end if;
    assert err = '0' report "error_o set" severity failure;

    if vga_vs_n = '0' then
      wait until vga_vs_n = '1';
    end if;
    wait until vga_vs_n = '0';
    wait for 1 ns;

    prev_n := 0;
    for y in 0 to FB_H - 1 loop
      for x in 0 to FB_W - 1 loop
        n := PIX_DIV * ((LINES_TO_FRAME + 2 * y) * H_TOTAL + 2 * x);
        wait for (n - prev_n) * CLK_PERIOD;
        prev_n := n;
        img(y * FB_W + x) := vga_r & vga_g & vga_b;
      end loop;
    end loop;

    expect_pixel( 20,  20, BLACK, "corner outside the cube");
    -- one pixel per visible surface; values from the numeric contract rules
    if E5_MODE = "TEXTURE" then
      expect_pixel(107, 123, x"8C", "front, face 11");
      expect_pixel(167,  81, x"68", "front, face 12");
      expect_pixel(234, 134, x"20", "right, face 8");
      expect_pixel(175, 177, x"8C", "bottom, face 6");
      expect_pixel(140,  39, x"28", "top, face 9");
    else
      expect_pixel(107, 123, x"88", "front, face 11");
      expect_pixel(167,  81, x"88", "front, face 12");
      expect_pixel(234, 134, x"88", "right, face 8");
      expect_pixel(175, 177, x"64", "bottom, face 6");
      expect_pixel(140,  39, x"14", "top, face 9");
    end if;

    n := 0;
    prev_n := 0;                                   -- reused: magenta count
    for i in 0 to FB_PIXELS - 1 loop
      if img(i) = MAGENTA then prev_n := prev_n + 1; end if;
      if img(i) /= BLACK then n := n + 1; end if;
    end loop;
    if prev_n > 0 then
      errors := errors + 1;
      report integer'image(prev_n) & " magenta pixels: texture ID not plumbed" severity error;
    end if;
    report TB_NAME & ": " & integer'image(n) & " non-black pixels (E5_MODE=" & E5_MODE & ")";

    for i in 0 to FB_PIXELS - 1 loop
      hwrite(row, img(i));
      writeline(output, row);
    end loop;
    file_close(output);

    if errors = 0 then
      report TB_NAME & ": ALL TESTS PASSED";
    else
      report "FAIL: errors=" & integer'image(errors) severity failure;
    end if;
    done <= true;
    wait;
  end process;
end architecture;
