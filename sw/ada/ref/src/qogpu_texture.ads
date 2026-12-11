--  Qogpu_Texture: E5 texture rules of the numeric contract (15, 18, 19, 20, 21),
--  on raw integers, mirroring rtl/texture_pkg.vhd and the UV half of
--  rtl/depth_interp.vhd. Plans: docs/memos/e5_texturing_plan.md,
--  docs/memos/scale2x_texsize_plan.md (variable texture size N).
--
--  Variable N (1 .. 256; header byte 0 means 256). Interp_UV (rule 18) is
--  unchanged: vertex UVs stay 0 .. 15.

with Qogpu_Fixed;  use Qogpu_Fixed;
with Qogpu_Raster; use Qogpu_Raster;

package Qogpu_Texture with SPARK_Mode is

   subtype UV_Raw    is Natural range 0 .. 15;     --  vertex UV, a fraction of the texture
   subtype UV44      is Natural range 0 .. 240;    --  E3 output, 4.4 fixed point
   subtype Tex_Size  is Positive range 1 .. 256;   --  N: textures are N x N (rule 21)
   subtype Texel     is Natural range 0 .. 255;    --  0 .. N - 1
   subtype Texel_Idx is Natural range 0 .. 256 * 256 - 1;
   subtype Tex_Id    is Positive range 1 .. 6;
   subtype Word_Addr is Natural range 0 .. 2 ** 17 - 1;
   subtype Lane      is Natural range 0 .. 3;
   subtype RGB332    is Natural range 0 .. 255;

   type UV_Corners is array (Index) of UV_Raw;     --  vertex 0, 1, 2 as in Setup_T.V

   --  Rule 18: u44 = (16 * num) div area2, num = E0 u2 + E1 u0 + E2 u1.
   function Interp_UV (S : Setup_T; C : UV_Corners; Px : Px_X; Py : Px_Y) return UV44
     with Pre => Covered (S, Px, Py);

   --  Rule 19: texel = min ((C * N) / 240, N - 1). N = 16 gives C / 15.
   function To_Texel (C : UV44; N : Tex_Size) return Texel
     with Post => To_Texel'Result < N;

   --  Rule 21: texture header word at TEXTURE_BASE = 144 + 3 * faces holds N
   --  (bits 7 .. 0, 0 meaning 256); data starts one word later; each texture
   --  takes ceil (N * N / 4) words.
   function Texture_Base (Face_Count : Positive) return Word_Addr
     with Pre => Face_Count <= 2 ** 14;
   function Stride (N : Tex_Size) return Positive is ((N * N + 3) / 4);

   --  Rule 15: p = N * tv + tu; word = data base + stride * (t - 1) + p / 4;
   --  lane = p mod 4, lane 0 = bits 7 .. 0.
   function Texel_Index (N : Tex_Size; Tu, Tv : Texel) return Texel_Idx
     with Pre => Tu < N and Tv < N;
   function Texel_Word (Data_Base : Word_Addr; N : Tex_Size; T : Tex_Id;
                        P : Texel_Idx) return Word_Addr
     with Pre => Data_Base + Stride (N) * T <= 2 ** 17 - 1;
   function Header_N (Header : Wide) return Tex_Size
     with Pre => Header in 0 .. 255;
   function Texel_Byte (Word : Wide; L : Lane) return RGB332
     with Pre => Word in 0 .. 2 ** 32 - 1;

end Qogpu_Texture;
