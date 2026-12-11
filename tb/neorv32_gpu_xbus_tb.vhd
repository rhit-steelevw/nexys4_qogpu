library ieee;
use ieee.std_logic_1164.all;
use std.env.all;
entity neorv32_gpu_xbus_tb is
  generic (ASSET_ADDR_W : positive := 10);
end;
architecture sim of neorv32_gpu_xbus_tb is
  signal clk : std_logic := '0';
  signal rstn : std_logic := '0';
  signal led : std_logic_vector(3 downto 0);
  signal busy_count, done_count : natural := 0;
begin
  clk <= not clk after 5 ns;
  dut : entity work.nexys_a7_cpu_gpu_top
    generic map (ASSET_ADDR_W => ASSET_ADDR_W)
    port map(CLK100MHZ => clk, CPU_RESETN => rstn,
      VGA_R => open, VGA_G => open, VGA_B => open, VGA_HS => open,
      VGA_VS => open, LED => led);
  process(clk)
    variable prev_busy, prev_done : std_logic := '0';
  begin
    if rising_edge(clk) then
      if rstn = '1' then
        assert led(3) /= '1' report "GPU pipeline error" severity failure;
        if led(1) = '1' and prev_busy = '0' then busy_count <= busy_count + 1; end if;
        if led(2) = '1' and prev_done = '0' then done_count <= done_count + 1; end if;
      end if;
      prev_busy := led(1); prev_done := led(2);
    end if;
  end process;
  process
  begin
    wait for 1 us; rstn <= '1';
    wait until busy_count = 4;
    wait until rising_edge(clk);
    assert busy_count = 4 and done_count = 3 and led(1) = '1'
      report "CPU did not complete three frames and start a fourth" severity failure;
    report "neorv32_gpu_xbus_tb: ALL TESTS PASSED";
    stop; wait;
  end process;
  process begin wait for 1000 ms; assert false report "CPU/XBUS/GPU timeout" severity failure; end process;
end architecture;
