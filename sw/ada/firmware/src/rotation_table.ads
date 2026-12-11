-- Q16.16 sine samples at integer degrees; generated as round(65536*sin(a)).
-- Quarter-wave table avoids floating-point runtime and accumulated rotation drift.
with Interfaces;
package Rotation_Table is
   function Sine (Degrees : Natural) return Interfaces.Integer_32;
   function Cosine (Degrees : Natural) return Interfaces.Integer_32;
end Rotation_Table;
