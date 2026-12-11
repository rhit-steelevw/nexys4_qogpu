-- Bus-facing GPU. Only this wrapper issues starts; no button/autostart.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity gpu_xbus_top is
  generic (INIT_FILE : string := "data/cube_init.txt";
           UPSCALE : string := "SCALE2X";
           ASSET_ADDR_W : positive range 10 to 17 := 10);
  port (
    clk_i, rstn_i : in std_logic;
    xbus_adr_i, xbus_dat_i : in std_logic_vector(31 downto 0);
    xbus_we_i : in std_logic;
    xbus_sel_i : in std_logic_vector(3 downto 0);
    xbus_cyc_i, xbus_stb_i : in std_logic;
    xbus_dat_o : out std_logic_vector(31 downto 0);
    xbus_ack_o, xbus_err_o : out std_logic;
    vga_r_o, vga_g_o : out std_logic_vector(2 downto 0);
    vga_b_o : out std_logic_vector(1 downto 0);
    vga_hs_o, vga_vs_o : out std_logic;
    busy_o, done_o, error_o : out std_logic
  );
end entity;
architecture rtl of gpu_xbus_top is
  signal wr, start, busy, done, err : std_logic;
  signal selector : unsigned(2 downto 0);
  signal wdata : std_logic_vector(31 downto 0);
  signal reset_pipe : std_logic_vector(2 downto 0) := (others => '0');
begin
  process(clk_i, rstn_i)
  begin
    if rstn_i = '0' then reset_pipe <= (others => '0');
    elsif rising_edge(clk_i) then reset_pipe <= reset_pipe(1 downto 0) & '1';
    end if;
  end process;
  regs : entity work.gpu_xbus_regs
    port map (clk_i => clk_i, rstn_i => reset_pipe(2),
      xbus_adr_i => xbus_adr_i, xbus_dat_i => xbus_dat_i,
      xbus_we_i => xbus_we_i, xbus_sel_i => xbus_sel_i,
      xbus_cyc_i => xbus_cyc_i, xbus_stb_i => xbus_stb_i,
      xbus_dat_o => xbus_dat_o, xbus_ack_o => xbus_ack_o, xbus_err_o => xbus_err_o,
      rot_wr_en_o => wr, rot_wr_sel_o => selector, rot_wr_data_o => wdata,
      start_o => start, busy_i => busy, done_i => done, error_i => err);
  gpu : entity work.gpu_top
    generic map (INIT_FILE => INIT_FILE, UPSCALE => UPSCALE, ASSET_ADDR_W => ASSET_ADDR_W)
    port map (clk => clk_i, rst_n => reset_pipe(2), start_i => start,
      vga_r => vga_r_o, vga_g => vga_g_o, vga_b => vga_b_o,
      vga_hs_n => vga_hs_o, vga_vs_n => vga_vs_o,
      busy_o => busy, frame_done_o => done_o, error_o => err,
      rot_wr_en_i => wr, rot_wr_sel_i => selector, rot_wr_data_i => wdata,
      done_pulse_o => done);
  busy_o <= busy;
  error_o <= err;
end architecture;
