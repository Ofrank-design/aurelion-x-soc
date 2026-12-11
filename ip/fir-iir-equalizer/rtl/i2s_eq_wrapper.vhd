-- i2s_eq_wrapper: I2S master around eq_top, mono in / mono out.
--
-- Everything is derived from one free-running 11-bit counter, so all four
-- serial clocks are phase-locked to each other and to the sample strobe:
--
--   MCLK = clk / 8     12.5 MHz on a 100 MHz clock (256 x LRCK)
--   SCLK = clk / 32    64 bit slots per frame
--   LRCK = clk / 2048  48.828125 kHz on a 100 MHz clock
--
-- Frame layout (slot = SCLK period, 64 per frame, cnt(10 downto 5)):
--   slots  0..31  left  channel, LRCK low
--   slots 32..63  right channel, LRCK high
-- LRCK changes one slot ahead of the MSB (standard I2S), so it is low for
-- slots 63, 0..30 and high for slots 31..62. The first 16 slots of each
-- channel carry the 16 MSBs of the codec word, the rest is zero fill. Data
-- changes on SCLK falling edges and is sampled by the codec on rising edges.
--
-- Only the left ADC channel is processed. Equaliser output y(n) goes out on
-- the right channel of the same frame and on the left channel of the next.
-- Both DAC channels therefore carry the same signal, half a frame apart.
--
-- The 3 MSB-side bits of the codec's 24-bit word beyond the 16 used are
-- dropped on input (truncation) and zero-filled on output.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity i2s_eq_wrapper is
  generic (
    HEADROOM_SHIFT : natural range 0 to 3 := 1
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    -- codec side
    mclk    : out std_logic;
    sclk    : out std_logic;
    lrck    : out std_logic;
    sd_dac  : out std_logic;
    sd_adc  : in  std_logic;
    -- status
    overrun : out std_logic
  );
end entity i2s_eq_wrapper;

architecture rtl of i2s_eq_wrapper is
  constant CAPTURE_PHASE : natural := 24;               -- clk phase inside a slot
  constant LAST_RX_POS   : natural := 15 * 32 + CAPTURE_PHASE;

  signal cnt      : unsigned(10 downto 0) := (others => '0');
  signal nxt      : unsigned(10 downto 0);
  signal lrck_cnt : unsigned(10 downto 0);

  signal mclk_r, sclk_r, lrck_r, sdout_r : std_logic := '0';

  signal adc_s1, adc_s2 : std_logic := '0';
  signal rx_shift       : std_logic_vector(15 downto 0) := (others => '0');
  signal rx_valid       : std_logic := '0';

  signal eq_out   : signed(15 downto 0);
  signal eq_valid : std_logic;
  signal tx_word  : signed(15 downto 0) := (others => '0');
begin

  nxt      <= cnt + 1;
  lrck_cnt <= nxt + 32;       -- LRCK leads the slot grid by one slot

  clocks : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        cnt     <= (others => '0');
        mclk_r  <= '0';
        sclk_r  <= '0';
        lrck_r  <= '0';
      else
        cnt     <= nxt;
        mclk_r  <= nxt(2);
        sclk_r  <= nxt(4);
        lrck_r  <= lrck_cnt(10);
      end if;
    end if;
  end process clocks;

  -- Serial data out: bit (15 - slot) of the held word in slots 0..15 of each
  -- channel, zero otherwise. Looked up from the next count so it changes on
  -- the same clock edge as SCLK falls.
  tx_bits : process (clk)
    variable slot : natural range 0 to 31;
  begin
    if rising_edge(clk) then
      slot := to_integer(nxt(9 downto 5));
      if rst = '1' then
        sdout_r <= '0';
      elsif slot < 16 then
        sdout_r <= tx_word(15 - slot);
      else
        sdout_r <= '0';
      end if;
    end if;
  end process tx_bits;

  -- Serial data in: synchronise, then shift in 16 bits MSB first from the
  -- middle of the SCLK high phase of slots 0..15 of the left channel.
  rx_bits : process (clk)
  begin
    if rising_edge(clk) then
      adc_s1   <= sd_adc;
      adc_s2   <= adc_s1;
      rx_valid <= '0';
      if rst = '1' then
        rx_shift <= (others => '0');
      else
        if cnt(10 downto 5) < 16 and to_integer(cnt(4 downto 0)) = CAPTURE_PHASE then
          rx_shift <= rx_shift(14 downto 0) & adc_s2;
        end if;
        if to_integer(cnt) = LAST_RX_POS then
          rx_valid <= '1';
        end if;
      end if;
    end if;
  end process rx_bits;

  u_eq : entity work.eq_top
    generic map (HEADROOM_SHIFT => HEADROOM_SHIFT)
    port map (
      clk => clk, rst => rst,
      sample_in => signed(rx_shift), sample_in_valid => rx_valid,
      sample_out => eq_out, sample_out_valid => eq_valid,
      overrun => overrun);

  hold_out : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        tx_word <= (others => '0');
      elsif eq_valid = '1' then
        tx_word <= eq_out;
      end if;
    end if;
  end process hold_out;

  mclk   <= mclk_r;
  sclk   <= sclk_r;
  lrck   <= lrck_r;
  sd_dac <= sdout_r;

end architecture rtl;
