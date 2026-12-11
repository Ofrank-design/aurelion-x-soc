-- Self-checking testbench for biquad.
-- Line format: rst valid sample exp_ready exp_valid exp_out

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

use work.eq_coeffs_pkg.all;

entity tb_biquad is
  generic (
    VECTOR_FILE : string  := "sim/vectors/biquad_peak.txt";
    B0 : integer := BQ_B0;
    B1 : integer := BQ_B1;
    B2 : integer := BQ_B2;
    A1 : integer := BQ_A1;
    A2 : integer := BQ_A2
  );
end entity tb_biquad;

architecture sim of tb_biquad is
  signal clk : std_logic := '0';
  signal rst : std_logic := '1';
  signal sample_in : signed(15 downto 0) := (others => '0');
  signal sample_in_valid : std_logic := '0';
  signal ready : std_logic;
  signal sample_out : signed(15 downto 0);
  signal sample_out_valid : std_logic;
begin

  clk <= not clk after 5 ns;

  dut : entity work.biquad
    generic map (B0 => B0, B1 => B1, B2 => B2, A1 => A1, A2 => A2)
    port map (clk => clk, rst => rst, sample_in => sample_in,
              sample_in_valid => sample_in_valid, ready => ready,
              sample_out => sample_out, sample_out_valid => sample_out_valid);

  check : process
    file f : text open read_mode is VECTOR_FILE;
    variable l : line;
    variable r, v, s, er, ev, eo : integer;
    variable cycles, checked, errors : natural := 0;
  begin
    while not endfile(f) loop
      readline(f, l);
      next when l'length = 0;
      read(l, r); read(l, v); read(l, s); read(l, er); read(l, ev); read(l, eo);

      if r = 1 then rst <= '1'; else rst <= '0'; end if;
      if v = 1 then sample_in_valid <= '1'; else sample_in_valid <= '0'; end if;
      sample_in <= to_signed(s, 16);

      wait until falling_edge(clk);
      cycles := cycles + 1;

      if (er = 1 and ready /= '1') or (er = 0 and ready /= '0') then
        errors := errors + 1;
        if errors <= 10 then report "cycle " & integer'image(cycles) & ": ready expected "
               & integer'image(er) & " got " & std_logic'image(ready) severity error; end if;
      end if;

      if (ev = 1 and sample_out_valid /= '1') or (ev = 0 and sample_out_valid /= '0') then
        errors := errors + 1;
        if errors <= 10 then report "cycle " & integer'image(cycles) & ": valid expected "
               & integer'image(ev) & " got " & std_logic'image(sample_out_valid)
          severity error; end if;
      elsif ev = 1 then
        checked := checked + 1;
        if to_integer(sample_out) /= eo then
          errors := errors + 1;
          if errors <= 10 then report "cycle " & integer'image(cycles) & ": out expected "
                 & integer'image(eo) & " got " & integer'image(to_integer(sample_out))
            severity error; end if;
        end if;
      end if;
    end loop;

    report "tb_biquad [" & VECTOR_FILE & "] cycles=" & integer'image(cycles)
           & " outputs_checked=" & integer'image(checked)
           & " errors=" & integer'image(errors);
    assert errors = 0 report "tb_biquad FAILED" severity failure;
    assert checked > 0 report "tb_biquad checked nothing" severity failure;
    report "tb_biquad PASS";
    finish;
  end process check;

end architecture sim;
