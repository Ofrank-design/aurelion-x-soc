# Changelog

Format follows [Keep a Changelog](https://keepachangelog.com/). Versions follow
[Semantic Versioning](https://semver.org/).

## [0.2.0] - 2026-10-31

### Added
- `HEADROOM_SHIFT` generic on `eq_top` (default 1) so a full scale 1 kHz tone
  no longer clips through the +6 dB band; model, vectors, tests and a 14th
  mutation updated.
- `i2s_eq_wrapper` (I2S master, 16 bit mono) and `eq_board_top` for Basys 3
  with Pmod I2S2, plus `tb_i2s_eq` loopback test against a behavioural codec.
- `constraints/basys3.xdc` (pins unverified) and `scripts/vivado_basys3.tcl`.
- CI badge in the README (repository URL assumed).

### Changed
- Design sample rate is now 100 MHz / 2048 = 48.828125 kHz; coefficients,
  vectors and documents regenerated.

## [0.1.0] - 2026-10-29

### Added
- `fir4`: pipelined four tap FIR, Q1.15, 34 bit accumulator, round half up and
  saturation, valid pipeline, synchronous reset.
- `biquad`: direct form I second order section, Q2.22 coefficients, ready
  handshake, 43 bit accumulator, round half up and saturation.
- `eq_top`: FIR to biquad cascade with a sticky `overrun` flag.
- Coefficient design (`scripts/coeff_design.py`) and generated VHDL package.
- Bit accurate cycle level reference models and vector generator.
- Self checking testbenches for all three blocks, eight vector runs.
- Python unit tests against floating point references.
- Mutation check that injects 13 RTL bugs and confirms each one is caught.
- GitHub Actions regression, Vivado batch script, constraint template.
