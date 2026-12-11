package body Qogpu_Texture with SPARK_Mode is

   function Interp_UV (S : Setup_T; C : UV_Corners; Px : Px_X; Py : Px_Y) return UV44 is
      Num : constant Wide :=
        Edge (S, 0, Px, Py) * Wide (C (2))
        + Edge (S, 1, Px, Py) * Wide (C (0))
        + Edge (S, 2, Px, Py) * Wide (C (1));
   begin
      return UV44 ((16 * Num) / S.Area2);
   end Interp_UV;

   function To_Texel (C : UV44; N : Tex_Size) return Texel is
   begin
      return Natural'Min ((C * N) / 240, N - 1);
   end To_Texel;

   function Header_N (Header : Wide) return Tex_Size is
     (if Header = 0 then 256 else Natural (Header));

   function Texture_Base (Face_Count : Positive) return Word_Addr is
     (144 + 3 * Face_Count);

   function Texel_Index (N : Tex_Size; Tu, Tv : Texel) return Texel_Idx is
   begin
      return N * Tv + Tu;
   end Texel_Index;

   function Texel_Word (Data_Base : Word_Addr; N : Tex_Size; T : Tex_Id;
                        P : Texel_Idx) return Word_Addr is
   begin
      return Data_Base + Stride (N) * (T - 1) + P / 4;
   end Texel_Word;

   function Texel_Byte (Word : Wide; L : Lane) return RGB332 is
   begin
      return RGB332 ((Word / 2 ** (8 * L)) mod 256);
   end Texel_Byte;

end Qogpu_Texture;
