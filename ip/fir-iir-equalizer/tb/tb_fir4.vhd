-- Self-checking testbench for fir4. Replays a cycle-accurate vector file
-- produced by scripts/gen_vectors.py and compares every cycle.
-- Line format: rst valid sample exp_valid exp_out

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

use work.eq_coeffs_pkg.all;

entity tb_fir4 is
  generic (
    VECTOR_FILE : string  := "sim/vectors/fir4_main.txt";
    H0 : integer := FIR_H0;
    H1 : integer := FIR_H1;
    H2 : integer := FIR_H2;
    H3 : integer := FIR_H3
  );
end entity tb_fir4;

architecture sim of tb_fir4 is
  signal clk : std_logic := '0';
  signal rst : std_logic := '1';
  signal sample_in : signed(15 downto 0) := (others => '0');
  signal sample_in_valid : std_logic := '0';
  signal sample_out : signed(15 downto 0);
  signal sample_out_valid : std_logic;
begin

  clk <= not clk after 5 ns;

  dut : entity work.fir4
    generic map (H0 => H0, H1 => H1, H2 => H2, H3 => H3)
    port map (clk => clk, rst => rst, sample_in => sample_in,
              sample_in_valid => sample_in_valid,
              sample_out => sample_out, sample_out_valid => sample_out_valid);

  check : process
    file f : text open read_mode is VECTOR_FILE;
    variable l : line;
    variable r, v, s, ev, eo : integer;
    variable cycles, checked, errors : natural := 0;
  begin
    while not endfile(f) loop
      readline(f, l);
      next when l'length = 0;
      read(l, r); read(l, v); read(l, s); read(l, ev); read(l, eo);

      if r = 1 then rst <= '1'; else rst <= '0'; end if;
      if v = 1 then sample_in_valid <= '1'; else sample_in_valid <= '0'; end if;
      sample_in <= to_signed(s, 16);

      wait until falling_edge(clk);
      cycles := cycles + 1;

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

    report "tb_fir4 [" & VECTOR_FILE & "] cycles=" & integer'image(cycles)
           & " outputs_checked=" & integer'image(checked)
           & " errors=" & integer'image(errors);
    assert errors = 0 report "tb_fir4 FAILED" severity failure;
    assert checked > 0 report "tb_fir4 checked nothing" severity failure;
    report "tb_fir4 PASS";
    finish;
  end process check;

end architecture sim;
