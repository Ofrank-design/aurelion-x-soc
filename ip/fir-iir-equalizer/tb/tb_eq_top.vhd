-- Self-checking testbench for eq_top (FIR -> biquad cascade).
-- Line format: rst valid sample exp_valid exp_out exp_overrun

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity tb_eq_top is
  generic (VECTOR_FILE : string := "sim/vectors/eq_top.txt");
end entity tb_eq_top;

architecture sim of tb_eq_top is
  signal clk : std_logic := '0';
  signal rst : std_logic := '1';
  signal sample_in : signed(15 downto 0) := (others => '0');
  signal sample_in_valid : std_logic := '0';
  signal sample_out : signed(15 downto 0);
  signal sample_out_valid : std_logic;
  signal overrun : std_logic;
begin

  clk <= not clk after 5 ns;

  dut : entity work.eq_top
    port map (clk => clk, rst => rst, sample_in => sample_in,
              sample_in_valid => sample_in_valid,
              sample_out => sample_out, sample_out_valid => sample_out_valid,
              overrun => overrun);

  check : process
    file f : text open read_mode is VECTOR_FILE;
    variable l : line;
    variable r, v, s, ev, eo, eov : integer;
    variable cycles, checked, errors : natural := 0;
    variable seen_overrun : boolean := false;
  begin
    while not endfile(f) loop
      readline(f, l);
      next when l'length = 0;
      read(l, r); read(l, v); read(l, s); read(l, ev); read(l, eo); read(l, eov);

      if r = 1 then rst <= '1'; else rst <= '0'; end if;
      if v = 1 then sample_in_valid <= '1'; else sample_in_valid <= '0'; end if;
      sample_in <= to_signed(s, 16);

      wait until falling_edge(clk);
      cycles := cycles + 1;

      if (eov = 1 and overrun /= '1') or (eov = 0 and overrun /= '0') then
        errors := errors + 1;
        if errors <= 10 then report "cycle " & integer'image(cycles) & ": overrun expected "
               & integer'image(eov) & " got " & std_logic'image(overrun) severity error; end if;
      end if;
      if overrun = '1' then seen_overrun := true; end if;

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

    report "tb_eq_top [" & VECTOR_FILE & "] cycles=" & integer'image(cycles)
           & " outputs_checked=" & integer'image(checked)
           & " errors=" & integer'image(errors);
    assert errors = 0 report "tb_eq_top FAILED" severity failure;
    assert checked > 0 report "tb_eq_top checked nothing" severity failure;
    assert seen_overrun report "overrun path was never exercised" severity failure;
    report "tb_eq_top PASS";
    finish;
  end process check;

end architecture sim;
