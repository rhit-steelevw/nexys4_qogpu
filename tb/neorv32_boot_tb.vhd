library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
library neorv32;
use neorv32.neorv32_package.all;
entity neorv32_boot_tb is end entity;
architecture sim of neorv32_boot_tb is
  signal clk : std_logic := '0';
  signal rstn : std_logic := '0';
  signal gpio : std_ulogic_vector(31 downto 0);
  signal trace : trace_port_t;
begin
  clk <= not clk after 5 ns;
  dut : entity work.neorv32_heartbeat
    generic map (TRACE_EN => true)
    port map (clk_i => clk, rstn_i => rstn, gpio_o => gpio, trace_o => trace);
  process
    variable transitions : natural;
    variable previous : std_ulogic;
    variable saw_entry, saw_marker : boolean;
    variable completed : boolean;
  begin
    for boot in 1 to 2 loop
      rstn <= '0';
      wait for 1 us;
      wait until falling_edge(clk);
      rstn <= '1';
      transitions := 0; previous := '0';
      saw_entry := false; saw_marker := false; completed := false;
      for cycle in 1 to 50000 loop
        wait until rising_edge(clk);
        if trace.valid = '1' then
          assert trace.trap = '0'
            report "CPU exception at PC " & to_hstring(trace.pc_rdata) severity failure;
          if trace.pc_rdata = x"00000000" then saw_entry := true; end if;
          if trace.mem_wmask = "1111" and trace.mem_wdata = x"ADA00001"
             and trace.mem_addr(31 downto 28) = x"8" then
            saw_marker := true;
          end if;
        end if;
        if gpio(0) /= previous then
          assert gpio(0) = '0' or gpio(0) = '1' report "Unknown GPIO" severity failure;
          transitions := transitions + 1;
          previous := gpio(0);
          report "Boot " & integer'image(boot) & ": GPIO transition " &
                 integer'image(transitions) & " to " & std_ulogic'image(gpio(0));
        end if;
        if transitions = 4 then
          assert saw_entry report "No instruction retired at reset entry" severity failure;
          assert saw_marker report "Ada startup marker was not written" severity failure;
          completed := true;
          exit;
        end if;
      end loop;
      assert completed report "CPU boot/heartbeat timeout" severity failure;
    end loop;
    report "neorv32_boot_tb: ALL TESTS PASSED";
    stop;
    wait;
  end process;
end architecture;
