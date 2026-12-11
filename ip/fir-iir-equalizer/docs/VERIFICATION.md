# Verification

Run everything with `make test`. Results below come from that command on
GHDL 4.1.0 (mcode backend), VHDL-2008.

## Method

Two independent models of the same arithmetic are kept apart on purpose.

1. `scripts/dsp_model.py` is a cycle level, bit accurate model written from
   `docs/ARITHMETIC.md`, not copied from the VHDL.
2. `scripts/gen_vectors.py` drives the model and writes one line per clock:
   inputs, then the outputs the DUT must show after that edge.
3. The VHDL testbenches replay those files and compare every cycle: valid,
   ready, data and overrun. `exp_out` is compared only while `exp_valid = 1`.
4. `tests/test_dsp_model.py` checks the model itself against numpy and scipy
   floating point DSP, so a shared arithmetic mistake cannot hide.

## Coverage against the specification

| Spec test | Where it is covered |
|---|---|
| A. Reset and startup | all vector files start with reset; `test_reset_clears_history_and_flushes_pipeline` |
| B. Impulse response | `fir4_main`, `fir4_asym`; `test_impulse_response_is_the_coefficients_in_order` |
| C. Constant input | `fir4_main`; `test_constant_input_gives_dc_gain` |
| D. Step input | `fir4_main` (step then DC) |
| E. Passband sine | `fir4_main` (1 kHz), `biquad_*`; `test_passband_gain_matches_analytic_response` |
| F. Stopband sine | `fir4_main` (18 kHz) |
| G. Boundary values | rails, alternating extremes, small values; `fir4_sat`, `fir4_mix`, `fir4_neg` |
| H. Randomised | 3000 random cycles in every vector file, fixed seed |
| I. Valid gaps | random invalid cycles with garbage data; `test_gaps_do_not_change_the_output_stream` |
| J. Reset during operation | resets inside active sequences in every file |

Extra cases: accumulator worst case (`fir4_neg`, all taps and samples at
-32768, sum = 2^32), rounding at exactly half an LSB, saturation on both
rails, valid pulses while the biquad is busy, back to back samples into
`eq_top` to exercise the sticky `overrun` flag and its reset.

## Results

| Run | Cycles | Outputs checked | Errors |
|---|---|---|---|
| fir4, designed coefficients | 3820 | 2897 | 0 |
| fir4, saturating coefficients | 3820 | 2897 | 0 |
| fir4, mixed sign extremes | 3820 | 2897 | 0 |
| fir4, asymmetric coefficients | 3820 | 2897 | 0 |
| fir4, all -32768 | 3820 | 2897 | 0 |
| biquad, peaking band | 6687 | 1327 | 0 |
| biquad, low pass | 6687 | 1327 | 0 |
| eq_top, FIR then biquad | 10419 | 1324 | 0 |

| i2s_eq_wrapper loopback, behavioural codec | 793615 ns | 76 words | 0 |

Python: 22 unit tests pass, including a full scale 1 kHz sine that clips with
no headroom and stays clean with the default one bit shift.

Frequency response of the shipped coefficients (48.828 kHz, from the model):

| Block | Point | Measured |
|---|---|---|
| fir4 | DC | 0.00 dB |
| fir4 | 6 kHz | -1.06 dB |
| fir4 | 12 kHz | -4.32 dB |
| fir4 | 18 kHz | -10.56 dB |
| biquad | 1 kHz centre | +6.0 dB (within 0.1 dB) |

## Do the tests catch bugs?

A green run proves little unless the suite is known to fail on broken RTL.
`scripts/mutation_check.sh` copies the RTL, injects one bug at a time, and
requires at least one run to fail. All 14 are caught:

no rounding bias, saturation removed, history shifting every clock, reversed
tap order, valid one stage early, reset leaving history, 33 bit accumulator,
flipped feedback sign, no biquad saturation, biquad accepting while busy,
`ready` stuck high, `y[n-2]` not updated, overrun flag never set, input headroom shift removed.

The wrapper loopback was checked the same way by hand against five injected
framing bugs (LRCK lead removed, reversed bit order, wrong capture phase, 15 bit
receive, 15 bit transmit); all five fail the loopback test. These are not part
of `mutation_check.sh`.

The first version of the suite missed two of these (reversed tap order and the
33 bit accumulator) because the symmetric default coefficients hide the first
and the default samples never reach 2^32. That is why `fir4_asym` and
`fir4_neg` exist.

## Synthesis check

`make synth-check` runs `ghdl --synth` on `eq_top`. It elaborates to a
netlist with no latches. This proves the code is synthesisable VHDL. It does
not replace Vivado: there are no utilisation or timing numbers until
`scripts/vivado_synth.tcl` is run against a real part.

## What is not verified

See `docs/KNOWN_LIMITATIONS.md`.
