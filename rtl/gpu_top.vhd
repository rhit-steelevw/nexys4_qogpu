-- gpu_top.vhd : top level (RQ-99 Integration 2, Integration 3 front end)
--
-- SCENE = "CUBE" (default): Block A -> asset_memory -> Block B (triangle_fetch,
--   every face in the header) -> triangle_transform (Block C x3) -> draw_pipeline
--   (D..E6, E5 = E5_MODE, SHADE on). A supplies the default +15-degree X/Y
--   rotation; its write port is tied off until RQ-102 (XBUS).
--   E5 reads texels from asset_memory port B; Block B reads geometry on port A.
-- SCENE = "STUB": Block A -> scene_stub -> draw_pipeline (Integration 2 image).
-- Both drive the same seam signals (s_*); only one generate exists.
-- clear_engine + draw_pipeline share the framebuffer write port and, through
-- mem_mux, the depth-buffer memory controller (BRAM back-end).
-- VGA reads the front color bank; clear and draw write the back color bank.
-- Swap a completed frame at vertical blank. Depth is shared across frames.
--
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.qogpu_fx_pkg.all;
use work.mem_if_pkg.all;

entity gpu_top is
  generic (
    DEPTH_W : positive range 1 to 16 := 8;   -- later from RQ-113's board config package
    INTERP  : boolean := true;
    PIX_DIV : positive := 4;                 -- 100 MHz -> 25 MHz pixel enable
    SCENE     : string := "CUBE";           -- "CUBE" | "STUB" | "SWAP_TEST"
    E5_MODE   : string := "TEXTURE";        -- CUBE only: "TEXTURE" | "FLAT" (fallback)
    UPSCALE   : string := "DOUBLE";         -- VGA scan-out: "DOUBLE" | "SCALE2X" (display only)
    INIT_FILE : string := "data/cube_init.txt";                 -- asset ROM image
    -- asset ROM depth 2**ASSET_ADDR_W words; the init file must match the
    -- generators' --addr-width. 10 = 1024 words (16x16), 13 = 64x64, 17 = 256x256.
    ASSET_ADDR_W : positive range 10 to 17 := 10
  );
  port (
    clk, rst_n         : in  std_logic;
    start_i            : in  std_logic;      -- one-cycle pulse: clear + draw one frame
    vga_r, vga_g       : out std_logic_vector(2 downto 0);
    vga_b              : out std_logic_vector(1 downto 0);
    vga_hs_n, vga_vs_n : out std_logic;
    busy_o             : out std_logic;      -- rendering or waiting for VGA swap
    frame_done_o       : out std_logic;      -- sticky: frame committed, cleared by accepted start
    error_o            : out std_logic;      -- Block A sticky error
    vblank_start_o     : out std_logic := '0';
    swap_pending_o     : out std_logic := '0';
    rot_wr_en_i : in std_logic := '0';
    rot_wr_sel_i : in unsigned(2 downto 0) := (others => '0');
    rot_wr_data_i : in std_logic_vector(31 downto 0) := (others => '0');
    done_pulse_o : out std_logic := '0' -- pulse when frame is presented
  );
end entity gpu_top;

