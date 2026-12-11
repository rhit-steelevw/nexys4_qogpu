with Ada.Text_IO;
with Ada.Numerics;
with Ada.Numerics.Long_Elementary_Functions;
with Interfaces; use Interfaces;
with Rotation_Table;
procedure Rotation_Table_Check is
   package Math renames Ada.Numerics.Long_Elementary_Functions;
   Radians : Long_Float;
begin
   for A in 0 .. 719 loop
      Radians := Long_Float (A) * Ada.Numerics.Pi / 180.0;
      pragma Assert (Rotation_Table.Sine (A) =
        Integer_32 (Math.Sin (Radians) * 65536.0));
      pragma Assert (Rotation_Table.Cosine (A) =
        Integer_32 (Math.Cos (Radians) * 65536.0));
   end loop;
   Ada.Text_IO.Put_Line ("rotation_table_check: ALL TESTS PASSED (720 angles)");
end Rotation_Table_Check;
