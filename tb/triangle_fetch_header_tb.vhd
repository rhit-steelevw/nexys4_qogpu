-- Header regression with a synchronous ROM fixture. Compile after block_b.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity triangle_fetch_header_tb is end entity;
architecture sim of triangle_fetch_header_tb is
  type ram_t is array(0 to 1023) of bit_vector(31 downto 0);
  impure function load_image return ram_t is
    file f : text open read_mode is "data/cube_init.txt";
    variable row : line;
    variable r : ram_t;
  begin
    for i in r'range loop readline(f,row);read(row,r(i));end loop;
    return r;
  end;
  constant ROM : ram_t := load_image;
  type face_t is array(0 to 2) of natural;
  type faces_t is array(1 to 12) of face_t;
  constant FACES : faces_t :=
    ((1,2,4),(3,4,2),(5,6,8),(7,8,6),(9,10,12),(11,12,10),
     (13,14,16),(15,16,14),(17,18,20),(19,20,18),(21,22,24),(23,24,22));
  type ids_t is array(0 to 2) of unsigned(31 downto 0);
  type xyz_t is array(0 to 2,0 to 2) of signed(31 downto 0);
  signal clk : std_logic := '0';
  signal rstn, start, ready : std_logic := '0';
  signal can_start, valid, last, err : std_logic;
  signal addr : unsigned(9 downto 0);
  signal data : std_logic_vector(31 downto 0) := (others=>'0');
  signal header : std_logic_vector(31 downto 0) := (others=>'0');
  signal tex_hdr : std_logic_vector(31 downto 0) := x"00000010";   -- texture header word (N)
  signal tex_base : natural := 180;
  signal tex_size : unsigned(8 downto 0);
  signal tex_stride, tex_data_base : unsigned(9 downto 0);
  signal ids : ids_t;
  signal xyz : xyz_t;
