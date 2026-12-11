-- texture_unit.vhd : E5, per-fragment colour between E4 (depth_test) and E6
-- (writeback). Plan: docs/memos/e5_texturing_plan.md.
--
-- MODE (elaboration-time, like gpu_top's SCENE):
--   "PASS"    colour = tag byte (RGB332 from scene_stub). The old E5 slot.
--   "FLAT"    colour = FLAT_PALETTE(tag): one colour per texture ID. Demo fallback.
--   "TEXTURE" colour = texel at (uv_to_texel(u), uv_to_texel(v)) of texture
--             tag, read from the asset ROM's second port.
-- SHADE = true then applies depth_cue (rule 17) to whatever colour was chosen.
--
-- The tag byte is the 8-bit per-triangle field that already rides from C to E4
-- (tri_t.color, scan_t.color, frag_color). E5 is the only block that interprets
-- it: RGB332 in PASS, texture ID (1..6, zero-extended) in FLAT and TEXTURE.
--
-- One fragment in flight, like E4:
--   IDLE --accept--> OUTPUT                      (PASS, FLAT, or a kill marker)
--        --accept--> SCALE -> ADDR -> FETCH -> CAPTURE -> OUTPUT  (TEXTURE, covered)
--   accept : pu, pv <= c44 * N                    (rule 19, first half)
--   SCALE  : tu, tv <= min(floor(p / 240), N - 1) (rule 19, second half; reciprocal
--            multiply, see texture_pkg; a single-cycle "/ 240" failed timing)
--   ADDR   : p = N*tv + tu; addr <= texel_word(...); lane <= p mod 4  (rule 15)
--            (texture-size plan: the second multiply gets its own cycle)
--   FETCH  : tex_addr_o is registered; the ROM samples it on this edge
--   CAPTURE: tex_data_i holds the word; pick the byte lane
-- Markers (kill/eot/eof) pass through in order and never fetch, so H1-H4
-- (memory_interface.md) are unchanged: E5 adds latency, never reordering.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.qogpu_pkg.all;
use work.raster_pkg.all;
use work.shade_pkg.all;
use work.texture_pkg.all;

entity texture_unit is
  generic (
    DEPTH_W : positive := 8;
    MODE    : string   := "PASS";    -- "PASS" | "FLAT" | "TEXTURE"
    SHADE   : boolean  := false
  );
  port (
    clk_i   : in  std_logic;
    rst_n_i : in  std_logic;
    -- from E4 (depth_test pass_*)
    in_valid_i : in  std_logic;
    in_ready_o : out std_logic;
    in_x_i     : in  unsigned(8 downto 0);
    in_y_i     : in  unsigned(7 downto 0);
    in_z_i     : in  unsigned(DEPTH_W - 1 downto 0);
    in_u_i     : in  uv44_t;
    in_v_i     : in  uv44_t;
    in_kill_i, in_eot_i, in_eof_i : in std_logic;
    in_tag_i   : in  pixel_t;
    -- texel read: asset_memory port B (1-cycle synchronous ROM)
    tex_addr_o     : out rom_addr_t;
    tex_data_i     : in  std_logic_vector(31 downto 0);
    -- texture-size plan: from Block B, stable for the frame (rule 21)
    tex_size_i      : in  tex_size_t;     -- N, 1..256
    tex_stride_i    : in  rom_addr_t;     -- S = ceil(N*N/4)
    tex_data_base_i : in  rom_addr_t;     -- TEXTURE_BASE + 1
    -- to E6 (writeback pass_*)
    out_valid_o : out std_logic;
    out_ready_i : in  std_logic;
    out_x_o     : out unsigned(8 downto 0);
    out_y_o     : out unsigned(7 downto 0);
    out_z_o     : out unsigned(DEPTH_W - 1 downto 0);
    out_kill_o, out_eot_o, out_eof_o : out std_logic;
    out_color_o : out pixel_t
  );
end entity;

architecture rtl of texture_unit is
  type state_t is (IDLE, SCALE, ADDR, FETCH, CAPTURE, OUTPUT);
  signal state : state_t := IDLE;

  signal x_r    : unsigned(8 downto 0);
  signal y_r    : unsigned(7 downto 0);
  signal z_r    : unsigned(DEPTH_W - 1 downto 0);
  signal kill_r, eot_r, eof_r : std_logic;
  signal pu_r, pv_r : uv_prod_t;          -- c44 * N, registered before the divide
  signal tu_r, tv_r : texel_coord_t;
  signal tid_r  : tex_id_t;
  signal lane_r : lane_t;                 -- needed again in CAPTURE
  signal addr_r : rom_addr_t := (others => '0');
  signal color_r : pixel_t;

  function finish(c : pixel_t; z : unsigned) return pixel_t is
  begin
    if SHADE then
      return depth_cue(c, z);
    end if;
    return c;
  end function;
begin
  assert MODE = "PASS" or MODE = "FLAT" or MODE = "TEXTURE"
    report "texture_unit: MODE must be PASS, FLAT or TEXTURE" severity failure;

  in_ready_o  <= '1' when state = IDLE else '0';
  out_valid_o <= '1' when state = OUTPUT else '0';
  out_x_o <= x_r;  out_y_o <= y_r;  out_z_o <= z_r;
  out_kill_o <= kill_r;  out_eot_o <= eot_r;  out_eof_o <= eof_r;
  out_color_o <= color_r;
  tex_addr_o  <= addr_r;

  process (clk_i)
    variable tid : tex_id_t;
    variable p   : texel_index_t;
  begin
    if rising_edge(clk_i) then
      if rst_n_i = '0' then
        state <= IDLE;
        kill_r <= '0'; eot_r <= '0'; eof_r <= '0';
        color_r <= (others => '0');
      else
        case state is
          when IDLE =>
            if in_valid_i = '1' then
              x_r <= in_x_i;  y_r <= in_y_i;  z_r <= in_z_i;
              kill_r <= in_kill_i;  eot_r <= in_eot_i;  eof_r <= in_eof_i;
              tid := unsigned(in_tag_i(TEX_ID_W - 1 downto 0));
              if in_kill_i = '1' or MODE = "PASS" then
                color_r <= finish(in_tag_i, in_z_i);   -- marker colour is unused
                state   <= OUTPUT;
              elsif MODE = "FLAT" then
                if tid = 0 or tid = 7 then
                  color_r <= FLAT_PALETTE(to_integer(tid));     -- debug magenta, unshaded
                else
                  color_r <= finish(FLAT_PALETTE(to_integer(tid)), in_z_i);
                end if;
                state   <= OUTPUT;
              else                                      -- TEXTURE
                -- synthesis translate_off
                assert tex_data_base_i >= 148 and tex_size_i /= 0
                  report "texture_unit: texture header not set" severity failure;
                assert tid >= 1 and tid <= 6
                  report "texture_unit: tag is not a texture ID 1..6" severity failure;
                -- synthesis translate_on
                if unsigned(in_tag_i) < 1 or unsigned(in_tag_i) > 6 then
                  color_r <= FLAT_PALETTE(0);
                  state   <= OUTPUT;
                else
                  pu_r   <= uv_scale(in_u_i, tex_size_i);
                  pv_r   <= uv_scale(in_v_i, tex_size_i);
                  tid_r  <= tid;
                  state  <= SCALE;
                end if;
              end if;
            end if;

          when SCALE =>
            tu_r  <= uv_div240(pu_r, tex_size_i);
            tv_r  <= uv_div240(pv_r, tex_size_i);
            state <= ADDR;

          when ADDR =>
            p := texel_index(tex_size_i, tu_r, tv_r);
            addr_r <= texel_word(tex_data_base_i, tex_stride_i, tid_r, p);
            lane_r <= texel_lane(p);
            state <= FETCH;

          when FETCH =>
            state <= CAPTURE;                 -- ROM registers rom(addr_r) on this edge

          when CAPTURE =>
            color_r <= finish(texel_byte(tex_data_i, lane_r), z_r);
            state   <= OUTPUT;

          when OUTPUT =>
            if out_ready_i = '1' then
              state <= IDLE;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
