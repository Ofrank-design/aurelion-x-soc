-- eq_board_top: Basys 3 + Pmod I2S2 on header JA.
--
-- Wraps i2s_eq_wrapper with a power-on reset, a synchronised reset button
-- and two status LEDs. The Pmod I2S2 has separate clock pins for its DAC
-- (top row) and ADC (bottom row); the same three clocks drive both.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity eq_board_top is
  port (
    clk      : in  std_logic;                     -- 100 MHz
    btn_rst  : in  std_logic;                     -- BTNC, active high
    led      : out std_logic_vector(1 downto 0);  -- 0: overrun, 1: heartbeat
    -- Pmod I2S2, DAC row
    dac_mclk : out std_logic;
    dac_lrck : out std_logic;
    dac_sclk : out std_logic;
    dac_sdin : out std_logic;
    -- Pmod I2S2, ADC row
    adc_mclk : out std_logic;
    adc_lrck : out std_logic;
    adc_sclk : out std_logic;
    adc_sdout: in  std_logic
  );
end entity eq_board_top;

architecture rtl of eq_board_top is
  signal por_cnt   : unsigned(7 downto 0) := (others => '0');
  signal btn_s1    : std_logic := '0';
  signal btn_s2    : std_logic := '0';
  signal rst       : std_logic := '1';
  signal mclk, sclk, lrck, sd_dac, overrun : std_logic;
  signal beat      : unsigned(24 downto 0) := (others => '0');
begin

  reset_gen : process (clk)
  begin
    if rising_edge(clk) then
      btn_s1 <= btn_rst;
      btn_s2 <= btn_s1;
      if por_cnt /= 255 then
        por_cnt <= por_cnt + 1;
        rst     <= '1';
      else
        rst     <= btn_s2;
      end if;
    end if;
  end process reset_gen;

  u_wrap : entity work.i2s_eq_wrapper
    port map (
      clk => clk, rst => rst,
      mclk => mclk, sclk => sclk, lrck => lrck,
      sd_dac => sd_dac, sd_adc => adc_sdout,
      overrun => overrun);

  heartbeat : process (clk)
  begin
    if rising_edge(clk) then
      beat <= beat + 1;
    end if;
  end process heartbeat;

  dac_mclk <= mclk;  adc_mclk <= mclk;
  dac_lrck <= lrck;  adc_lrck <= lrck;
  dac_sclk <= sclk;  adc_sclk <= sclk;
  dac_sdin <= sd_dac;

  led(0) <= overrun;
  led(1) <= beat(24);

end architecture rtl;
