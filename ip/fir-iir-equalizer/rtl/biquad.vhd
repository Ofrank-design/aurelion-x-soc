-- biquad: direct form I second order section, one sample per 4 clocks.
--
-- y[n] = b0 x[n] + b1 x[n-1] + b2 x[n-2] - a1 y[n-1] - a2 y[n-2]   (a0 = 1)
--
-- Samples : signed 16-bit
-- Coeffs  : signed 24-bit integers, 22 fractional bits (Q2.22, range +/-2)
-- Product : signed 40-bit, exact
-- Sum     : signed 43-bit, exact (5 x 40-bit terms need 40 + ceil(log2 5))
-- Output  : (sum + 2**21) >> 22, round half up, saturated to signed 16-bit
--           The saturated 16-bit result is also what feeds back as y[n-1].
--
-- Handshake: ready is high in the idle state. A sample is accepted on a
-- clock edge where sample_in_valid = '1' and ready = '1'. Valid pulses seen
-- while ready is low are ignored. sample_out_valid is a single-cycle pulse,
-- 3 edges after the accepting edge. ready returns high on the same edge.
-- Reset is synchronous and active high and clears all history.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.eq_coeffs_pkg.all;

entity biquad is
  generic (
    B0 : integer := BQ_B0;
    B1 : integer := BQ_B1;
    B2 : integer := BQ_B2;
    A1 : integer := BQ_A1;
    A2 : integer := BQ_A2
  );
  port (
    clk              : in  std_logic;
    rst              : in  std_logic;
    sample_in        : in  signed(15 downto 0);
    sample_in_valid  : in  std_logic;
    ready            : out std_logic;
    sample_out       : out signed(15 downto 0);
    sample_out_valid : out std_logic
  );
end entity biquad;

architecture rtl of biquad is

  constant FRAC : natural := 22;
  constant CW   : natural := 24;

  type state_t is (S_IDLE, S_MUL, S_ACC, S_OUT);
  type prod_array_t is array (0 to 4) of signed(39 downto 0);

  constant C_B0 : signed(CW - 1 downto 0) := to_signed(B0, CW);
  constant C_B1 : signed(CW - 1 downto 0) := to_signed(B1, CW);
  constant C_B2 : signed(CW - 1 downto 0) := to_signed(B2, CW);
  constant C_A1 : signed(CW - 1 downto 0) := to_signed(A1, CW);
  constant C_A2 : signed(CW - 1 downto 0) := to_signed(A2, CW);

  constant ROUND_BIAS : signed(42 downto 0) := to_signed(2 ** (FRAC - 1), 43);
  constant OUT_MAX    : signed(42 downto 0) := to_signed(32767, 43);
  constant OUT_MIN    : signed(42 downto 0) := to_signed(-32768, 43);

  signal state : state_t := S_IDLE;
  signal x0, x1, x2 : signed(15 downto 0) := (others => '0');
  signal y1, y2     : signed(15 downto 0) := (others => '0');
  signal prod  : prod_array_t := (others => (others => '0'));
  signal acc   : signed(42 downto 0) := (others => '0');
  signal out_r : signed(15 downto 0) := (others => '0');
  signal out_v : std_logic := '0';

begin

  assert (B0 >= -8388608 and B0 <= 8388607) and (B1 >= -8388608 and B1 <= 8388607)
     and (B2 >= -8388608 and B2 <= 8388607) and (A1 >= -8388608 and A1 <= 8388607)
     and (A2 >= -8388608 and A2 <= 8388607)
    report "biquad: coefficients must fit in signed 24 bits" severity failure;

  fsm : process (clk)
    variable scaled : signed(42 downto 0);
    variable y_new  : signed(15 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= S_IDLE;
        x0 <= (others => '0');
        x1 <= (others => '0');
        x2 <= (others => '0');
        y1 <= (others => '0');
        y2 <= (others => '0');
        prod  <= (others => (others => '0'));
        acc   <= (others => '0');
        out_r <= (others => '0');
        out_v <= '0';
      else
        out_v <= '0';
        case state is

          when S_IDLE =>
            if sample_in_valid = '1' then
              x0 <= sample_in;
              x1 <= x0;
              x2 <= x1;
              state <= S_MUL;
            end if;

          when S_MUL =>
            prod(0) <= x0 * C_B0;
            prod(1) <= x1 * C_B1;
            prod(2) <= x2 * C_B2;
            prod(3) <= y1 * C_A1;
            prod(4) <= y2 * C_A2;
            state <= S_ACC;

          when S_ACC =>
            acc <= resize(prod(0), 43) + resize(prod(1), 43) + resize(prod(2), 43)
                 - resize(prod(3), 43) - resize(prod(4), 43);
            state <= S_OUT;

          when S_OUT =>
            scaled := shift_right(acc + ROUND_BIAS, FRAC);
            if scaled > OUT_MAX then
              y_new := to_signed(32767, 16);
            elsif scaled < OUT_MIN then
              y_new := to_signed(-32768, 16);
            else
              y_new := resize(scaled, 16);
            end if;
            out_r <= y_new;
            y1    <= y_new;
            y2    <= y1;
            out_v <= '1';
            state <= S_IDLE;

        end case;
      end if;
    end if;
  end process fsm;

  ready            <= '1' when state = S_IDLE else '0';
  sample_out       <= out_r;
  sample_out_valid <= out_v;

end architecture rtl;
