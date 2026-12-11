-- nexys_a7_top.vhd : Nexys A7-100T board wrapper around gpu_top (RQ-103)
--
-- Port names match Digilent's Nexys-A7-100T-Master.xdc so the XDC lines can be
-- copied as they are. Board policy lives here, not in gpu_top:
--   * CPU_RESETN (active low) -> gpu_top rst_n (gpu_top synchronizes it)
--   * BTNC: 2-flop sync, ~10 ms debounce, rising edge -> start pulse (redraw)
--   * auto-start: one start pulse ~1 ms after reset release
--   * RGB332 -> 4-4-4 by replicating top bits (7 -> 15, 3 -> 15, black stays 0)
--   * LED0..3 no longer show GPU status. The Ada crate (board_gpio.ads) owns
--   all 16 LEDs: LED = NEORV32 GPIO outputs 0..15. GPU status is read over XBUS.
-- NEW (RQ-40): NEORV32 v1.13.6 SoC beside gpu_top.
--   * UART0 on the USB-UART pins (19200 8N1 bootloader/console)
--   * GPIO: out 0..15 = LED, in 0..15 = SW, in 16..20 = BTNC/U/L/R/D (as board_gpio.ads)
--   * XBUS window 0x9000_0000: CTRL (W, bit0 = start) and STATUS (R), 100 MHz, no CDC
--   * IMEM 128 KiB / DMEM 64 KiB must equal light_tasking_neorv32_config.gpr sizes
-- Every NEW generic/port name marked (check) must be confirmed against the
-- v1.13.6 neorv32_top.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library neorv32;  

