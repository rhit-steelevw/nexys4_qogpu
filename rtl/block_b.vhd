-- Block B: read face count from header word 1023, then fetch every face 1..N.
-- Each face is assembled before presentation to C. A transfer occurs on
-- an edge with triangle_valid_o and triangle_ready_i both high.
--
-- E5 plan (docs/memos/e5_texturing_plan.md): B also fetches words 3..5 of each
-- vertex record (Xt, Yt, TextureID) and exports the frame's texture base.
-- FACE_MASK is removed: the header count alone decides which faces are drawn.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity triangle_fetch is
  generic (
    -- Texture-size plan: asset ROM depth is 2**ASSET_ADDR_W words; the model
    -- header moves with it to the last word. 10 = today's 1024-word ROM.
    ASSET_ADDR_W : positive := 10
  );
  port (
    clk_i  : in std_logic;
    rstn_i : in std_logic; -- Synchronous active-low shared pipeline reset.

    frame_start_valid_i : in std_logic;
    frame_start_ready_o : out std_logic;

    mem_addr_o : out unsigned(ASSET_ADDR_W - 1 downto 0);
    mem_data_i : in std_logic_vector(31 downto 0);

    triangle_valid_o : out std_logic;
    triangle_ready_i : in std_logic;
    triangle_last_o  : out std_logic;
    err_o            : out std_logic;

    vertex_a_id_o : out unsigned(31 downto 0);
    vertex_a_x_o  : out signed(31 downto 0);
    vertex_a_y_o  : out signed(31 downto 0);
    vertex_a_z_o  : out signed(31 downto 0);
    vertex_b_id_o : out unsigned(31 downto 0);
    vertex_b_x_o  : out signed(31 downto 0);
    vertex_b_y_o  : out signed(31 downto 0);
    vertex_b_z_o  : out signed(31 downto 0);
    vertex_c_id_o : out unsigned(31 downto 0);
    vertex_c_x_o  : out signed(31 downto 0);
    vertex_c_y_o  : out signed(31 downto 0);
    vertex_c_z_o  : out signed(31 downto 0);

    -- E5 attributes (new). Held with the triangle payload, like XYZ.
    -- U/V are the raw texel-corner values 0..15 from words 3/4 of each record.
    vertex_a_u_o, vertex_a_v_o : out unsigned(3 downto 0);
    vertex_b_u_o, vertex_b_v_o : out unsigned(3 downto 0);
    vertex_c_u_o, vertex_c_v_o : out unsigned(3 downto 0);
    -- TextureID 1..6 of vertex A (word 5). One ID per triangle.
    tex_id_o       : out unsigned(2 downto 0);
    -- TEXTURE_BASE = 144 + 3*N for this frame's header count N. Latched at
    -- HEADER_CAPTURE; stable for the whole frame because A only starts the next
    -- frame after frame_done (all of this frame's fragments have left E5).
    texture_base_o : out unsigned(ASSET_ADDR_W - 1 downto 0);   -- = TEXTURE_BASE (the header word)
    -- Texture-size plan (rule 21): read from the texture header word at
    -- TEXTURE_BASE once per frame, validated, stable for the frame.
    tex_size_o      : out unsigned(8 downto 0);                  -- N, 1..256 (N x N texels)
    tex_stride_o    : out unsigned(ASSET_ADDR_W - 1 downto 0);   -- S = ceil(N*N / 4) words per texture
    tex_data_base_o : out unsigned(ASSET_ADDR_W - 1 downto 0)    -- TEXTURE_BASE + 1
  );
end entity triangle_fetch;

architecture rtl of triangle_fetch is
  constant VERTEX_COUNT     : positive := 24;
  constant FACE_BASE        : natural := 144;
  constant HEADER_ADDR      : natural := 2 ** ASSET_ADDR_W - 1;
  -- Loose bound for the face-count check: smallest texture region (N = 1:
  -- header word + 6 one-word textures). The exact capacity check needs N, so
  -- it happens after the texture header is read (TEXHDR_CAPTURE).
  constant MIN_TEXTURE_WORDS : natural := 1 + 6 * 1;
  constant MAX_FACES        : positive := (HEADER_ADDR-FACE_BASE-MIN_TEXTURE_WORDS)/3;
  constant WORDS_PER_FACE   : positive := 3;
  constant WORDS_PER_VERTEX : positive := 6;

  type state_t is (IDLE, HEADER_WAIT, HEADER_CAPTURE,
                  TEXHDR_ISSUE, TEXHDR_WAIT, TEXHDR_CAPTURE,     -- rule 21
                  TEXHDR_STRIDE, TEXHDR_CAPACITY, TEXHDR_CHECK,                   -- rule 21, timing split
                  ID_ISSUE, ID_WAIT, ID_CAPTURE,
                  COORD_ISSUE, COORD_WAIT, COORD_CAPTURE,
                  PRESENT_TRIANGLE, FAULT);
  signal state : state_t;
  signal face_id     : natural range 1 to MAX_FACES;
  signal model_face_count : natural range 1 to MAX_FACES;
  signal vertex_slot : natural range 0 to 2;
  signal axis        : natural range 0 to 5;   -- X, Y, Z, Xt, Yt, TextureID
  signal mem_addr_r   : unsigned(ASSET_ADDR_W - 1 downto 0);
  signal vertex_base_r : unsigned(ASSET_ADDR_W - 1 downto 0);
  signal error_r      : std_logic;

  -- These arrays are the A/B/C ID registers and nine XYZ registers.
  type ids_t is array (0 to 2) of unsigned(31 downto 0);
  type coords_t is array (0 to 2, 0 to 2) of signed(31 downto 0);
  signal vertex_ids : ids_t;
  signal coordinates : coords_t;

  type uv_t is array (0 to 2) of unsigned(3 downto 0);
  signal u_r, v_r       : uv_t;
  signal tex_id_r       : unsigned(2 downto 0);
  signal texture_base_r : unsigned(ASSET_ADDR_W - 1 downto 0);
  signal tex_size_r     : unsigned(8 downto 0) := to_unsigned(16, 9);
  signal tex_stride_r   : unsigned(ASSET_ADDR_W - 1 downto 0) := to_unsigned(64, ASSET_ADDR_W);
  -- Texture header decode split across cycles for timing; committed to
  -- tex_size_r / tex_stride_r only after the capacity check passes.
  signal hdr_n_r : unsigned(8 downto 0);        -- N, 1..256
  -- Capacity arithmetic must retain the overflow above the asset address width.
  constant CAPACITY_W : positive := 18; -- supports ASSET_ADDR_W 10..17
  signal hdr_words_r, hdr_available_r : unsigned(CAPACITY_W - 1 downto 0);
  signal hdr_s_r : unsigned(14 downto 0);       -- S = ceil(N*N/4), <= 16,384
begin
  mem_addr_o <= mem_addr_r;
  frame_start_ready_o <= '1' when state = IDLE else '0';
  triangle_valid_o <= '1' when state = PRESENT_TRIANGLE else '0';
  triangle_last_o <= '1' when state = PRESENT_TRIANGLE
                              and face_id = model_face_count else '0';
  err_o <= error_r;

  vertex_a_id_o <= vertex_ids(0);
  vertex_a_x_o <= coordinates(0, 0);
  vertex_a_y_o <= coordinates(0, 1);
  vertex_a_z_o <= coordinates(0, 2);
  vertex_b_id_o <= vertex_ids(1);
  vertex_b_x_o <= coordinates(1, 0);
  vertex_b_y_o <= coordinates(1, 1);
  vertex_b_z_o <= coordinates(1, 2);
  vertex_c_id_o <= vertex_ids(2);
  vertex_c_x_o <= coordinates(2, 0);
  vertex_c_y_o <= coordinates(2, 1);
  vertex_c_z_o <= coordinates(2, 2);

  vertex_a_u_o <= u_r(0);  vertex_a_v_o <= v_r(0);
  vertex_b_u_o <= u_r(1);  vertex_b_v_o <= v_r(1);
  vertex_c_u_o <= u_r(2);  vertex_c_v_o <= v_r(2);
  tex_id_o       <= tex_id_r;
  texture_base_o <= texture_base_r;
  tex_size_o      <= tex_size_r;
  tex_stride_o    <= tex_stride_r;
  tex_data_base_o <= texture_base_r + 1;

  process (clk_i)
    variable vid : unsigned(31 downto 0);
    variable count : natural;
    variable n_i, s_i : natural;
  begin
    if rising_edge(clk_i) then
      if rstn_i = '0' then
        state <= IDLE;
        face_id <= 1;
        model_face_count <= 1;
        u_r <= (others => (others => '0'));
        v_r <= (others => (others => '0'));
        tex_id_r <= (others => '0');
        texture_base_r <= (others => '0');
        vertex_slot <= 0;
        axis <= 0;
        mem_addr_r <= (others => '0');
        vertex_base_r <= (others => '0');
        error_r <= '0';
        vertex_ids <= (others => (others => '0'));
        coordinates <= (others => (others => (others => '0')));
      else
        case state is
          when IDLE =>
            if frame_start_valid_i = '1' then
              mem_addr_r <= to_unsigned(HEADER_ADDR, mem_addr_r'length);
              vertex_slot <= 0;
              axis <= 0;
              state <= HEADER_WAIT;
            end if;

          when HEADER_WAIT =>
            state <= HEADER_CAPTURE;

          when HEADER_CAPTURE =>
            -- Check all 32 bits before integer conversion or narrowing.
            if unsigned(mem_data_i) >= to_unsigned(1, 32) and
               unsigned(mem_data_i) <= to_unsigned(MAX_FACES, 32) then
              count := to_integer(unsigned(mem_data_i));
              model_face_count <= count;
              face_id <= 1;
              texture_base_r <= to_unsigned(FACE_BASE + WORDS_PER_FACE * count, ASSET_ADDR_W);
              state <= TEXHDR_ISSUE;
            else
              -- Empty models are rejected: A has no empty-frame completion port.
              error_r <= '1';
              state <= FAULT;
            end if;

          when TEXHDR_ISSUE =>
            mem_addr_r <= texture_base_r;
            state <= TEXHDR_WAIT;

          when TEXHDR_WAIT =>
            state <= TEXHDR_CAPTURE;

          when TEXHDR_CAPTURE =>
            -- rule 21: bits 31..8 must be 0; bits 7..0 = N, with 0 meaning 256
            if unsigned(mem_data_i(31 downto 8)) /= 0 then
              error_r <= '1';
              state <= FAULT;
            else
              if unsigned(mem_data_i(7 downto 0)) = 0 then
                hdr_n_r <= to_unsigned(256, hdr_n_r'length);
              else
                hdr_n_r <= resize(unsigned(mem_data_i(7 downto 0)), hdr_n_r'length);
              end if;
              state <= TEXHDR_STRIDE;
            end if;

          when TEXHDR_STRIDE =>
            n_i := to_integer(hdr_n_r);
            s_i := (n_i * n_i + 3) / 4;
            hdr_s_r <= to_unsigned(s_i, hdr_s_r'length);
            state <= TEXHDR_CAPACITY;

          when TEXHDR_CAPACITY =>
            -- Six texture slots, with a separately registered available size.
            -- Bounded unsigned arithmetic avoids the former 32-bit carry chain.
            hdr_words_r <= shift_left(resize(hdr_s_r, CAPACITY_W), 2)
                         + shift_left(resize(hdr_s_r, CAPACITY_W), 1);
            hdr_available_r <= to_unsigned(HEADER_ADDR - 1, CAPACITY_W)
                             - resize(texture_base_r, CAPACITY_W);
            state <= TEXHDR_CHECK;

          when TEXHDR_CHECK =>
            s_i := to_integer(hdr_s_r);
            if hdr_words_r <= hdr_available_r then
              tex_size_r   <= hdr_n_r;
              tex_stride_r <= to_unsigned(s_i, tex_stride_r'length);
              state <= ID_ISSUE;
            else
              error_r <= '1';
              state <= FAULT;
            end if;

          when ID_ISSUE =>
            mem_addr_r <= to_unsigned(
              FACE_BASE + WORDS_PER_FACE * (face_id - 1) + vertex_slot,
              mem_addr_r'length);
            state <= ID_WAIT;

          when ID_WAIT =>
            -- ROM samples the newly registered address on this edge.
            -- Its new output is captured by B on the following edge.
            state <= ID_CAPTURE;

          when ID_CAPTURE =>
            vid := unsigned(mem_data_i);
            -- Validate all 32 bits before conversion or address arithmetic.
            if vid >= to_unsigned(1, vid'length)
                and vid <= to_unsigned(VERTEX_COUNT, vid'length) then
              vertex_ids(vertex_slot) <= vid;
              vertex_base_r <= to_unsigned(
                WORDS_PER_VERTEX * (to_integer(vid) - 1),
                vertex_base_r'length);
              axis <= 0;
              state <= COORD_ISSUE;
            else
              error_r <= '1';
              state <= FAULT;
            end if;

          when COORD_ISSUE =>
            mem_addr_r <= vertex_base_r + to_unsigned(axis, mem_addr_r'length);
            state <= COORD_WAIT;

          when COORD_WAIT =>
            state <= COORD_CAPTURE;

          when COORD_CAPTURE =>
            if axis < 5 then
              axis <= axis + 1;
              state <= COORD_ISSUE;
            elsif vertex_slot < 2 then
              vertex_slot <= vertex_slot + 1;
              state <= ID_ISSUE;
            else
              state <= PRESENT_TRIANGLE;
            end if;

            case axis is
              when 0 to 2 =>
                coordinates(vertex_slot, axis) <= signed(mem_data_i);
              when 3 | 4 =>
                if unsigned(mem_data_i) > 15 then
                  error_r <= '1';
                  state <= FAULT;
                elsif axis = 3 then
                  u_r(vertex_slot) <= unsigned(mem_data_i(3 downto 0));
                else
                  v_r(vertex_slot) <= unsigned(mem_data_i(3 downto 0));
                end if;
              when 5 =>
                if unsigned(mem_data_i) < 1 or unsigned(mem_data_i) > 6 then
                  error_r <= '1';
                  state <= FAULT;
                elsif vertex_slot = 0 then
                  tex_id_r <= unsigned(mem_data_i(2 downto 0));
                else
                  -- synthesis translate_off
                  assert unsigned(mem_data_i(2 downto 0)) = tex_id_r
                    report "triangle_fetch: texture ID differs across a face" severity error;
                  -- synthesis translate_on
                end if;
            end case;

          when PRESENT_TRIANGLE =>
            -- Hold the entire payload, including last, until C accepts it.
            if triangle_ready_i = '1' then
              if face_id = model_face_count then
                state <= IDLE;
              else
                face_id <= face_id + 1;
                vertex_slot <= 0;
                axis <= 0;
                state <= ID_ISSUE;
              end if;
            end if;

          when FAULT =>
            -- A latches err_o; restart requires shared pipeline reset.
            null;
        end case;
      end if;
    end if;
  end process;
end architecture rtl;
