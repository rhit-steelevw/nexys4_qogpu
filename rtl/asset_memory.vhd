-- Initializes 2**ADDR_W BRAM words, including the face-count header in the
-- last word (texture-size plan: ADDR_W = 10 is today's 1024-word image). The
-- init file must have exactly 2**ADDR_W lines (the generators' --addr-width).
-- Two independent synchronous read ports (E5 plan): port A = Block B geometry
-- fetch, port B = E5 texel fetch. Same 1-cycle latency on both. One RAMB36 in
-- read-only dual-port mode, so no arbitration and no second init file.
--https://docs.amd.com/r/2024.2-English/ug901-vivado-synthesis/Initializing-Block-RAM-From-an-External-Data-File-Verilog

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity asset_memory is
   generic (
      INIT_FILE : string := "data/cube_init.txt";
      ADDR_W    : positive := 10
   );
   port (
      clk  : in  std_logic;
      addr : in  unsigned(ADDR_W - 1 downto 0);  -- Word address: 0 .. 2**ADDR_W - 1
      data : out std_logic_vector(31 downto 0);
      -- port B (E5 texel reads). Defaulted so existing instances still elaborate.
      addr_b : in  unsigned(ADDR_W - 1 downto 0) := (others => '0');
      data_b : out std_logic_vector(31 downto 0)
   );
end entity asset_memory;

architecture rtl of asset_memory is
   type rom_t is array (0 to 2 ** ADDR_W - 1) of bit_vector(31 downto 0);

   impure function load_rom(filename : string) return rom_t is
      file input_file : text open read_mode is filename;
      variable row    : line;
      variable result : rom_t;
   begin
      for i in result'range loop
         readline(input_file, row);
         read(row, result(i));
      end loop;
      return result;
   end function;

   signal rom : rom_t := load_rom(INIT_FILE);

   attribute rom_style : string;
   attribute rom_style of rom : signal is "block";
begin
   process(clk)
   begin
      if rising_edge(clk) then
         data   <= to_stdlogicvector(rom(to_integer(addr)));
         data_b <= to_stdlogicvector(rom(to_integer(addr_b)));
      end if;
   end process;
end architecture rtl;