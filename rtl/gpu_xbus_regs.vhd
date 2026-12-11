-- Single-outstanding, full-word XBUS peripheral. ACK means committed control,
-- not rendering complete. No bursts/atomics; use ordinary uncached loads/stores.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity gpu_xbus_regs is
  port (
    clk_i, rstn_i : in std_logic;
    xbus_adr_i, xbus_dat_i : in std_logic_vector(31 downto 0);
    xbus_we_i : in std_logic;
    xbus_sel_i : in std_logic_vector(3 downto 0);
    xbus_cyc_i, xbus_stb_i : in std_logic;
    xbus_dat_o : out std_logic_vector(31 downto 0);
    xbus_ack_o, xbus_err_o : out std_logic;
    rot_wr_en_o : out std_logic;
    rot_wr_sel_o : out unsigned(2 downto 0);
    rot_wr_data_o : out std_logic_vector(31 downto 0);
    start_o : out std_logic;
    busy_i, done_i, error_i : in std_logic
  );
end entity;
architecture rtl of gpu_xbus_regs is
  type state_t is (IDLE, EXECUTE, COMMIT, RESPONSE, RELEASE_STROBE);
  signal state : state_t := IDLE;
  signal addr, data : std_logic_vector(31 downto 0);
  signal sel : std_logic_vector(3 downto 0);
  signal we : std_logic;
  signal start_r, write_r : std_logic := '0';
  signal ack_r, err_r, done_r, launching : std_logic := '0';
  signal rdata : std_logic_vector(31 downto 0) := (others => '0');
begin
  start_o <= start_r and rstn_i and xbus_cyc_i;
  rot_wr_en_o <= write_r and rstn_i and xbus_cyc_i;
  rot_wr_data_o <= data;
  xbus_dat_o <= rdata;
  xbus_ack_o <= ack_r and rstn_i and xbus_cyc_i;
  xbus_err_o <= err_r and rstn_i and xbus_cyc_i;
  process(clk_i)
    variable offset : natural;
    variable invalid : boolean;
  begin
    if rising_edge(clk_i) then
      ack_r <= '0'; err_r <= '0'; start_r <= '0'; write_r <= '0';
      if rstn_i = '0' then
        state <= IDLE; done_r <= '0'; launching <= '0';
        rdata <= (others => '0'); rot_wr_sel_o <= (others => '0');
        addr <= (others => '0'); data <= (others => '0');
        sel <= (others => '0'); we <= '0';
      else
        if done_i = '1' then done_r <= '1'; end if;
        if busy_i = '1' or error_i = '1' then launching <= '0'; end if;
        case state is
          when IDLE =>
            if xbus_cyc_i = '1' and xbus_stb_i = '1' then
              addr <= xbus_adr_i; data <= xbus_dat_i;
              sel <= xbus_sel_i; we <= xbus_we_i;
              state <= EXECUTE;
            end if;
          when EXECUTE =>
            if xbus_cyc_i = '0' then state <= IDLE;
            else
              offset := to_integer(unsigned(addr(7 downto 0)));
              invalid := addr(31 downto 8) /= x"F00000" or
                         addr(1 downto 0) /= "00" or sel /= "1111";
              rdata <= (others => '0');
              if not invalid then
                if we = '0' then
                  if offset = 4 then
                    rdata(0) <= busy_i or launching;
                    rdata(1) <= done_r;
                    rdata(2) <= error_i;
                  else invalid := true;
                  end if;
                elsif offset = 0 then
                  if data(31 downto 1) /= (31 downto 1 => '0') then
                    invalid := true;
                  elsif data(0) = '1' then
                    if busy_i = '1' or launching = '1' or error_i = '1' then
                      invalid := true;
                    else start_r <= '1'; launching <= '1';
                    end if;
                  end if;
                elsif offset >= 8 and offset <= 28 then
                  rot_wr_sel_o <= to_unsigned((offset - 8) / 4, 3);
                  write_r <= '1';
                else invalid := true;
                end if;
              end if;
              if invalid then err_r <= '1'; state <= RESPONSE;
              else state <= COMMIT;
              end if;
            end if;
          when COMMIT =>
            -- A samples the pulse on this edge. Only then issue ACK.
            if xbus_cyc_i = '1' then
              if start_r = '1' and error_i = '1' then
                err_r <= '1'; launching <= '0';
              else
                ack_r <= '1';
                if start_r = '1' then done_r <= '0'; end if;
              end if;
              state <= RESPONSE;
            else
              launching <= '0'; state <= IDLE;
            end if;
          when RESPONSE =>
            -- One response even if classic-style STB stays asserted.
            if xbus_stb_i = '0' or xbus_cyc_i = '0' then state <= IDLE;
            else state <= RELEASE_STROBE;
            end if;
          when RELEASE_STROBE =>
            if xbus_stb_i = '0' or xbus_cyc_i = '0' then state <= IDLE; end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
