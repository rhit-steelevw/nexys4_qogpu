-- Initializes 1024 BRAM words, including face-count header at word 1023.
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
      INIT_FILE : string := "data/cube_init.txt"
   );
   port (
      clk  : in  std_logic;
      addr : in  unsigned(9 downto 0);           -- Word address: 0..1023
      data : out std_logic_vector(31 downto 0);
      -- port B (E5 texel reads). Defaulted so existing instances still elaborate.
      addr_b : in  unsigned(9 downto 0) := (others => '0');
      data_b : out std_logic_vector(31 downto 0)
   );
end entity asset_memory;

architecture rtl of asset_memory is
   type rom_t is array (0 to 1023) of bit_vector(31 downto 0);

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