entity nexys_a7_top is
  generic (
    -- passed to gpu_top. build_bit.tcl sets INIT_FILE to the
    -- absolute path of rtl/data/cube_init.txt (synthesis does not run in rtl/).
    SCENE     : string := "CUBE";
    E5_MODE   : string := "TEXTURE";   -- "FLAT" builds the fallback bitstream
    -- stays "DOUBLE" until Scale2x passes on the board; make bit-scale2x builds it
    UPSCALE   : string := "DOUBLE";
    ASSET_ADDR_W : positive range 10 to 17 := 10;   -- ROM depth 2**W words
    INIT_FILE : string := "data/cube_init.txt"
  );
  port (
    CLK100MHZ  : in  std_logic;
    CPU_RESETN : in  std_logic;
    BTNC       : in  std_logic;
    BTNU         : in  std_logic;                        
    BTNL         : in  std_logic;                        
    BTNR         : in  std_logic;                        
    BTND         : in  std_logic;                        
    SW           : in  std_logic_vector(15 downto 0);
    UART_TXD_IN : in std_logic;
    UART_RXD_OUT : out std_logic;
    VGA_R      : out std_logic_vector(3 downto 0);
    VGA_G      : out std_logic_vector(3 downto 0);
    VGA_B      : out std_logic_vector(3 downto 0);
    VGA_HS     : out std_logic;
    VGA_VS     : out std_logic;
    LED        : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of nexys_a7_top is
  constant CLK_HZ        : natural := 100_000_000;
  constant DEBOUNCE_CLKS : natural := CLK_HZ / 100;    -- 10 ms
  constant AUTOSTART_CLKS: natural := CLK_HZ / 1000;   -- 1 ms

  signal r3, g3 : std_logic_vector(2 downto 0);
  signal b2     : std_logic_vector(1 downto 0);
  signal start  : std_logic := '0';
  signal start_cpu, start_all : std_logic := '0';
  signal busy, frame_done, err : std_logic;

  signal btn_meta, btn_sync, btn_stable, btn_prev : std_logic := '0';
  signal deb_cnt  : natural range 0 to DEBOUNCE_CLKS := 0;
  signal auto_cnt : natural range 0 to AUTOSTART_CLKS := 0;
  signal rst_meta, rst_sync : std_logic := '0';
  signal auto_done : std_logic := '0';

  -- NEORV32 side
  signal gpio_out, gpio_in : std_ulogic_vector(31 downto 0) := (others => '0');
  signal gpio_raw, gpio_s1, gpio_s2 : std_ulogic_vector(20 downto 0) := (others => '0');
  signal uart_tx_o : std_ulogic;  
  signal xbus_adr, xbus_dat_o : std_ulogic_vector(31 downto 0);
  signal xbus_dat_i : std_ulogic_vector(31 downto 0) := (others => '0');
  signal xbus_sel   : std_ulogic_vector(3 downto 0);
  signal xbus_tag   : std_ulogic_vector(2 downto 0);   
  signal xbus_we, xbus_stb, xbus_cyc : std_ulogic;
  signal xbus_ack, xbus_err : std_ulogic := '0';

begin
  start_all <= start or start_cpu;

  u_gpu : entity work.gpu_top
    generic map (SCENE => SCENE, E5_MODE => E5_MODE, UPSCALE => UPSCALE, INIT_FILE => INIT_FILE,
                 ASSET_ADDR_W => ASSET_ADDR_W)
    port map (
      clk => CLK100MHZ, rst_n => CPU_RESETN, start_i => start_all,
      vga_r => r3, vga_g => g3, vga_b => b2,
      vga_hs_n => VGA_HS, vga_vs_n => VGA_VS,     -- 640x480 syncs are active low
      busy_o => busy, frame_done_o => frame_done, error_o => err
    );

  -- RGB332 -> 4-4-4 (wiring only; gpu_top's RGB already leaves from registers)
  VGA_R <= r3 & r3(2);
  VGA_G <= g3 & g3(2);
  VGA_B <= b2 & b2;

  process (CLK100MHZ)
  begin
    if rising_edge(CLK100MHZ) then
      start <= '0';
      btn_meta <= BTNC;
      btn_sync <= btn_meta;

      if btn_sync = btn_stable then
        deb_cnt <= 0;
      elsif deb_cnt = DEBOUNCE_CLKS then
        btn_stable <= btn_sync;
        deb_cnt    <= 0;
      else
        deb_cnt <= deb_cnt + 1;
      end if;

      btn_prev <= btn_stable;
      if btn_stable = '1' and btn_prev = '0' then
        start <= '1';
      end if;

      rst_meta <= CPU_RESETN;
      rst_sync <= rst_meta;
      if rst_sync = '0' then
        auto_cnt  <= 0;
        auto_done <= '0';
      elsif auto_done = '0' then
        if auto_cnt = AUTOSTART_CLKS then
          start     <= '1';
          auto_done <= '1';
        else
          auto_cnt <= auto_cnt + 1;
        end if;
      end if;

    end if;
  end process;


  -- GPIO inputs, 2-flop sync (async board inputs).
  -- bits 0..15 = SW0..15, 16 = BTNC, 17 = BTNU, 18 = BTNL, 19 = BTNR, 20 = BTND
  process (CLK100MHZ)
  begin
    if rising_edge(CLK100MHZ) then
      gpio_raw <= std_ulogic_vector(BTND & BTNR & BTNL & BTNU & BTNC & SW);
      gpio_s1  <= gpio_raw;
      gpio_s2  <= gpio_s1;
    end if;
  end process;
  gpio_in(31 downto 21) <= (others => '0');
  gpio_in(20 downto 0)  <= gpio_s2;
  LED <= std_logic_vector(gpio_out(15 downto 0));
  UART_RXD_OUT <= std_logic(uart_tx_o);

  -- NEORV32 SoC (RQ-40)
  u_cpu : entity neorv32.neorv32_top
    generic map (
      CLOCK_FREQUENCY   => CLK_HZ,           -- must equal the real clock: sets the 19200 baud divider
      BOOT_MODE_SELECT  => 0,                -- UART bootloader in ROM
      -- ISA from light_tasking_neorv32 runtime.xml: rv32imac_zicsr_zifencei
      RISCV_ISA_C       => true,
      RISCV_ISA_M       => true,
      RISCV_ISA_Zaamo   => true,             -- (check) A = Zaamo + Zalrsc in v1.13.6
      RISCV_ISA_Zalrsc  => true,             -- (check)
      RISCV_ISA_Zicntr  => true,
      -- sizes must equal IMEM_Size / DMEM_Size in light_tasking_neorv32_config.gpr
      IMEM_EN           => true,
      IMEM_SIZE         => 128*1024,
      DMEM_EN           => true,
      DMEM_SIZE         => 64*1024,
      XBUS_EN           => true,
      XBUS_TIMEOUT      => 255,              -- stray access errors out instead of hanging
      IO_GPIO_NUM       => 21,               -- LEDs 0..15, SW 0..15, buttons 16..20
      IO_CLINT_EN       => true,             -- (check) machine timer for the Ravenscar runtime
      IO_UART0_EN       => true
      -- every other IO_*_EN stays off: the crate uses only UART0, GPIO and the timer
    )
    port map (
      clk_i       => CLK100MHZ,
      rstn_i      => rst_sync,
      gpio_o      => gpio_out,
      gpio_i      => gpio_in,
      uart0_txd_o => uart_tx_o,
      uart0_rxd_i => std_ulogic(UART_TXD_IN),
      xbus_adr_o  => xbus_adr,
      xbus_dat_o  => xbus_dat_o,
      xbus_tag_o  => xbus_tag,
      xbus_we_o   => xbus_we,
      xbus_sel_o  => xbus_sel,
      xbus_stb_o  => xbus_stb,
      xbus_cyc_o  => xbus_cyc,
      xbus_dat_i  => xbus_dat_i,
      xbus_ack_i  => xbus_ack,
      xbus_err_i  => xbus_err
    );

  -- XBUS window, same 100 MHz domain as gpu_top (no CDC).
  --   0x9000_0000 CTRL   (W: bit0 = start pulse)
  --   0x9000_0004 STATUS (R: bit0 busy, bit1 frame_done (sticky), bit2 error (sticky))
  --   rest of the 4 KiB, and anything outside it: xbus_err
  process (CLK100MHZ)
  begin
    if rising_edge(CLK100MHZ) then
      xbus_ack   <= '0';
      xbus_err   <= '0';
      start_cpu  <= '0';
      xbus_dat_i <= (others => '0');
      if xbus_cyc = '1' and xbus_stb = '1' and xbus_ack = '0' and xbus_err = '0' then
        if xbus_adr(31 downto 12) = x"90000" then
          case xbus_adr(11 downto 2) is
            when "0000000000" =>                          -- CTRL
              if xbus_we = '1' then
                start_cpu <= std_logic(xbus_dat_o(0));
              end if;
              xbus_ack <= '1';
            when "0000000001" =>                          -- STATUS
              xbus_dat_i(0) <= busy;
              xbus_dat_i(1) <= frame_done;
              xbus_dat_i(2) <= err;
              xbus_ack <= '1';
            when others =>
              xbus_err <= '1';
          end case;
        else
          xbus_err <= '1';
        end if;
      end if;
    end if;
  end process;
end architecture;
