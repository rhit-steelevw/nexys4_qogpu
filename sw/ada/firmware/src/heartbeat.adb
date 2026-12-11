with Heartbeat_Config;
with Interfaces; use Interfaces;
with Neorv32_GPIO;
procedure Heartbeat is
   -- Exported markers allow simulation/debugger checks of startup and Ada entry.
   Boot_Marker : Unsigned_32 := 16#1357_9BDF#
     with Volatile, Export, Convention => C, External_Name => "boot_marker";
   Iterations : Unsigned_32 := 0
     with Volatile, Export, Convention => C, External_Name => "heartbeat_iterations";
   Delay_Count : Unsigned_32 := 0 with Volatile;
   LED : Unsigned_32 := 0;
begin
   if Boot_Marker /= 16#1357_9BDF# or else Iterations /= 0 then
      loop
         null;
      end loop;
   end if;
   Boot_Marker := 16#ADA0_0001#;
   loop
      LED := LED xor 1;
      Neorv32_GPIO.Port_Out := LED;
      Iterations := Iterations + 1;
      -- Deliberate busy wait for initial bring-up, not a calibrated timer.
      Delay_Count := 0;
      while Delay_Count < Heartbeat_Config.Delay_Limit loop
         Delay_Count := Delay_Count + 1;
      end loop;
   end loop;
end Heartbeat;
