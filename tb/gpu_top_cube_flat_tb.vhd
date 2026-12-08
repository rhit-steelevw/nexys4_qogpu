-- gpu_top_cube_tb with E5_MODE = "FLAT" (fallback bitstream).
entity gpu_top_cube_flat_tb is
end entity;

architecture sim of gpu_top_cube_flat_tb is
begin
  inner : entity work.gpu_top_cube_tb
    generic map (E5_MODE   => "FLAT",
                 DUMP_FILE => "gpu_top_cube_flat.hex",
                 TB_NAME   => "gpu_top_cube_flat_tb");
end architecture;
