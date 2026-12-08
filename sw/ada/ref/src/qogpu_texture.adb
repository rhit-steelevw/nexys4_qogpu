package body Qogpu_Texture with SPARK_Mode is

   function Interp_UV (S : Setup_T; C : UV_Corners; Px : Px_X; Py : Px_Y) return UV44 is
      Num : constant Wide :=
        Edge (S, 0, Px, Py) * Wide (C (2))
        + Edge (S, 1, Px, Py) * Wide (C (0))
        + Edge (S, 2, Px, Py) * Wide (C (1));
   begin
      return UV44 ((16 * Num) / S.Area2);
   end Interp_UV;

   function To_Texel (C : UV44) return Texel is
   begin
      return Natural'Min (C / 15, 15);
   end To_Texel;

   function Texture_Base (Face_Count : Positive) return Word_Addr is
     (144 + 3 * Face_Count);

   function Texel_Word (Base : Word_Addr; T : Tex_Id; Tu, Tv : Texel) return Word_Addr is
   begin
      return Base + 64 * (T - 1) + 4 * Tv + Tu / 4;
   end Texel_Word;

   function Texel_Byte (Word : Wide; Tu : Texel) return RGB332 is
   begin
      return RGB332 ((Word / 2 ** (8 * (Tu mod 4))) mod 256);
   end Texel_Byte;

end Qogpu_Texture;
