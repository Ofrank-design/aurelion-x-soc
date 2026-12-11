#!/bin/sh
# Inject known RTL bugs into a scratch copy and confirm the testbenches catch each one.
# Usage: scripts/mutation_check.sh   (run from the repository root)
set -u
ROOT=$(pwd)
TMP=$(mktemp -d)
caught=0; total=0

run_mut() {   # name file sed-expr
  name=$1; file=$2; expr=$3
  total=$((total+1))
  rm -rf "$TMP/w"; mkdir -p "$TMP/w/rtl" "$TMP/w/build"
  cp rtl/*.vhd "$TMP/w/rtl/"
  sed -i "$expr" "$TMP/w/rtl/$file"
  if cmp -s "rtl/$file" "$TMP/w/rtl/$file"; then echo "SKIP  $name (pattern not found)"; return; fi
  ( cd "$TMP/w" && cp -r "$ROOT/tb" "$ROOT/sim" . &&
    ghdl -a --std=08 --workdir=build rtl/eq_coeffs_pkg.vhd rtl/fir4.vhd rtl/biquad.vhd rtl/eq_top.vhd rtl/i2s_eq_wrapper.vhd tb/*.vhd >/dev/null 2>&1 || exit 2
    fail=0
    P=sim/vectors/params.mk
    G() { grep "^$1 " $P | sed 's/.*:= //'; }
    R="ghdl -r --std=08 --workdir=build"
    $R tb_fir4 -gVECTOR_FILE=sim/vectors/fir4_main.txt >/dev/null 2>&1 || fail=1
    $R tb_fir4 -gVECTOR_FILE=sim/vectors/fir4_sat.txt $(G FIR_SAT_G) >/dev/null 2>&1 || fail=1
    $R tb_fir4 -gVECTOR_FILE=sim/vectors/fir4_mix.txt $(G FIR_MIX_G) >/dev/null 2>&1 || fail=1
    $R tb_fir4 -gVECTOR_FILE=sim/vectors/fir4_asym.txt $(G FIR_ASYM_G) >/dev/null 2>&1 || fail=1
    $R tb_fir4 -gVECTOR_FILE=sim/vectors/fir4_neg.txt $(G FIR_NEG_G) >/dev/null 2>&1 || fail=1
    $R tb_biquad -gVECTOR_FILE=sim/vectors/biquad_peak.txt >/dev/null 2>&1 || fail=1
    $R tb_biquad -gVECTOR_FILE=sim/vectors/biquad_lpf.txt $(G BQ_LPF_G) >/dev/null 2>&1 || fail=1
    $R tb_eq_top -gVECTOR_FILE=sim/vectors/eq_top.txt >/dev/null 2>&1 || fail=1
    exit $fail )
  rc=$?
  if [ $rc -eq 1 ]; then echo "CAUGHT $name"; caught=$((caught+1)); else echo "MISSED $name (rc=$rc)"; fi
}

run_mut "fir: no rounding bias"            fir4.vhd   's/acc + ROUND_BIAS/acc/'
run_mut "fir: saturation removed (wrap)"   fir4.vhd   's/if scaled > OUT_MAX then/if false then/'
run_mut "fir: history shifts every clock"  fir4.vhd   's/if sample_in_valid = .1. then/if true then/'
run_mut "fir: coefficient order reversed"  fir4.vhd   's/prod(k) <= d(k) \* H(k);/prod(k) <= d(k) * H(3 - k);/'
run_mut "fir: valid one stage early"       fir4.vhd   's/sample_out_valid <= v3;/sample_out_valid <= v2;/'
run_mut "fir: reset leaves history"        fir4.vhd   '0,/d     <= (others => (others => .0.));/s//null;/'
run_mut "fir: 33-bit accumulator"          fir4.vhd   's/sum := resize(prod(0), 34) + resize(prod(1), 34)/sum := resize(resize(prod(0), 33) + resize(prod(1), 33) + resize(prod(2), 33)/;s/+ resize(prod(2), 34) + resize(prod(3), 34);/+ resize(prod(3), 33), 34);/'
run_mut "bq: feedback sign flipped"        biquad.vhd 's/- resize(prod(3), 43) - resize(prod(4), 43)/+ resize(prod(3), 43) + resize(prod(4), 43)/'
run_mut "bq: no saturation"                biquad.vhd 's/if scaled > OUT_MAX then/if false then/'
run_mut "bq: accepts while busy"           biquad.vhd 's/when S_MUL =>/when S_MUL =>\n            if sample_in_valid = '"'"'1'"'"' then x0 <= sample_in; end if;/'
run_mut "bq: ready stuck high"             biquad.vhd "s/ready            <= '1' when state = S_IDLE else '0';/ready <= '1';/"
run_mut "bq: y2 not updated"               biquad.vhd 's/y2    <= y1;/null;/'
run_mut "top: overrun flag never set"      eq_top.vhd "s/overrun_r <= '1';/null;/"
run_mut "top: headroom shift removed"     eq_top.vhd 's/shift_right(sample_in, HEADROOM_SHIFT)/sample_in/'

echo "caught $caught of $total mutations"
rm -rf "$TMP"
[ "$caught" -eq "$total" ]
