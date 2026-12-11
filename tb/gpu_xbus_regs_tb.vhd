library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
entity gpu_xbus_regs_tb is end;
architecture sim of gpu_xbus_regs_tb is
  signal clk : std_logic := '0';
  signal rstn : std_logic := '0';
  signal adr, wd, rd, rotdata : std_logic_vector(31 downto 0) := (others => '0');
  signal we, cyc, stb, ack, berr, wr, start : std_logic := '0';
  signal sel : std_logic_vector(3 downto 0) := "1111";
  signal rot_sel : unsigned(2 downto 0);
  signal busy, done, fault : std_logic;
  signal inject_error, clr_done, ready, frame_done : std_logic := '0';
  signal clr_start, frame_valid : std_logic;
  type coeff_t is array(0 to 5) of signed(31 downto 0);
  signal coeff : coeff_t;
  signal writes, starts, responses : natural := 0;
begin
  clk <= not clk after 5 ns;
  regs : entity work.gpu_xbus_regs
    port map(clk, rstn, adr, wd, we, sel, cyc, stb, rd, ack, berr,
             wr, rot_sel, rotdata, start, busy, done, fault);
  block_a : entity work.command_controller
    port map(clk_i => clk, rstn_i => rstn, start_i => start,
      busy_o => busy, done_o => done, err_i => inject_error, error_o => fault,
      rot_wr_en_i => wr, rot_wr_sel_i => rot_sel, rot_wr_data_i => rotdata,
      cos_x_o => coeff(0), sin_x_o => coeff(1), cos_y_o => coeff(2),
      sin_y_o => coeff(3), cos_z_o => coeff(4), sin_z_o => coeff(5),
      clr_start_o => clr_start, clr_color_o => open, clr_depth_o => open,
      clr_done_i => clr_done, frame_start_valid_o => frame_valid,
      frame_start_ready_i => ready, frame_done_i => frame_done);
  monitor : process(clk)
  begin
    if rising_edge(clk) then
      assert not(ack = '1' and berr = '1') report "ACK and ERR together" severity failure;
      if rstn = '0' then writes <= 0; starts <= 0; responses <= 0;
      else
        if wr = '1' then writes <= writes + 1; end if;
        if start = '1' then starts <= starts + 1; end if;
        if ack = '1' or berr = '1' then responses <= responses + 1; end if;
      end if;
    end if;
  end process;
  process
    procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end;
    procedure transfer(offset : natural; writing : boolean;
      value : std_logic_vector(31 downto 0);
      expected_error : boolean := false; hold_strobe : boolean := false;
      lanes : std_logic_vector(3 downto 0) := "1111";
      base : unsigned(31 downto 0) := x"F0000000") is
      variable seen : boolean := false;
      variable old_responses : natural;
    begin
      old_responses := responses;
      wait until falling_edge(clk);
      adr <= std_logic_vector(base + offset); wd <= value; sel <= lanes;
      if writing then we <= '1'; else we <= '0'; end if;
      cyc <= '1'; stb <= '1';
      tick;
      wait until falling_edge(clk);
      if not hold_strobe then
        stb <= '0';
        -- Deliberately poison inputs: execution must use the latched payload.
        adr <= x"DEADBEEF"; wd <= x"BAD0BAD0"; we <= not we; sel <= "0000";
      end if;
      for i in 1 to 8 loop
        tick;
        if ack = '1' or berr = '1' then
          assert (berr = '1') = expected_error report "Wrong bus response" severity failure;
          seen := true; exit;
        end if;
      end loop;
      assert seen report "Bus response timeout" severity failure;
      if hold_strobe then
        for i in 1 to 6 loop tick; end loop;
        assert responses = old_responses + 1 report "Held STB replayed request" severity failure;
      else tick;
      end if;
      wait until falling_edge(clk); cyc <= '0'; stb <= '0';
      tick; tick;
    end;
    procedure status(value : std_logic_vector(31 downto 0)) is
    begin
      transfer(4, false, x"00000000");
      assert rd = value report "STATUS mismatch: " & to_hstring(rd) severity failure;
    end;
    procedure finish_frame is
    begin
      assert busy = '1' report "A did not start" severity failure;
      clr_done <= '1'; tick; clr_done <= '0';
      tick;
      assert frame_valid = '1' report "A did not request B" severity failure;
      ready <= '1'; tick; ready <= '0'; tick;
      frame_done <= '1'; tick; frame_done <= '0'; tick; tick;
    end;
    variable before_writes, before_starts : natural;
  begin
    tick; tick; rstn <= '1'; tick;
    status(x"00000000");
    for i in 0 to 5 loop
      transfer(8 + 4*i, true, std_logic_vector(to_signed(1000+i, 32)),
               hold_strobe => i = 0);
    end loop;
    assert writes = 6 report "Coefficient write count" severity failure;
    transfer(0, true, x"00000001");
    assert starts = 1 report "START count" severity failure;
    for i in 0 to 5 loop
      assert coeff(i) = 1000+i report "First rotation snapshot" severity failure;
    end loop;
    status(x"00000001");
    transfer(0, true, x"00000001", true);
    for i in 0 to 5 loop
      transfer(8 + 4*i, true, std_logic_vector(to_signed(-2000-i, 32)));
      assert coeff(i) = 1000+i report "Active rotation changed while busy" severity failure;
    end loop;
    finish_frame;
    status(x"00000002"); status(x"00000002");
    before_writes := writes; before_starts := starts;
    transfer(4, true, x"00000000", true);
    transfer(8, false, x"00000000", true);
    transfer(0, false, x"00000000", true);
    transfer(32, true, x"00000000", true);
    transfer(256, false, x"00000000", true);
    transfer(9, true, x"00000000", true);
    transfer(8, true, x"00000000", true, lanes => "0011");
    transfer(4, false, x"00000000", true, lanes => "0000");
    transfer(0, true, x"00000002", true);
    transfer(4, false, x"00000000", true, base => x"E0000000");
    transfer(0, true, x"00000000");
    assert writes = before_writes and starts = before_starts
      report "Invalid/no-op accesses had side effects" severity failure;
    status(x"00000002");
    transfer(0, true, x"00000001", hold_strobe => true);
    for i in 0 to 5 loop
      assert coeff(i) = -2000-i report "Second rotation snapshot" severity failure;
    end loop;
    status(x"00000001");
    finish_frame; status(x"00000002");
    -- Abandon a captured request before execution.
    wait until falling_edge(clk);
    cyc <= '1'; stb <= '1'; we <= '1'; sel <= "1111";
    adr <= x"F0000008"; wd <= x"77777777";
    tick; wait until falling_edge(clk); cyc <= '0'; stb <= '0';
    for i in 1 to 5 loop tick; end loop;
    assert writes = before_writes report "Aborted write committed" severity failure;
    -- Fault blocks START but does not prevent status and pending writes.
    inject_error <= '1'; tick; inject_error <= '0'; tick;
    status(x"00000006");
    transfer(0, true, x"00000001", true);
    status(x"00000006");
    -- Shared reset clears sticky status and an outstanding request.
    wait until falling_edge(clk);
    cyc <= '1'; stb <= '1'; we <= '1'; adr <= x"F0000000"; wd <= x"00000001";
    tick; rstn <= '0'; tick;
    cyc <= '0'; stb <= '0'; rstn <= '1'; tick; tick;
    status(x"00000000");
    assert starts = 0 report "Reset did not cancel request" severity failure;
    assert coeff(0) = 63303 report "A reset defaults" severity failure;
    report "gpu_xbus_regs_tb: ALL TESTS PASSED";
    stop; wait;
  end process;
  process begin wait for 100 us; assert false report "Testbench watchdog" severity failure; end process;
end architecture;