architecture rtl of gpu_top is
  -- STUB carries RGB332 in the tag byte, so its E5 must be PASS.
  function e5_mode_for(scn, mode : string) return string is
  begin
    if scn /= "CUBE" then return "PASS"; end if;
    return mode;
  end function;

  signal rst_meta, rst_s : std_logic := '0';
  signal pix_cnt : natural range 0 to PIX_DIV - 1 := 0;
  signal pix_en  : std_logic;

  -- Block A
  signal a_clr_start, a_clr_done : std_logic;
  signal a_clr_color : pixel_t;
  signal a_clr_depth : std_logic_vector(DEPTH_W - 1 downto 0);
  signal a_fs_valid, a_fs_ready : std_logic;
  signal a_done, a_busy, a_err  : std_logic;

  -- Blocks B and C (CUBE scene only)
  signal a_cos_x, a_sin_x, a_cos_y, a_sin_y, a_cos_z, a_sin_z : signed(31 downto 0);
  signal b_err : std_logic := '0';

  -- seam: scene_stub or triangle_transform -> draw_pipeline
  signal s_valid, s_ready : std_logic;
  signal s_v0x, s_v0y, s_v1x, s_v1y, s_v2x, s_v2y : q16_t;
  signal s_z0, s_z1, s_z2 : unsigned(DEPTH_W - 1 downto 0);
  signal s_color : pixel_t;
  signal s_last  : std_logic;
  -- E5 seam (zero in the STUB scene)
  signal s_u0, s_v0, s_u1, s_v1, s_u2, s_v2 : unsigned(3 downto 0) := (others => '0');
  signal tex_addr     : unsigned(16 downto 0);                 -- rom_addr_t
  signal tex_data     : std_logic_vector(31 downto 0) := (others => '0');
  -- texture header (rule 21), from Block B; STUB scene keeps the defaults
  signal tex_size      : unsigned(8 downto 0)  := to_unsigned(16, 9);
  signal tex_stride    : unsigned(16 downto 0) := to_unsigned(64, 17);
  signal tex_data_base : unsigned(16 downto 0) := (others => '0');

  -- draw_pipeline
  signal dp_fb_we : std_logic;
  signal dp_fb_addr : fb_addr_t;
  signal dp_fb_data : pixel_t;
  signal dp_frame_done : std_logic;

  -- clear engine
  signal ce_fb_we : std_logic;
  signal ce_fb_addr : fb_addr_t;
  signal ce_fb_data : pixel_t;
  signal ce_req_v, ce_req_we : std_logic;
  signal ce_req_addr  : fb_addr_t;
  signal ce_req_wdata : std_logic_vector(DEPTH_W - 1 downto 0);

  -- memory
  signal reqs     : mem_req_array_t(0 to MEM_CLIENTS - 1);
  signal readys   : std_logic_vector(0 to MEM_CLIENTS - 1);
  signal mem_req  : mem_req_t;
  signal mem_req_ready, mem_ready : std_logic;
  signal mem_rsp  : mem_rsp_t;

  -- framebuffer
  signal fb_we : std_logic;
  signal fb_waddr, scan_addr : fb_addr_t;
  signal fb_wdata, scan_data : pixel_t;

  signal bank0_data, bank1_data : pixel_t;
  signal bank0_we, bank1_we : std_logic;
  signal front_bank, front_valid, swap_pending : std_logic := '0';
  signal vblank_start, start_accept : std_logic;
  signal frame_done_r : std_logic := '0';
  signal frame_committed : std_logic := '0';
