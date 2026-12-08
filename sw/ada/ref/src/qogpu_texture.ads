--  Qogpu_Texture: E5 texture rules of the numeric contract (15, 18, 19, 20),
--  on raw integers, mirroring rtl/texture_pkg.vhd and the UV half of
--  rtl/depth_interp.vhd. Plan: docs/memos/e5_texturing_plan.md.

with Qogpu_Fixed;  use Qogpu_Fixed;
with Qogpu_Raster; use Qogpu_Raster;

package Qogpu_Texture with SPARK_Mode is

   subtype UV_Raw  is Natural range 0 .. 15;    --  vertex corner coordinate (words 3/4)
   subtype UV44    is Natural range 0 .. 240;   --  E3 output, 4.4 fixed point
   subtype Texel   is Natural range 0 .. 15;
   subtype Tex_Id  is Positive range 1 .. 6;
   subtype Word_Addr is Natural range 0 .. 1023;
   subtype RGB332  is Natural range 0 .. 255;

   type UV_Corners is array (Index) of UV_Raw;  --  vertex 0, 1, 2 as in Setup_T.V

   --  Rule 18: u44 = (16 * num) div area2, num = E0 u2 + E1 u0 + E2 u1.
   --  Floor (not round-half-up as rule 10): texel selection is a floor anyway.
   function Interp_UV (S : Setup_T; C : UV_Corners; Px : Px_X; Py : Px_Y) return UV44
     with Pre => Covered (S, Px, Py);

   --  Rule 19: rescale the 0 .. 15 corner range onto 16 texels, then clamp.
   function To_Texel (C : UV44) return Texel;

   --  Rule 15: word address and byte lane in the asset ROM.
   function Texture_Base (Face_Count : Positive) return Word_Addr
     with Pre => Face_Count <= 165;
   function Texel_Word (Base : Word_Addr; T : Tex_Id; Tu, Tv : Texel) return Word_Addr
     with Pre => Base + 64 * T <= 1023;
   function Texel_Byte (Word : Wide; Tu : Texel) return RGB332
     with Pre => Word in 0 .. 2 ** 32 - 1;

end Qogpu_Texture;
