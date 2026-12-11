# Known Limitations

Stated plainly so nobody has to discover them on a bench.

## Not measured, because it needs a vendor tool or a board

- **No Vivado numbers, no timing.** A Yosys estimate is in
  `docs/reports/yosys_estimate.md`; timing has not been measured. Run `scripts/vivado_synth.tcl` with your part and record the
  result in `docs/reports/`.
- **No hardware run.** The core and the I2S wrapper are verified in simulation
  against a behavioural codec I wrote, not against the real CS5343 and CS4344.
- **Pin map checked on paper only.** `constraints/basys3.xdc` matches the Digilent
  Basys 3 master XDC and the Pmod I2S2 manual. JP1 must be on SLV. The manual's
  timing note says data is clocked on the falling SCLK edge, which contradicts
  standard I2S (rising edge, as implemented here); confirm on the bench with a
  scope or against the CS5343 and CS4344 datasheets.
- **Clock and sample rate are tied to the board.** Coefficients are designed for
  100 MHz / 2048 = 48.828 kHz. Other clocks need `FS` changed and regenerated.

## Design choices that limit performance

- **Four taps is a gentle filter.** About -1.1 dB at the 6 kHz cutoff and
  -11 dB at 18 kHz. It is a correct hardware baseline, not a finished audio
  low pass. A steeper response needs more taps.
- **Coefficients are fixed at synthesis.** No runtime write port. Changing a
  band means regenerating the package and rebuilding.
- **One biquad band.** `eq_top` is FIR plus one band. A multiband equalizer
  means more `biquad` instances and a gain plan; that combined behaviour is not
  verified.
- **Biquad needs four clocks per sample.** Closer spacing sets `overrun` and
  drops the sample. Real audio clocks never get near this.
- **Rounding noise at low frequencies.** The +6 dB peaking band at 1 kHz can
  differ from an ideal filter by by a worst case bound derived in `tests/test_dsp_model.py`, because the
  16 bit output is the feedback state. Acceptable for a baseline; high
  fidelity audio wants wider state or error feedback.
- **Default band can clip.** +6 dB at 1 kHz saturates a full scale tone. See
  `docs/ARITHMETIC.md` for headroom.
- **Round half up has a tiny positive bias** on exact ties. Intended and
  documented; convergent rounding would remove it at the cost of extra logic.

## Process

- Reference model and RTL come from one author and one spec. The float
  comparison and the mutation check reduce the risk of a shared mistake; an
  external review of `docs/ARITHMETIC.md` would reduce it further.
- Reset is synchronous and active high. Match it to your system reset before
  integrating.
