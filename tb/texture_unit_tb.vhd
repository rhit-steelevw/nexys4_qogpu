-- texture_unit_tb: E5 handshake and colour selection against the real asset ROM
-- (rtl/data/cube_init.txt with the Minecraft grass fixture, 12 faces).
-- Texture-size plan: texture header at word 180 (N = 16), data from word 181,
-- stride 64. texture_unit_size_check below repeats the TEXTURE case for N = 1,
-- 3, 64, 255 and 256 against a synthetic ROM model (a byte that depends on its
-- own address, so a wrong word or lane shows up).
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
              addr_b => resize(tex_addr, 10), data_b => tex_data);

  dut : entity work.texture_unit
    generic map (DEPTH_W => 8, MODE => MODE, SHADE => SHADE)
    port map (
      clk_i => clk, rst_n_i => rst_n,
      in_valid_i => in_valid, in_ready_o => in_ready,
      in_x_i => in_x, in_y_i => in_y, in_z_i => in_z, in_u_i => in_u, in_v_i => in_v,
      in_kill_i => in_kill, in_eot_i => in_eot, in_eof_i => in_eof, in_tag_i => in_tag,
      tex_addr_o => tex_addr, tex_data_i => tex_data, tex_size_i => to_unsigned(16, 9), tex_stride_i => to_unsigned(64, ROM_ADDR_MAX_W),
      tex_data_base_i => to_unsigned(181, ROM_ADDR_MAX_W),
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
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.raster_pkg.all;
use work.texture_pkg.all;

entity texture_unit_size_check is
  generic (N : positive range 1 to 256);
  port (done_o : out boolean := false; errors_o : out natural := 0);
end entity;

architecture sim of texture_unit_size_check is
  constant S    : natural := (N * N + 3) / 4;
  constant BASE : natural := 181;
  signal clk : std_logic := '0';
  signal rst_n : std_logic := '0';
  signal in_valid, in_ready, out_valid, out_ready : std_logic := '0';
  signal in_u, in_v : uv44_t := (others => '0');
  signal in_tag : pixel_t := x"01";
  signal tex_addr : rom_addr_t;
  signal tex_data : std_logic_vector(31 downto 0) := (others => '0');
  signal out_color : pixel_t;
  signal running : boolean := true;

  function model_byte(g : natural) return pixel_t is
  begin
    return std_logic_vector(to_unsigned((g * 7 + g / 256) mod 256, 8));
  end function;
begin
  clk <= not clk after 5 ns when running;

  process (clk)
    variable a : natural;
  begin
    if rising_edge(clk) then
      a := to_integer(tex_addr);
      tex_data <= model_byte(4 * a + 3) & model_byte(4 * a + 2)
                & model_byte(4 * a + 1) & model_byte(4 * a);
    end if;
  end process;

  dut : entity work.texture_unit
    generic map (DEPTH_W => 8, MODE => "TEXTURE", SHADE => false)
    port map (
      clk_i => clk, rst_n_i => rst_n,
      in_valid_i => in_valid, in_ready_o => in_ready,
      in_x_i => (others => '0'), in_y_i => (others => '0'), in_z_i => (others => '0'),
      in_u_i => in_u, in_v_i => in_v,
      in_kill_i => '0', in_eot_i => '0', in_eof_i => '0', in_tag_i => in_tag,
      tex_addr_o => tex_addr, tex_data_i => tex_data,
      tex_size_i => to_unsigned(N, 9), tex_stride_i => to_unsigned(S, ROM_ADDR_MAX_W),
      tex_data_base_i => to_unsigned(BASE, ROM_ADDR_MAX_W),
      out_valid_o => out_valid, out_ready_i => out_ready,
      out_color_o => out_color
    );

  stim : process
    type list_t is array (natural range <>) of natural;
    constant COORDS : list_t := (0, 1, 17, 100, 120, 224, 239, 240, 255);
    variable errors : natural := 0;
    variable tu, tv, p, g : natural;
  begin
    rst_n <= '0';
    for i in 1 to 5 loop wait until rising_edge(clk); end loop;
    rst_n <= '1';
    wait until rising_edge(clk);
    for t in 1 to 6 loop
      for iu in COORDS'range loop
        for iv in COORDS'range loop
          in_tag <= std_logic_vector(to_unsigned(t, 8));
          in_u <= to_unsigned(COORDS(iu), UV44_W);
          in_v <= to_unsigned(COORDS(iv), UV44_W);
          in_valid <= '1';
          wait until rising_edge(clk) and in_ready = '1';
          in_valid <= '0';
          out_ready <= '1';
          wait until rising_edge(clk) and out_valid = '1';
          out_ready <= '0';
          tu := (COORDS(iu) * N) / 240;  if tu > N - 1 then tu := N - 1; end if;
          tv := (COORDS(iv) * N) / 240;  if tv > N - 1 then tv := N - 1; end if;
          p := N * tv + tu;
          g := 4 * (BASE + S * (t - 1) + p / 4) + p mod 4;
          if out_color /= model_byte(g) then
            if errors < 10 then
              report "N=" & integer'image(N) & " t=" & integer'image(t) &
                     " u=" & integer'image(COORDS(iu)) & " v=" & integer'image(COORDS(iv)) &
                     ": got " & to_hstring(out_color) & ", expected " & to_hstring(model_byte(g))
                severity error;
            end if;
            errors := errors + 1;
          end if;
        end loop;
      end loop;
    end loop;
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
  type nat_arr_t is array (1 to 5) of natural;
  signal es : nat_arr_t;
  signal dsz : boolean_vector(1 to 5);
begin
  s1   : entity work.texture_unit_size_check generic map (N => 1)   port map (dsz(1), es(1));
  s3   : entity work.texture_unit_size_check generic map (N => 3)   port map (dsz(2), es(2));
  s64  : entity work.texture_unit_size_check generic map (N => 64)  port map (dsz(3), es(3));
  s255 : entity work.texture_unit_size_check generic map (N => 255) port map (dsz(4), es(4));
  s256 : entity work.texture_unit_size_check generic map (N => 256) port map (dsz(5), es(5));

  c_pass : entity work.texture_unit_check generic map (MODE => "PASS")    port map (d1, e1);
  c_flat : entity work.texture_unit_check generic map (MODE => "FLAT")    port map (d2, e2);
  c_tex  : entity work.texture_unit_check generic map (MODE => "TEXTURE") port map (d3, e3);
  c_shade : entity work.texture_unit_check generic map (MODE => "TEXTURE", SHADE => true) port map (d4, e4);

  process
  begin
    wait until d1 and d2 and d3 and d4 and dsz = (dsz'range => true) for 10 ms;
    assert d1 and d2 and d3 and d4 and dsz = (dsz'range => true)
      report "FAIL: texture_unit checks timed out" severity failure;
    if e1 + e2 + e3 + e4 + es(1) + es(2) + es(3) + es(4) + es(5) = 0 then
      report "texture_unit_tb: ALL TESTS PASSED";
    else
      report "FAIL: errors=" & integer'image(e1 + e2 + e3 + e4 + es(1) + es(2) + es(3) + es(4) + es(5))
        severity failure;
    end if;
    wait;
  end process;
end architecture;
