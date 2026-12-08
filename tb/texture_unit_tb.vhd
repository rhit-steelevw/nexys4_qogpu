-- texture_unit_tb: E5 handshake and colour selection against the real asset ROM
-- (rtl/data/cube_init.txt with the Minecraft grass fixture, N = 12, base 180).
--
-- Cases:
--   1. PASS: tag goes straight through, SHADE off.
--   2. FLAT: tag 1..3 -> FLAT_PALETTE.
--   3. TEXTURE: corners of textures 1, 2, 3 against texels.csv.
--   4. TEXTURE: u44 = 224/225 and 239/240 boundaries (clamp to texel 15).
--   5. Markers: kill/eot/eof pass through in order, no ROM read.
--   6. Back-pressure: out_ready low, payload held.
--   7. SHADE on: texel then depth_cue.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.raster_pkg.all;
use work.texture_pkg.all;

entity texture_unit_check is
  generic (MODE : string; SHADE : boolean := false);
  port (done_o : out boolean := false; errors_o : out natural := 0);
end entity;

architecture sim of texture_unit_check is
  constant CLK_PERIOD : time := 10 ns;
  signal clk : std_logic := '0';
  signal rst_n : std_logic := '0';
  signal in_valid, in_ready, out_valid, out_ready : std_logic := '0';
  signal in_x : unsigned(8 downto 0) := (others => '0');
  signal in_y : unsigned(7 downto 0) := (others => '0');
  signal in_z : unsigned(7 downto 0) := (others => '0');
  signal in_u, in_v : uv44_t := (others => '0');
  signal in_kill, in_eot, in_eof : std_logic := '0';
  signal in_tag : pixel_t := (others => '0');
  signal tex_addr : rom_addr_t;
  signal tex_data, rom_a_data : std_logic_vector(31 downto 0);
  signal out_x : unsigned(8 downto 0);
  signal out_y : unsigned(7 downto 0);
  signal out_z : unsigned(7 downto 0);
  signal out_kill, out_eot, out_eof : std_logic;
  signal out_color : pixel_t;
  signal running : boolean := true;
