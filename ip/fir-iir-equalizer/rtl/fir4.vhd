-- fir4: pipelined 4-tap direct-form FIR filter.
--
-- Samples : signed 16-bit (Q1.15 when read as audio)
-- Coeffs  : signed 16-bit integers H0..H3 with 15 fractional bits (Q1.15)
-- Product : signed 32-bit, exact
-- Sum     : signed 34-bit, exact (4 x 32-bit terms need 32 + log2(4) bits)
-- Output  : (sum + 2**14) >> 15, round half up, saturated to signed 16-bit
--
-- Interface: one sample may be accepted on every clock edge where
-- sample_in_valid = '1'. There is no back-pressure. Invalid cycles leave the
-- history untouched. Reset is synchronous and active high.
--
-- Latency: sample_out_valid is high 3 clock edges after the edge that
-- captured the sample (the result is visible after the 4th edge counting the
-- capture edge). Throughput is one sample per clock.
--
-- Tap order: H0 multiplies the newest sample x[n], H3 multiplies x[n-3].

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.eq_coeffs_pkg.all;

entity fir4 is
  generic (
    H0 : integer := FIR_H0;
    H1 : integer := FIR_H1;
    H2 : integer := FIR_H2;
    H3 : integer := FIR_H3
  );
  port (
    clk              : in  std_logic;
    rst              : in  std_logic;
    sample_in        : in  signed(15 downto 0);
    sample_in_valid  : in  std_logic;
    sample_out       : out signed(15 downto 0);
    sample_out_valid : out std_logic
  );
end entity fir4;

architecture rtl of fir4 is

  constant FRAC : natural := 15;

  type sample_array_t is array (0 to 3) of signed(15 downto 0);
  type prod_array_t   is array (0 to 3) of signed(31 downto 0);

  constant H : sample_array_t := (
    to_signed(H0, 16), to_signed(H1, 16), to_signed(H2, 16), to_signed(H3, 16));

  constant ROUND_BIAS : signed(33 downto 0) := to_signed(2 ** (FRAC - 1), 34);
  constant OUT_MAX    : signed(33 downto 0) := to_signed(32767, 34);
  constant OUT_MIN    : signed(33 downto 0) := to_signed(-32768, 34);

  signal d    : sample_array_t := (others => (others => '0'));  -- d(0) newest
  signal prod : prod_array_t   := (others => (others => '0'));
  signal acc  : signed(33 downto 0) := (others => '0');
  signal out_r : signed(15 downto 0) := (others => '0');
  signal v0, v1, v2, v3 : std_logic := '0';

begin

  assert (H0 >= -32768 and H0 <= 32767) and (H1 >= -32768 and H1 <= 32767)
     and (H2 >= -32768 and H2 <= 32767) and (H3 >= -32768 and H3 <= 32767)
    report "fir4: coefficients must fit in signed 16 bits" severity failure;

  pipeline : process (clk)
    variable sum    : signed(33 downto 0);
    variable scaled : signed(33 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' then
        d     <= (others => (others => '0'));
        prod  <= (others => (others => '0'));
        acc   <= (others => '0');
        out_r <= (others => '0');
        v0 <= '0';
        v1 <= '0';
        v2 <= '0';
        v3 <= '0';
      else
        -- stage 0: capture sample, shift history only on accepted samples
        v0 <= sample_in_valid;
        if sample_in_valid = '1' then
          d(0) <= sample_in;
          d(1) <= d(0);
          d(2) <= d(1);
          d(3) <= d(2);
        end if;

        -- stage 1: tap products, 16 x 16 -> 32 bits
        for k in 0 to 3 loop
          prod(k) <= d(k) * H(k);
        end loop;
        v1 <= v0;

        -- stage 2: exact accumulation in 34 bits
        sum := resize(prod(0), 34) + resize(prod(1), 34)
             + resize(prod(2), 34) + resize(prod(3), 34);
        acc <= sum;
        v2  <= v1;

        -- stage 3: round half up, drop 15 fractional bits, saturate
        scaled := shift_right(acc + ROUND_BIAS, FRAC);
        if scaled > OUT_MAX then
          out_r <= to_signed(32767, 16);
        elsif scaled < OUT_MIN then
          out_r <= to_signed(-32768, 16);
        else
          out_r <= resize(scaled, 16);
        end if;
        v3 <= v2;
      end if;
    end if;
  end process pipeline;

  sample_out       <= out_r;
  sample_out_valid <= v3;

end architecture rtl;
