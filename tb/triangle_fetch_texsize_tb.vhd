-- triangle_fetch with ASSET_ADDR_W = 17 (131,072-word ROM): the texture header
-- word (rule 21) is decoded for N = 1, 16, 255 and 256 (byte 0 means 256), and
-- the capacity check passes or faults at the 2**17 - 1 header address.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity triangle_fetch_texsize_tb is end entity;

architecture sim of triangle_fetch_texsize_tb is
  constant W           : positive := 17;
  constant HEADER_ADDR : natural := 2 ** W - 1;
  constant TEX_BASE    : natural := 147;   -- one face: 144 + 3

  signal clk : std_logic := '0';
  signal rstn, start, ready : std_logic := '0';
  signal can_start, valid, last, err : std_logic;
  signal addr : unsigned(W - 1 downto 0);
  signal data : std_logic_vector(31 downto 0) := (others => '0');
  signal tex_hdr : std_logic_vector(31 downto 0) := x"00000010";
  signal tex_size : unsigned(8 downto 0);
  signal tex_stride, tex_data_base, tex_base_s : unsigned(W - 1 downto 0);
begin
  clk <= not clk after 5 ns;

  -- one face (vertices 1, 2, 4); vertex words: u = v = 0, texture ID 1
  process (clk)
    variable a : natural;
  begin
    if rising_edge(clk) and not is_x(std_logic_vector(addr)) then
      a := to_integer(addr);
      if a = HEADER_ADDR then data <= std_logic_vector(to_unsigned(1, 32));
      elsif a = 144 then data <= std_logic_vector(to_unsigned(1, 32));
      elsif a = 145 then data <= std_logic_vector(to_unsigned(2, 32));
      elsif a = 146 then data <= std_logic_vector(to_unsigned(4, 32));
      elsif a = TEX_BASE then data <= tex_hdr;
      elsif a < 144 and a mod 6 = 5 then data <= std_logic_vector(to_unsigned(1, 32));
      else data <= (others => '0');
      end if;
    end if;
  end process;

  dut : entity work.triangle_fetch
    generic map (ASSET_ADDR_W => W)
    port map (clk_i => clk, rstn_i => rstn, frame_start_valid_i => start,
      frame_start_ready_o => can_start, mem_addr_o => addr, mem_data_i => data,
      triangle_valid_o => valid, triangle_ready_i => ready, triangle_last_o => last,
      err_o => err, texture_base_o => tex_base_s,
      tex_size_o => tex_size, tex_stride_o => tex_stride, tex_data_base_o => tex_data_base);

  stimulus : process
    procedure tick is
    begin wait until rising_edge(clk); wait for 1 ns; end;

    procedure frame(bits : std_logic_vector(31 downto 0); n : natural) is
    begin
      tex_hdr <= bits; tick;
      start <= '1'; tick; start <= '0';
      for timeout in 1 to 200 loop exit when valid = '1' or err = '1'; tick; end loop;
      if n = 0 then
        assert err = '1' and valid = '0' report "bad texture header did not fault" severity failure;
      else
        assert valid = '1' and err = '0' report "good texture header faulted" severity failure;
        assert tex_size = n and tex_stride = (n * n + 3) / 4 and tex_data_base = TEX_BASE + 1
          report "wrong size, stride or data base for N = " & integer'image(n) severity failure;
      end if;
      rstn <= '0'; tick; rstn <= '1'; tick;
    end;
  begin
    rstn <= '0'; tick; rstn <= '1'; tick;
    frame(x"00000010", 16);
    frame(x"00000001", 1);
    frame(x"000000FF", 255);
    frame(x"00000000", 256);     -- 0 means 256: 6 * 16384 + 148 <= 131071
    frame(x"00000100", 0);       -- bits 31..8 must be 0
    frame(x"FFFFFF00", 0);
    report "triangle_fetch_texsize_tb: ALL TESTS PASSED";
    finish(0); wait;
  end process;

  watchdog : process
  begin wait for 500 us; assert false report "texsize test timed out" severity failure; wait; end process;
end architecture;
