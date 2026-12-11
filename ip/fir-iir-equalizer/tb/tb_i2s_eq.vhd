-- Loopback test for i2s_eq_wrapper.
--
-- A behavioural I2S codec drives the ADC pin and decodes the DAC pin using
-- only the serial clock and LRCK the wrapper produces, so framing mistakes
-- (off-by-one slot, wrong channel, wrong bit order) show up as data errors.
-- A second eq_top instance, fed the same samples directly, provides the
-- expected output. The DSP itself is verified by the vector tests; this test
-- is about the wrapper.
--
-- Expected relationship, with x(n) the n-th left ADC word after the first
-- complete frame and y(n) the reference output for it:
--   DAC right word n   = y(n)
--   DAC left  word n+1 = y(n)     (left word 0 is the pre-signal zero)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use std.env.all;

entity tb_i2s_eq is
  generic (
    N_WORDS        : natural := 40;
    HEADROOM_SHIFT : natural := 1
  );
end entity tb_i2s_eq;

architecture sim of tb_i2s_eq is
  constant TCLK  : time := 10 ns;
  constant FRAME : natural := 2048;

  signal clk, rst : std_logic := '0';
  signal mclk, sclk, lrck, sd_dac, sd_adc, overrun : std_logic;
  signal sd_adc_drv : std_logic := '0';

  type int_vec is array (0 to N_WORDS + 4) of integer;
  signal ref_y : int_vec := (others => 0);
  signal ref_n : natural := 0;

  signal ref_in    : signed(15 downto 0) := (others => '0');
  signal ref_valid : std_logic := '0';
  signal ref_out   : signed(15 downto 0);
  signal ref_ovf   : std_logic;
  signal ref_ov    : std_logic;

  signal left_cnt, right_cnt, checked, errors, nonzero : natural := 0;

  function stim(n : natural) return integer is
    variable v : integer;
  begin
    if n mod 50 = 3 then
      return 32767;
    elsif n mod 50 = 4 then
      return -32768;
    end if;
    v := integer(round(20000.0 * sin(2.0 * math_pi * 1000.0 * real(n) / 48828.125)))
         + ((n * 7919) mod 4001) - 2000;
    return v;
  end function;
begin

  clk <= not clk after TCLK / 2;

  dut : entity work.i2s_eq_wrapper
    generic map (HEADROOM_SHIFT => HEADROOM_SHIFT)
    port map (clk => clk, rst => rst, mclk => mclk, sclk => sclk, lrck => lrck,
              sd_dac => sd_dac, sd_adc => sd_adc, overrun => overrun);

  ref : entity work.eq_top
    generic map (HEADROOM_SHIFT => HEADROOM_SHIFT)
    port map (clk => clk, rst => rst, sample_in => ref_in, sample_in_valid => ref_valid,
              sample_out => ref_out, sample_out_valid => ref_ovf, overrun => ref_ov);

  sd_adc <= sd_adc_drv;

  -- Reference feed: one sample per frame, early in the left channel word.
  ref_feed : process
    variable n : natural := 0;
  begin
    wait until rst = '0';
    wait until rising_edge(clk);
    wait for 0 ns;
    for i in 1 to FRAME + 600 loop
      wait until rising_edge(clk);
    end loop;
    while n < N_WORDS loop
      ref_in    <= to_signed(stim(n), 16);
      ref_valid <= '1';
      wait until rising_edge(clk);
      ref_valid <= '0';
      n := n + 1;
      for i in 1 to FRAME - 1 loop
        wait until rising_edge(clk);
      end loop;
    end loop;
    wait;
  end process ref_feed;

  ref_collect : process (clk)
    variable k : natural := 0;
  begin
    if rising_edge(clk) then
      if ref_ovf = '1' and k <= N_WORDS then
        ref_y(k) <= to_integer(ref_out);
        k := k + 1;
        ref_n <= k;
      end if;
    end if;
  end process ref_collect;

  -- ADC model: starts at the first LRCK fall, drives MSB first on SCLK
  -- falling edges, one slot after LRCK changes to low.
  adc_model : process (sclk)
    variable lr_prev : std_logic := '0';
    variable idx     : integer := 99;
    variable word    : integer := 0;
    variable frame_n : natural := 0;
    variable bits    : signed(15 downto 0);
  begin
    if falling_edge(sclk) then
      if lrck /= lr_prev then
        lr_prev := lrck;
        idx := -1;
        if lrck = '0' then
          word := stim(frame_n);
          frame_n := frame_n + 1;
        else
          word := 0;
        end if;
      end if;
      -- idx counts slots after the LRCK change; MSB goes out one slot later
      idx := idx + 1;
      bits := to_signed(word, 16);
      if idx >= 1 and idx <= 16 then
        sd_adc_drv <= bits(16 - idx);
      else
        sd_adc_drv <= '0';
      end if;
    end if;
  end process adc_model;

  -- DAC model: standard I2S receive. A word starts one rising edge after
  -- LRCK is seen to change.
  dac_model : process (sclk)
    variable lr_prev : std_logic := '0';
    variable ch      : std_logic := '0';
    variable idx     : integer := 99;
    variable synced  : boolean := false;
    variable acc     : std_logic_vector(15 downto 0) := (others => '0');
    variable got, exp_v : integer;
    variable l, r    : natural;
  begin
    if rising_edge(sclk) then
      if lrck /= lr_prev then
        lr_prev := lrck;
        ch := lrck;
        idx := 0;
        if lrck = '0' then synced := true; end if;
      elsif idx < 16 then
        acc(15 - idx) := sd_dac;
        idx := idx + 1;
        if idx = 16 and synced then
          got := to_integer(signed(acc));
          if ch = '0' then
            l := left_cnt;
            if l = 0 then exp_v := 0; else exp_v := ref_y(l - 1); end if;
            if l > 0 and ref_n < l then
              report "reference output missing for left word " & integer'image(l) severity failure;
            end if;
            left_cnt <= left_cnt + 1;
          else
            r := right_cnt;
            if ref_n <= r then
              report "reference output missing for right word " & integer'image(r) severity failure;
            end if;
            exp_v := ref_y(r);
            right_cnt <= right_cnt + 1;
          end if;
          if l <= N_WORDS or ch = '1' then
            checked <= checked + 1;
            if exp_v /= 0 then nonzero <= nonzero + 1; end if;
            if got /= exp_v then
              errors <= errors + 1;
              if errors < 10 then
                report "mismatch ch=" & std_logic'image(ch) & " got " & integer'image(got)
                  & " expected " & integer'image(exp_v) severity error;
              end if;
            end if;
          end if;
        end if;
      end if;
    end if;
  end process dac_model;

  main : process
  begin
    rst <= '1';
    for i in 1 to 8 loop wait until rising_edge(clk); end loop;
    rst <= '0';
    wait until right_cnt >= N_WORDS - 2;
    wait for 10 * TCLK;
    assert checked > N_WORDS report "too few words checked" severity failure;
    assert nonzero > N_WORDS / 2 report "expected data mostly zero, test is vacuous" severity failure;
    assert overrun = '0' report "overrun flag set in loopback" severity failure;
    assert ref_ov = '0' report "reference overrun" severity failure;
    if errors = 0 then
      report "tb_i2s_eq PASS: " & integer'image(checked) & " words checked, 0 errors";
    else
      report "tb_i2s_eq FAIL: " & integer'image(errors) & " errors" severity failure;
    end if;
    finish;
  end process main;

end architecture sim;
