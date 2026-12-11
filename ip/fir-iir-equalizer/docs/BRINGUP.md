# Hardware Bring Up

Everything up to this point runs on a laptop. These steps are what remains once
you have a board.

## 1. Pick the operating point

Write down the target part, system clock `Fclk`, and sample rate `Fs`. Check
`Fclk / Fs >= 4` (the biquad needs four clocks per sample). The Basys 3 design runs at Fs = 100 MHz / 2048 = 48.828 kHz. For another rate, change `FS` in `scripts/coeff_design.py`, then `make coeffs vectors test`.

## 2. Synthesise and close timing

```
vivado -mode batch -source scripts/vivado_synth.tcl -tclargs <part> <period_ns>
```

Edit `constraints/eq_top_template.xdc` with the real clock. Expect the multiplies
to map to DSP slices. The script exits non zero if setup slack is negative.
Save the reports with the part, tool version and commit hash.

## 3. Board wrapper

`rtl/eq_board_top.vhd` and `rtl/i2s_eq_wrapper.vhd` target a Basys 3 with a
Pmod I2S2 on JA (MCLK 12.5 MHz = 256 Fs, SCLK 3.125 MHz, 64 slots per frame,
16 bit words in a 32 slot channel). Before powering up: put JP1 on the Pmod I2S2 in the SLV position (never move it
while powered); the FPGA supplies LRCK and SCLK. The 256x MCLK to LRCK ratio is
in range for both parts (CS5343 slave single speed accepts 256x at 43 to 54 kHz
sample rates; CS4344 accepts 256x with an external 64x SCLK). Pins in
`constraints/basys3.xdc` were checked against Digilent's files. `scripts/vivado_basys3.tcl` builds
the bitstream and fails on negative slack.

For a different board, the notes below apply.

`eq_top` takes one sample per `sample_in_valid` pulse. Provide a sample source
(codec receive, ADC or a block RAM player) that raises `sample_in_valid` once
per sample period, and consume `sample_out` when `sample_out_valid` is high.
Hold `rst` for a few clocks at power up.

## 4. Check against the model

1. Play a vector file's inputs into the core from block RAM or a UART loader.
2. Capture outputs with an ILA on `sample_out`, `sample_out_valid`, `overrun`.
3. Compare to the expected column in `sim/vectors/eq_top.txt`. Every checked
   output must match exactly.
4. Confirm `overrun` stays low.

## 5. Live signal

Feed a sine through the codec, sweep from 100 Hz to 20 kHz and compare gain to
`docs/COEFFICIENTS.md`. Run overnight and confirm no `overrun`.

## Record

Add `docs/reports/<date>-<part>.md` with part, tool version, commit, Fclk,
utilisation, worst slack and the vector comparison result.
