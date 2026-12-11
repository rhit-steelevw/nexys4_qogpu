library ieee;
use ieee.std_logic_1164.all;
entity neorv32_heartbeat_top is
  port (CLK100MHZ, CPU_RESETN : in std_logic;
        LED : out std_logic_vector(0 downto 0));
end entity;
architecture rtl of neorv32_heartbeat_top is
  signal gpio : std_ulogic_vector(31 downto 0);
  signal reset_pipe : std_logic_vector(3 downto 0) := (others => '0');
  attribute ASYNC_REG : string;
  attribute ASYNC_REG of reset_pipe : signal is "TRUE";
begin
  -- Assert asynchronously; deassert on the board clock.
  process(CLK100MHZ, CPU_RESETN)
  begin
    if CPU_RESETN = '0' then reset_pipe <= (others => '0');
    elsif rising_edge(CLK100MHZ) then
      reset_pipe <= reset_pipe(2 downto 0) & '1';
    end if;
  end process;
  core : entity work.neorv32_heartbeat
    port map (clk_i => CLK100MHZ, rstn_i => reset_pipe(3),
              gpio_o => gpio, trace_o => open);
  LED(0) <= gpio(0);
end architecture;
