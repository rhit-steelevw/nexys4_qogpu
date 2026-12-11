library ieee;
use ieee.std_logic_1164.all;
library neorv32;
entity nexys_a7_cpu_gpu_top is
  generic (INIT_FILE : string := "data/cube_init.txt";
           UPSCALE : string := "SCALE2X";
           ASSET_ADDR_W : positive range 10 to 17 := 10);
  port (CLK100MHZ, CPU_RESETN : in std_logic;
    VGA_R, VGA_G, VGA_B : out std_logic_vector(3 downto 0);
    VGA_HS, VGA_VS : out std_logic;
    LED : out std_logic_vector(3 downto 0));
end entity;
architecture rtl of nexys_a7_cpu_gpu_top is
  signal reset_pipe : std_logic_vector(3 downto 0) := (others => '0');
  attribute ASYNC_REG : string;
  attribute ASYNC_REG of reset_pipe : signal is "TRUE";
  signal adr, wd, rd, gpio : std_ulogic_vector(31 downto 0);
  signal sel : std_ulogic_vector(3 downto 0);
  signal we, cyc, stb, ack, err : std_ulogic;
  signal r, g : std_logic_vector(2 downto 0);
  signal b : std_logic_vector(1 downto 0);
begin
  process(CLK100MHZ, CPU_RESETN)
  begin
    if CPU_RESETN = '0' then reset_pipe <= (others => '0');
    elsif rising_edge(CLK100MHZ) then reset_pipe <= reset_pipe(2 downto 0) & '1';
    end if;
  end process;
  cpu : entity neorv32.neorv32_top
    generic map (CLOCK_FREQUENCY => 100000000, RISCV_ISA_M => true,
      BOOT_MODE_SELECT => 2, IMEM_EN => true, IMEM_SIZE => 32768,
      DMEM_EN => true, DMEM_SIZE => 16384, IO_GPIO_NUM => 1,
      ICACHE_EN => false, DCACHE_EN => false, CACHE_BURSTS_EN => false,
      XBUS_EN => true, XBUS_TIMEOUT => 64)
    port map (clk_i => CLK100MHZ, rstn_i => reset_pipe(3), gpio_o => gpio,
      xbus_adr_o => adr, xbus_dat_o => wd, xbus_dat_i => rd,
      xbus_we_o => we, xbus_sel_o => sel, xbus_cyc_o => cyc,
      xbus_stb_o => stb, xbus_ack_i => ack, xbus_err_i => err);
  gpu : entity work.gpu_xbus_top
    generic map (INIT_FILE => INIT_FILE, UPSCALE => UPSCALE, ASSET_ADDR_W => ASSET_ADDR_W)
    port map (clk_i => CLK100MHZ, rstn_i => reset_pipe(3),
      xbus_adr_i => adr, xbus_dat_i => wd, xbus_dat_o => rd,
      xbus_we_i => we, xbus_sel_i => sel, xbus_cyc_i => cyc,
      xbus_stb_i => stb, xbus_ack_o => ack, xbus_err_o => err,
      vga_r_o => r, vga_g_o => g, vga_b_o => b,
      vga_hs_o => VGA_HS, vga_vs_o => VGA_VS,
      busy_o => LED(1), done_o => LED(2), error_o => LED(3));
  VGA_R <= r & r(2); VGA_G <= g & g(2); VGA_B <= b & b;
  LED(0) <= gpio(0);
end architecture;
