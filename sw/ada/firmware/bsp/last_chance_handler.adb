with Neorv32_GPIO;
procedure Last_Chance_Handler (Message : System.Address; Line : Integer) is
   pragma Unreferenced (Message, Line);
begin
   -- No UART/host exit exists in this bare-metal build.
   Neorv32_GPIO.Port_Out := 0;
   loop null; end loop;
end Last_Chance_Handler;
