with Heartbeat_Config;
with Last_Chance_Handler;
-- Continuous CPU-controlled X/Y rotation; Z remains identity.
with Interfaces; use Interfaces;
with Ada.Unchecked_Conversion;
with System;
with Neorv32_GPIO;
with Rotation_Table;
procedure Xbus_Smoke is
   Control : Unsigned_32 with Import, Volatile_Full_Access,
     Address => System'To_Address (16#F000_0000#);
   Status : Unsigned_32 with Import, Volatile_Full_Access,
     Address => System'To_Address (16#F000_0004#);
   type Coeff_Array is array (0 .. 5) of Unsigned_32
     with Component_Size => 32, Volatile_Components;
   Rotation : Coeff_Array with Import,
     Address => System'To_Address (16#F000_0008#);
   function Bits is new Ada.Unchecked_Conversion (Integer_32, Unsigned_32);
   procedure Fence with Import, Convention => Intrinsic,
     External_Name => "__sync_synchronize";
   X_Angle : Natural range 0 .. 359 := 15;
   Y_Angle : Natural range 0 .. 359 := 15;
   Finished : Boolean;
   Activity : Unsigned_32 := 0;
   -- Increase this count to slow animation further; busy-wait, not a timer.
   Inter_Frame_Delay_Iterations : constant Unsigned_32 :=
     Heartbeat_Config.Frame_Delay_Iterations;
   Delay_Count : Unsigned_32 := 0 with Volatile;
begin
   Neorv32_GPIO.Port_Out := 0;
   loop
      Rotation (0) := Bits (Rotation_Table.Cosine (X_Angle));
      Rotation (1) := Bits (Rotation_Table.Sine (X_Angle));
      Rotation (2) := Bits (Rotation_Table.Cosine (Y_Angle));
      Rotation (3) := Bits (Rotation_Table.Sine (Y_Angle));
      Rotation (4) := 65536;
      Rotation (5) := 0;
      Fence;
      Control := 1;
      Finished := False;
      for Poll in 1 .. 1_000_000 loop
         if (Status and 4) /= 0 then
            Neorv32_GPIO.Port_Out := 0;
            loop null; end loop;
         end if;
         if (Status and 2) /= 0 then Finished := True; exit; end if;
      end loop;
      if not Finished then
         Neorv32_GPIO.Port_Out := 0;
         loop null; end loop;
      end if;
      Activity := Activity xor 1;
      Neorv32_GPIO.Port_Out := Activity;
      -- Leave the completed frame displayed before requesting another.
      Delay_Count := 0;
      while Delay_Count < Inter_Frame_Delay_Iterations loop
         Delay_Count := Delay_Count + 1;
      end loop;
      -- Advance only after the previous frame finishes. Wrap at one revolution.
      X_Angle := (X_Angle + 1) mod 360;
      Y_Angle := (Y_Angle + 2) mod 360;
   end loop;
end Xbus_Smoke;