begin
  clk <= not clk after CLK_PERIOD / 2 when running;

  u_rom : entity work.asset_memory
    port map (clk => clk, addr => (others => '0'), data => rom_a_data,
              addr_b => tex_addr, data_b => tex_data);

  dut : entity work.texture_unit
    generic map (DEPTH_W => 8, MODE => MODE, SHADE => SHADE)
    port map (
      clk_i => clk, rst_n_i => rst_n,
      in_valid_i => in_valid, in_ready_o => in_ready,
      in_x_i => in_x, in_y_i => in_y, in_z_i => in_z, in_u_i => in_u, in_v_i => in_v,
      in_kill_i => in_kill, in_eot_i => in_eot, in_eof_i => in_eof, in_tag_i => in_tag,
      tex_addr_o => tex_addr, tex_data_i => tex_data, texture_base_i => to_unsigned(180, 10),
      out_valid_o => out_valid, out_ready_i => out_ready,
      out_x_o => out_x, out_y_o => out_y, out_z_o => out_z,
      out_kill_o => out_kill, out_eot_o => out_eot, out_eof_o => out_eof,
      out_color_o => out_color
    );

  stim : process
    variable errors : natural := 0;

    -- send one covered fragment and return the colour E5 produced
    procedure frag(tag : pixel_t; u, v : natural; color : out pixel_t) is
    begin
      in_tag <= tag; in_u <= to_unsigned(u, UV44_W); in_v <= to_unsigned(v, UV44_W);
      in_valid <= '1';
      wait until rising_edge(clk) and in_ready = '1';
      in_valid <= '0';
      out_ready <= '1';
      wait until rising_edge(clk) and out_valid = '1';
      color := out_color;
      out_ready <= '0';
    end procedure;

    procedure expect(got, exp : pixel_t; name : string) is
    begin
      if got /= exp then
        report MODE & " " & name & ": got " & to_hstring(got) & ", expected " & to_hstring(exp)
          severity error;
        errors := errors + 1;
      end if;
    end procedure;

    -- send a kill marker; the ROM address must not move
    procedure marker(eot, eof : std_logic; x : natural) is
      variable addr : rom_addr_t;
    begin
      addr := tex_addr;
      in_x <= to_unsigned(x, 9); in_u <= (others => '1'); in_tag <= x"02";
      in_kill <= '1'; in_eot <= eot; in_eof <= eof;
      in_valid <= '1';
      wait until rising_edge(clk) and in_ready = '1';
      in_valid <= '0'; in_kill <= '0'; in_eot <= '0'; in_eof <= '0';
      out_ready <= '1';
      wait until rising_edge(clk) and out_valid = '1';
      if out_kill /= '1' or out_eot /= eot or out_eof /= eof or out_x /= x or tex_addr /= addr then
        report "marker " & integer'image(x) & ": flags, order or ROM read wrong" severity error;
        errors := errors + 1;
      end if;
      out_ready <= '0';
    end procedure;

    -- stall the output and check the payload is held
    procedure stall(cycles : natural) is
      variable held : pixel_t;
    begin
      in_tag <= x"01"; in_u <= x"00"; in_v <= x"00";
      in_x <= to_unsigned(100 + cycles, 9); in_y <= to_unsigned(cycles, 8);
      in_z <= to_unsigned(cycles, 8);
      in_valid <= '1';
      wait until rising_edge(clk) and in_ready = '1';
      in_valid <= '0';
      in_x <= (others => '0'); in_y <= (others => '0'); in_z <= (others => '0');
      wait until rising_edge(clk) and out_valid = '1';
      held := out_color;
      for i in 1 to cycles loop
        wait until rising_edge(clk);
        if out_valid /= '1' or in_ready /= '0' or out_color /= held
           or out_x /= 100 + cycles or out_y /= cycles or out_z /= cycles then
          report "stall " & integer'image(cycles) & ": payload not held" severity error;
          errors := errors + 1;
        end if;
      end loop;
      out_ready <= '1';
      wait until rising_edge(clk);
      out_ready <= '0';
      expect(held, x"4C", "stalled texel");
    end procedure;

    type case_t is record
      t, u, v : natural;
      exp     : pixel_t;
    end record;
    type cases_t is array (natural range <>) of case_t;
    -- u, v are 4.4 inputs; expected bytes are from texels.csv
    constant TEXELS : cases_t := (
      (1,   0,   0, x"4C"), (1, 240, 240, x"4C"),
      (2,   0,   0, x"B1"), (2, 240, 240, x"44"), (2,   0, 240, x"8D"),
      (3,   0,   0, x"75"), (3, 240, 240, x"44"), (3,   0, 240, x"8D"),
      (1, 224,   0, x"28"), (1, 225,   0, x"4C"),
      (1, 239,   0, x"4C"), (1, 240,   0, x"4C"));

    variable c : pixel_t;
  begin
    rst_n <= '0';
    for i in 1 to 5 loop wait until rising_edge(clk); end loop;
    rst_n <= '1';
    wait until rising_edge(clk);

    if MODE = "PASS" then
      frag(x"E0", 0, 0, c);  expect(c, x"E0", "tag through");
      frag(x"1C", 0, 0, c);  expect(c, x"1C", "tag through");
    elsif MODE = "FLAT" then
      for t in 1 to 3 loop
        frag(std_logic_vector(to_unsigned(t, 8)), 0, 0, c);
        expect(c, FLAT_PALETTE(t), "palette " & integer'image(t));
      end loop;
    elsif SHADE then
      -- B1 = (5,4,1); z = 201 -> k = 156 -> (3,2,0)
      in_z <= to_unsigned(201, 8);
      frag(x"02", 0, 0, c);  expect(c, x"68", "shaded texel");
      in_z <= (others => '0');
      frag(x"02", 0, 0, c);  expect(c, x"B1", "z = 0 unshaded");
    else
      for i in TEXELS'range loop
        frag(std_logic_vector(to_unsigned(TEXELS(i).t, 8)), TEXELS(i).u, TEXELS(i).v, c);
        expect(c, TEXELS(i).exp, "texel case " & integer'image(i));
      end loop;
      marker('1', '0', 11);
      marker('0', '1', 12);
      marker('1', '1', 13);
      for n in 1 to 8 loop
        stall((n * 5) mod 11);
      end loop;
    end if;

    running  <= false;
    errors_o <= errors;
    done_o   <= true;
    wait;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;

entity texture_unit_tb is
end entity;

architecture sim of texture_unit_tb is
  signal d1, d2, d3, d4 : boolean;
  signal e1, e2, e3, e4 : natural;
begin
  c_pass : entity work.texture_unit_check generic map (MODE => "PASS")    port map (d1, e1);
  c_flat : entity work.texture_unit_check generic map (MODE => "FLAT")    port map (d2, e2);
  c_tex  : entity work.texture_unit_check generic map (MODE => "TEXTURE") port map (d3, e3);
  c_shade : entity work.texture_unit_check generic map (MODE => "TEXTURE", SHADE => true) port map (d4, e4);

  process
  begin
    wait until d1 and d2 and d3 and d4 for 1 ms;
    assert d1 and d2 and d3 and d4 report "FAIL: texture_unit checks timed out" severity failure;
    if e1 + e2 + e3 + e4 = 0 then
      report "texture_unit_tb: ALL TESTS PASSED";
    else
      report "FAIL: errors=" & integer'image(e1 + e2 + e3 + e4) severity failure;
    end if;
    wait;
  end process;
end architecture;
