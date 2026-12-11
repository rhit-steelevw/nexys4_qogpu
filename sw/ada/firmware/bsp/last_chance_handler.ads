with System;
procedure Last_Chance_Handler (Message : System.Address; Line : Integer)
  with Export, Convention => C, External_Name => "__gnat_last_chance_handler",
       No_Return;
