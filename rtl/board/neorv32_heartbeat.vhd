library ieee;
use ieee.std_logic_1164.all;
library neorv32;
use neorv32.neorv32_package.all;
entity neorv32_heartbeat is
  generic (TRACE_EN : boolean := false);
  port (clk_i, rstn_i : in std_logic;
        gpio_o : out std_ulogic_vector(31 downto 0);
        trace_o : out trace_port_t);
end entity;
architecture rtl of neorv32_heartbeat is
begin
  cpu : entity neorv32.neorv32_top
    generic map (
      CLOCK_FREQUENCY => 100000000, DUAL_CORE_EN => false,
      TRACE_PORT_EN => TRACE_EN, RISCV_ISA_M => true,
      BOOT_MODE_SELECT => 2, IMEM_EN => true, IMEM_SIZE => 32768,
      DMEM_EN => true, DMEM_SIZE => 16384, IO_GPIO_NUM => 1,
      ICACHE_EN => false, DCACHE_EN => false, XBUS_EN => false)
    port map (clk_i => clk_i, rstn_i => rstn_i, gpio_o => gpio_o,
              trace_cpu0_o => trace_o);
end architecture;