begin
  process (clk)
  begin
    if rising_edge(clk) then
      rst_meta <= rst_n;
      rst_s    <= rst_meta;
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      if rst_s = '0' or pix_cnt = PIX_DIV - 1 then
        pix_cnt <= 0;
      else
        pix_cnt <= pix_cnt + 1;
      end if;
    end if;
  end process;
  pix_en <= '1' when pix_cnt = PIX_DIV - 1 else '0';

  u_a : entity work.command_controller
    generic map (DEPTH_W => DEPTH_W)
    port map (
      clk_i => clk, rstn_i => rst_s,
      start_i => start_accept, busy_o => a_busy, done_o => a_done,
      err_i => b_err, error_o => a_err,                     -- '0' in the STUB scene
      rot_wr_en_i => rot_wr_en_i, rot_wr_sel_i => rot_wr_sel_i, rot_wr_data_i => rot_wr_data_i,
      cos_x_o => a_cos_x, sin_x_o => a_sin_x, cos_y_o => a_cos_y,   -- default prototype view
      sin_y_o => a_sin_y, cos_z_o => a_cos_z, sin_z_o => a_sin_z,
      clr_start_o => a_clr_start, clr_color_o => a_clr_color,
      clr_depth_o => a_clr_depth, clr_done_i => a_clr_done,
      frame_start_valid_o => a_fs_valid, frame_start_ready_i => a_fs_ready,
      frame_done_i => dp_frame_done
    );

  assert SCENE = "CUBE" or SCENE = "STUB" or SCENE = "SWAP_TEST"
    report "gpu_top: invalid SCENE" severity failure;

  g_stub : if SCENE /= "CUBE" generate
    signal stub_color : pixel_t;
  begin
    u_stub : entity work.scene_stub
      generic map (DEPTH_W => DEPTH_W)
      port map (
        clk_i => clk, rst_n_i => rst_s,
        start_valid_i => a_fs_valid, start_ready_o => a_fs_ready,
        out_valid_o => s_valid, out_ready_i => s_ready,
        out_v0_x_o => s_v0x, out_v0_y_o => s_v0y,
        out_v1_x_o => s_v1x, out_v1_y_o => s_v1y,
        out_v2_x_o => s_v2x, out_v2_y_o => s_v2y,
        out_v0_z_o => s_z0, out_v1_z_o => s_z1, out_v2_z_o => s_z2,
        out_color_o => stub_color, out_last_o => s_last
      );
    s_color <= (stub_color xor x"E0") when SCENE = "SWAP_TEST" and front_bank = '1' else stub_color;
    b_err <= '0';
  end generate;

  g_cube : if SCENE = "CUBE" generate
    -- Block B -> triangle_transform payload
    signal rom_addr : unsigned(ASSET_ADDR_W - 1 downto 0);
    signal b_stride, b_data_base : unsigned(ASSET_ADDR_W - 1 downto 0);
    signal rom_data : std_logic_vector(31 downto 0);
    signal t_valid, t_ready, t_last : std_logic;
    signal va_id, vb_id, vc_id : unsigned(31 downto 0);
    signal va_x, va_y, va_z, vb_x, vb_y, vb_z, vc_x, vc_y, vc_z : signed(31 downto 0);
    signal va_u, va_v, vb_u, vb_v, vc_u, vc_v : unsigned(3 downto 0);
    signal b_tex_id : unsigned(2 downto 0);
  begin
    u_rom : entity work.asset_memory
      generic map (INIT_FILE => INIT_FILE, ADDR_W => ASSET_ADDR_W)
      port map (clk => clk, addr => rom_addr, data => rom_data,
                addr_b => resize(tex_addr, ASSET_ADDR_W),     -- port B: E5 texels
                data_b => tex_data);

    u_b : entity work.triangle_fetch
      generic map (ASSET_ADDR_W => ASSET_ADDR_W)
      port map (
        clk_i => clk, rstn_i => rst_s,
        frame_start_valid_i => a_fs_valid, frame_start_ready_o => a_fs_ready,
        mem_addr_o => rom_addr, mem_data_i => rom_data,
        triangle_valid_o => t_valid, triangle_ready_i => t_ready,
        triangle_last_o => t_last, err_o => b_err,
        vertex_a_id_o => va_id, vertex_a_x_o => va_x, vertex_a_y_o => va_y, vertex_a_z_o => va_z,
        vertex_b_id_o => vb_id, vertex_b_x_o => vb_x, vertex_b_y_o => vb_y, vertex_b_z_o => vb_z,
        vertex_c_id_o => vc_id, vertex_c_x_o => vc_x, vertex_c_y_o => vc_y, vertex_c_z_o => vc_z,
        vertex_a_u_o => va_u, vertex_a_v_o => va_v,
        vertex_b_u_o => vb_u, vertex_b_v_o => vb_v,
        vertex_c_u_o => vc_u, vertex_c_v_o => vc_v,
        tex_id_o => b_tex_id, texture_base_o => open,
        tex_size_o => tex_size, tex_stride_o => b_stride, tex_data_base_o => b_data_base
      );
    tex_stride    <= resize(b_stride, 17);
    tex_data_base <= resize(b_data_base, 17);

    u_c : entity work.triangle_transform
      generic map (DEPTH_W => DEPTH_W)
      port map (
        clk_i => clk, rstn_i => rst_s,
        tri_valid_i => t_valid, tri_ready_o => t_ready, tri_last_i => t_last,
        vertex_a_id_i => va_id, vertex_b_id_i => vb_id, vertex_c_id_i => vc_id,
        vertex_a_x_i => va_x, vertex_a_y_i => va_y, vertex_a_z_i => va_z,
        vertex_b_x_i => vb_x, vertex_b_y_i => vb_y, vertex_b_z_i => vb_z,
        vertex_c_x_i => vc_x, vertex_c_y_i => vc_y, vertex_c_z_i => vc_z,
        vertex_a_u_i => va_u, vertex_a_v_i => va_v,
        vertex_b_u_i => vb_u, vertex_b_v_i => vb_v,
        vertex_c_u_i => vc_u, vertex_c_v_i => vc_v,
        tex_id_i => b_tex_id,
        cos_x_i => a_cos_x, sin_x_i => a_sin_x, cos_y_i => a_cos_y,
        sin_y_i => a_sin_y, cos_z_i => a_cos_z, sin_z_i => a_sin_z,
        out_valid_o => s_valid, out_ready_i => s_ready,
        out_v0_x_o => s_v0x, out_v0_y_o => s_v0y,
        out_v1_x_o => s_v1x, out_v1_y_o => s_v1y,
        out_v2_x_o => s_v2x, out_v2_y_o => s_v2y,
        out_v0_z_o => s_z0, out_v1_z_o => s_z1, out_v2_z_o => s_z2,
        out_color_o => s_color, out_last_o => s_last,
        out_v0_u_o => s_u0, out_v0_v_o => s_v0,
        out_v1_u_o => s_u1, out_v1_v_o => s_v1,
        out_v2_u_o => s_u2, out_v2_v_o => s_v2
      );
  end generate;

  u_dp : entity work.draw_pipeline
    generic map (DEPTH_W => DEPTH_W, INTERP => INTERP, SHADE => SCENE = "CUBE",
                 E5_MODE => e5_mode_for(SCENE, E5_MODE))
    port map (
      clk_i => clk, rst_n_i => rst_s,
      in_valid_i => s_valid, in_ready_o => s_ready,
      in_v0_x_i => s_v0x, in_v0_y_i => s_v0y,
      in_v1_x_i => s_v1x, in_v1_y_i => s_v1y,
      in_v2_x_i => s_v2x, in_v2_y_i => s_v2y,
      in_v0_z_i => s_z0, in_v1_z_i => s_z1, in_v2_z_i => s_z2,
      in_color_i => s_color, in_last_i => s_last,
      in_v0_u_i => s_u0, in_v0_v_i => s_v0,
      in_v1_u_i => s_u1, in_v1_v_i => s_v1,
      in_v2_u_i => s_u2, in_v2_v_i => s_v2,
      tex_addr_o => tex_addr, tex_data_i => tex_data,
      tex_size_i => tex_size, tex_stride_i => tex_stride, tex_data_base_i => tex_data_base,
      fb_we_o => dp_fb_we, fb_waddr_o => dp_fb_addr, fb_wdata_o => dp_fb_data,
      e4_req_o => reqs(MEM_CLIENT_E4), e4_req_ready_i => readys(MEM_CLIENT_E4),
      mem_rsp_i => mem_rsp,
      e6_req_o => reqs(MEM_CLIENT_E6), e6_req_ready_i => readys(MEM_CLIENT_E6),
      tri_done_o => open, frame_done_o => dp_frame_done
    );

  u_clear : entity work.clear_engine
    generic map (DEPTH_W => DEPTH_W)
    port map (
      clk_i => clk, rst_n_i => rst_s,
      start_i => a_clr_start, color_i => a_clr_color, depth_i => a_clr_depth,
      busy_o => open, done_o => a_clr_done,
      fb_we_o => ce_fb_we, fb_waddr_o => ce_fb_addr, fb_wdata_o => ce_fb_data,
      mem_ready_i => mem_ready,
      mem_req_valid_o => ce_req_v, mem_req_ready_i => readys(MEM_CLIENT_CLEAR),
      mem_req_we_o => ce_req_we, mem_req_addr_o => ce_req_addr,
      mem_req_wdata_o => ce_req_wdata
    );
  reqs(MEM_CLIENT_CLEAR) <= (valid => ce_req_v, we => ce_req_we, addr => ce_req_addr,
                             wdata => to_mem_data(ce_req_wdata));

  u_mux : entity work.mem_mux
    port map (reqs_i => reqs, readys_o => readys, req_o => mem_req, req_ready_i => mem_req_ready);

  u_mem : entity work.mem_ctrl_bram
    generic map (DEPTH_W => DEPTH_W)
    port map (clk_i => clk, rst_n_i => rst_s,
              req => mem_req, req_ready => mem_req_ready, rsp => mem_rsp, mem_ready => mem_ready);

  -- framebuffer write port: clear engine first, then draw_pipeline (they never overlap:
  -- Block A starts the stub only after clr_done)
  fb_we    <= ce_fb_we or dp_fb_we;
  fb_waddr <= ce_fb_addr when ce_fb_we = '1' else dp_fb_addr;
  fb_wdata <= ce_fb_data when ce_fb_we = '1' else dp_fb_data;

  bank0_we <= fb_we and front_bank and rst_s;
  bank1_we <= fb_we and not front_bank and rst_s;

  u_fb0 : entity work.framebuffer
    port map (clk_i => clk, wr_en_i => bank0_we, wr_addr_i => fb_waddr, wr_data_i => fb_wdata,
              rd_addr_i => scan_addr, rd_data_o => bank0_data);

  u_fb1 : entity work.framebuffer
    port map (clk_i => clk, wr_en_i => bank1_we, wr_addr_i => fb_waddr, wr_data_i => fb_wdata,
              rd_addr_i => scan_addr, rd_data_o => bank1_data);

  scan_data <= (others => '0') when front_valid = '0' else
               bank0_data when front_bank = '0' else bank1_data;

  u_vga : entity work.vga_scanout
    generic map (UPSCALE => UPSCALE)
    port map (clk_i => clk, rst_n_i => rst_s, pix_en_i => pix_en,
              fb_raddr_o => scan_addr, fb_rdata_i => scan_data,
              vga_r_o => vga_r, vga_g_o => vga_g, vga_b_o => vga_b,
              vga_hs_n_o => vga_hs_n, vga_vs_n_o => vga_vs_n,
              vblank_start_o => vblank_start);

  start_accept <= start_i and rst_s and not (a_busy or a_done or swap_pending or a_err or b_err);
  process (clk)
  begin
    if rising_edge(clk) then
      frame_committed <= '0';
      if rst_s = '0' then
        front_bank   <= '0';
        front_valid  <= '0';
        swap_pending <= '0';
        frame_done_r <= '0';
      elsif vblank_start = '1' and (swap_pending = '1' or a_done = '1') then
        front_bank   <= not front_bank;
        frame_committed <= '1';
        front_valid  <= '1';
        swap_pending <= '0';
        frame_done_r <= '1';
      elsif a_done = '1' then
        swap_pending <= '1';
      elsif start_accept = '1' then
        frame_done_r <= '0';
      end if;
    end if;
  end process;

  done_pulse_o <= frame_committed;
  busy_o       <= a_busy or a_done or swap_pending;
  frame_done_o <= frame_done_r;
  error_o          <= a_err;
  vblank_start_o   <= vblank_start;
  swap_pending_o   <= swap_pending or a_done;

  -- synthesis translate_off
  checks : process (clk)
  begin
    if rising_edge(clk) then
      assert not (mem_req.valid = '1' and mem_ready = '0')
        report "gpu_top: request raised before mem_ready" severity failure;
      assert not ((swap_pending = '1' or a_done = '1') and fb_we = '1')
        report "gpu_top: write after render completion" severity failure;
      assert not (ce_fb_we = '1' and dp_fb_we = '1')
        report "gpu_top: clear engine and draw_pipeline both write the framebuffer" severity failure;
    end if;
  end process;
  -- synthesis translate_on
end architecture rtl;