begin
  clk <= not clk after 5 ns;
  -- Extra faces reuse IDs 1,2,4. Geometry region is identical to the cube.
  -- The texture header word (rule 21) sits at 144 + 3*count; tex_base/tex_hdr
  -- model it for the frame under test.
  process(clk)
    variable a : natural;
  begin
    if rising_edge(clk) and not is_x(std_logic_vector(addr)) then
      a:=to_integer(addr);
      if a=1023 then data<=header;
      elsif a=tex_base then data<=tex_hdr;
      elsif a>=180 and a<tex_base then
        case (a-144) mod 3 is
          when 0=>data<=std_logic_vector(to_unsigned(1,32));
          when 1=>data<=std_logic_vector(to_unsigned(2,32));
          when others=>data<=std_logic_vector(to_unsigned(4,32));
        end case;
      else data<=to_stdlogicvector(ROM(a));
      end if;
    end if;
  end process;
  dut : entity work.triangle_fetch
    port map(clk_i=>clk,rstn_i=>rstn,frame_start_valid_i=>start,
      frame_start_ready_o=>can_start,mem_addr_o=>addr,mem_data_i=>data,
      tex_size_o=>tex_size,tex_stride_o=>tex_stride,tex_data_base_o=>tex_data_base,
      triangle_valid_o=>valid,triangle_ready_i=>ready,triangle_last_o=>last,err_o=>err,
      vertex_a_id_o=>ids(0),vertex_a_x_o=>xyz(0,0),vertex_a_y_o=>xyz(0,1),vertex_a_z_o=>xyz(0,2),
      vertex_b_id_o=>ids(1),vertex_b_x_o=>xyz(1,0),vertex_b_y_o=>xyz(1,1),vertex_b_z_o=>xyz(1,2),
      vertex_c_id_o=>ids(2),vertex_c_x_o=>xyz(2,0),vertex_c_y_o=>xyz(2,1),vertex_c_z_o=>xyz(2,2));
  stimulus : process
    procedure tick is
    begin wait until rising_edge(clk);wait for 1 ns;end;
    procedure start_frame(bits : std_logic_vector(31 downto 0)) is
    begin
      assert can_start='1' report "Not idle at frame start" severity failure;
      header<=bits;start<='1';tick;start<='0';
      assert addr=1023 and can_start='0'
        report "First read must be the face-count header" severity failure;
    end;
    procedure run_frame(count : positive) is
      variable expected : face_t;
      variable saved : xyz_t;
    begin
      tex_base<=144+3*count;tex_hdr<=x"00000010";tick;
      ready<='0';start_frame(std_logic_vector(to_unsigned(count,32)));
      -- The count must be latched, not read again during traversal.
      tick;tick;header<=x"FFFFFFFF";
      for face in 1 to count loop
        for timeout in 1 to 100 loop exit when valid='1';tick;end loop;
        assert valid='1' and err='0' report "Triangle timeout/fault" severity failure;
        if face<=12 then expected:=FACES(face);else expected:=(1,2,4);end if;
        for slot in 0 to 2 loop
          assert ids(slot)=to_unsigned(expected(slot),32) report "Wrong face payload" severity failure;
          for axis in 0 to 2 loop
            assert xyz(slot,axis)=signed(to_stdlogicvector(ROM(6*(expected(slot)-1)+axis)))
              report "Wrong coordinate" severity failure;
          end loop;
        end loop;
        assert (last='1')=(face=count) report "Last marker ignored header" severity failure;
        saved:=xyz;
        for cycle in 1 to 2 loop
          tick;
          assert valid='1' and xyz=saved and (last='1')=(face=count)
            report "Stalled header-driven output changed" severity failure;
        end loop;
        ready<='1';tick;ready<='0';
      end loop;
      assert can_start='1' and valid='0' report "Wrong triangle count" severity failure;
      assert tex_size=16 and tex_stride=64 and tex_data_base=to_unsigned(145+3*count,10)
        report "Wrong texture size, stride or data base" severity failure;
      for cycle in 1 to 4 loop tick;assert valid='0' severity failure;end loop;
    end;
    procedure reject_texture(count : positive; bits : std_logic_vector(31 downto 0)) is
    begin
      tex_base<=144+3*count;tex_hdr<=bits;tick;
      start_frame(std_logic_vector(to_unsigned(count,32)));
      for timeout in 1 to 20 loop exit when err='1';tick;end loop;
      assert err='1' and valid='0' and can_start='0'
        report "Bad texture header did not fault" severity failure;
      start<='1';
      for cycle in 1 to 4 loop
        tick;assert err='1' and valid='0' and can_start='0' severity failure;
      end loop;
      start<='0';rstn<='0';tick;rstn<='1';tick;
    end;
    procedure accept_texture(count : positive; bits : std_logic_vector(31 downto 0);
                             n : positive) is
    begin
      tex_base<=144+3*count;tex_hdr<=bits;tick;
      start_frame(std_logic_vector(to_unsigned(count,32)));
      for timeout in 1 to 100 loop exit when valid='1' or err='1';tick;end loop;
      assert valid='1' and err='0' report "Good texture header faulted" severity failure;
      assert tex_size=n and tex_stride=(n*n+3)/4 and tex_data_base=145+3*count
        report "Wrong texture size, stride or data base" severity failure;
      rstn<='0';tick;rstn<='1';tick;
    end;
    procedure reject_header(bits : std_logic_vector(31 downto 0)) is
    begin
      start_frame(bits);
      for timeout in 1 to 10 loop exit when err='1';tick;end loop;
      assert err='1' and valid='0' and can_start='0' and addr=1023
        report "Malformed header did not fault before geometry access" severity failure;
      start<='1';
      for cycle in 1 to 4 loop
        tick;assert err='1' and valid='0' and can_start='0' severity failure;
      end loop;
      start<='0';rstn<='0';tick;rstn<='1';tick;
    end;
  begin
    rstn<='0';tick;rstn<='1';tick;
    run_frame(1);run_frame(2);run_frame(12);run_frame(13);run_frame(164);
    reject_header(x"00000000");
    reject_header(x"0000012F"); -- 303, beyond the loose face-count bound (N = 1 textures).
    reject_header(x"FFFFFFFF");
    -- rule 21 at 1024 words: 23x23 fits next to 12 faces, 24x24 and 256x256 do not
    accept_texture(12,x"00000017",23);
    accept_texture(12,x"00000001",1);
    reject_texture(12,x"00000018");
    reject_texture(12,x"00000000");   -- 0 means 256
    reject_texture(12,x"00000100");   -- bits 31..8 must be 0
    reject_texture(12,x"80000010");
    reject_texture(165,x"00000010");  -- 165 faces leave no room for 16x16
    run_frame(2);
    report "triangle_fetch_header_tb: ALL TESTS PASSED";
    finish(0);wait;
  end process;
  watchdog : process
  begin wait for 300 us;assert false report "Header test timed out" severity failure;wait;end process;
end architecture;
