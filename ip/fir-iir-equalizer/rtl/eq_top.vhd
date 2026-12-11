-- eq_top: FIR low-pass followed by one IIR biquad band.
--
-- This is the DSP core. It has no codec or I/O dependencies, so it can be
-- wrapped by any board-level sample source (I2S, ADC/DAC, DMA, ...).
--
-- Timing contract: the biquad needs 4 clocks per sample, so consecutive
-- sample_in_valid pulses must be at least 4 clocks apart. A system running at
-- fs with clock fclk satisfies this whenever fclk / fs >= 4. If the contract
-- is broken, the biquad drops the offending sample and the sticky overrun
-- flag is set until the next reset.
--
-- Latency from the capturing edge of the FIR to sample_out_valid: 7 edges.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity eq_top is
  generic (
    -- Arithmetic right shift applied to the input before the FIR. One bit
    -- keeps a full-scale tone clear of clipping with the default +6 dB band.
    HEADROOM_SHIFT : natural range 0 to 3 := 1
  );
  port (
    clk              : in  std_logic;
    rst              : in  std_logic;
    sample_in        : in  signed(15 downto 0);
    sample_in_valid  : in  std_logic;
    sample_out       : out signed(15 downto 0);
    sample_out_valid : out std_logic;
    overrun          : out std_logic
  );
end entity eq_top;

architecture rtl of eq_top is
  signal fir_in        : signed(15 downto 0);
  signal fir_out       : signed(15 downto 0);
  signal fir_out_valid : std_logic;
  signal bq_ready      : std_logic;
  signal overrun_r     : std_logic := '0';
begin

  fir_in <= shift_right(sample_in, HEADROOM_SHIFT);

  u_fir : entity work.fir4
    port map (
      clk => clk, rst => rst,
      sample_in => fir_in, sample_in_valid => sample_in_valid,
      sample_out => fir_out, sample_out_valid => fir_out_valid);

  u_bq : entity work.biquad
    port map (
      clk => clk, rst => rst,
      sample_in => fir_out, sample_in_valid => fir_out_valid,
      ready => bq_ready,
      sample_out => sample_out, sample_out_valid => sample_out_valid);

  overrun_flag : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        overrun_r <= '0';
      elsif fir_out_valid = '1' and bq_ready = '0' then
        overrun_r <= '1';
      end if;
    end if;
  end process overrun_flag;

  overrun <= overrun_r;

end architecture rtl;
