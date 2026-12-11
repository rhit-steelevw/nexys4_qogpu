with Interfaces;
with System;
package Neorv32_GPIO is
   -- NEORV32 v1.13.9 sw/lib/include/neorv32_gpio.h.
   Port_Out : Interfaces.Unsigned_32
     with Import, Volatile_Full_Access,
          Address => System'To_Address (16#FFFC_0004#);
end Neorv32_GPIO;
