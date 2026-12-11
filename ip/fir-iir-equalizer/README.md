# Real-Time DSP Audio Equalizer (FIR + IIR) in VHDL

[![CI](https://github.com/frankoduro1912/fir-iir-equalizer/actions/workflows/ci.yml/badge.svg)](https://github.com/frankoduro1912/fir-iir-equalizer/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![VHDL-2008](https://img.shields.io/badge/VHDL-2008-informational)

A fixed point DSP core for FPGA: a pipelined 4 tap FIR low pass followed by one
IIR biquad equalizer band. Signed 16 bit samples in and out, explicit bit
growth everywhere, `ieee.numeric_std` only, round half up and saturation on
every output. It is verified cycle by cycle against an independent model and
runs to the point where only a board is missing.

## Status

| Item | State |
|---|---|
| RTL (`fir4`, `biquad`, `eq_top`, `i2s_eq_wrapper`, `eq_board_top`) | complete, synthesisable, analyses as VHDL-93 through 2008 |
| Simulation | 8 vector runs plus an I2S loopback run, 0 errors |
| Unit tests | 22 pass |
| Bug injection | 14 of 14 injected RTL bugs caught |
| Synthesis elaboration (GHDL) | passes, no latches |
| Resource estimate | Yosys 7-series estimate: 24 DSP48E1, about 564 LUTs, 425 flip-flops ([report](docs/reports/yosys_estimate.md)) |
| Vivado utilisation and timing | **not run**: Vivado unavailable here; `scripts/vivado_basys3.tcl` is ready |
| Basys 3 pin map | checked against Digilent's master XDC and Pmod I2S2 manual; JP1 must be SLV |
| Hardware | **not run**: bring up guide in `docs/BRINGUP.md` |

The CI badge assumes the repository lives at `github.com/frankoduro1912/fir-iir-equalizer`. The handle is inferred from the author email; fix the URL if yours differs.

## Quick start

```
sudo apt install ghdl make python3-numpy python3-scipy
make test                     # unit tests, all simulations, synthesis elaboration
scripts/mutation_check.sh     # proves the tests fail on broken RTL
make wave                     # build/eq_top.ghw for GTKWave
```

## Design at a glance

```
sample_in --> [ fir4 : 4 tap, 3 clock latency ] --> [ biquad : DF1, 4 clocks/sample ] --> sample_out
                  1 sample per clock                     ready handshake, overrun flag
```

| Block | Math | Widths |
|---|---|---|
| `fir4` | `y = h0 x[n] + h1 x[n-1] + h2 x[n-2] + h3 x[n-3]` | 16x16 to 32 bit products, 34 bit sum |
| `biquad` | `y = b0 x + b1 x1 + b2 x2 - a1 y1 - a2 y2` | 16x24 to 40 bit products, 43 bit sum |
| `eq_top` | FIR then biquad | latency 7 clocks, sticky `overrun` |

Coefficients (Fs = 100 MHz / 2048 = 48.828 kHz): FIR `[1273, 15111, 15111, 1273]` in Q1.15 (DC gain exactly
1.0, -1.06 dB at 6 kHz). Biquad: +6 dB peak at 1 kHz, Q 1.0, Q2.22.
Both are generated, not hand picked: `make coeffs`.

## Repository layout

```
rtl/           VHDL: fir4, biquad, eq_top, i2s_eq_wrapper, eq_board_top,
               generated coefficient package
tb/            self checking testbenches that replay vector files
scripts/       coefficient design, bit accurate model, vector generator,
               mutation check, Vivado batch script
tests/         Python unit tests against numpy and scipy
sim/vectors/   generated cycle by cycle vectors (checked in so runs are fixed)
docs/          architecture, arithmetic spec, coefficients, verification,
               limitations, bring up
constraints/   Basys 3 pin and clock constraints, generic template
.github/       CI, PR and issue templates
```

## Documentation

- [Architecture](docs/ARCHITECTURE.md): blocks, handshakes, reset, extension paths
- [Arithmetic specification](docs/ARITHMETIC.md): formats, widths, rounding, saturation
- [Coefficients](docs/COEFFICIENTS.md): design and measured response
- [Verification](docs/VERIFICATION.md): method, coverage, results
- [Known limitations](docs/KNOWN_LIMITATIONS.md)
- [Hardware bring up](docs/BRINGUP.md)

## Interface

| Signal | Dir | Meaning |
|---|---|---|
| `clk`, `rst` | in | rising edge, synchronous active high reset |
| `sample_in`, `sample_in_valid` | in | signed 16 bit sample and its strobe |
| `sample_out`, `sample_out_valid` | out | result valid only while strobe is high |
| `overrun` | out | `eq_top`: sticky if samples arrive closer than 4 clocks |

Spacing rule: `Fclk / Fs >= 4`. Changing the sample rate means changing `FS` in
`scripts/coeff_design.py` and regenerating.

## Contributing and security

Workflow is in [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities as
described in [SECURITY.md](SECURITY.md). [Code of Conduct](CODE_OF_CONDUCT.md).
Changes are tracked in [CHANGELOG.md](CHANGELOG.md).

## License

MIT. Copyright (c) 2026 FRANK ODURO <frankoduro1912@gmail.com>. See [LICENSE](LICENSE).
