# Arithmetic Specification

Everything in the RTL and in `scripts/dsp_model.py` follows this document.

## Number formats

| Quantity | Format | Integer range |
|---|---|---|
| Samples | signed 16 bit, 15 fractional bits (Q1.15) | -32768 to 32767 |
| FIR coefficients | signed 16 bit, Q1.15 | -32768 to 32767 |
| Biquad coefficients | signed 24 bit, Q2.22 (range -2 to just under 2) | -8388608 to 8388607 |

The hardware only sees integers. Reading a sample as audio in the range -1 to
1 is a convention for whatever sits upstream and downstream.

## FIR (`fir4`)

Product: 16 x 16 signed gives at most (-32768)(-32768) = 2^30, which fits in
32 signed bits.

Sum: four terms of magnitude up to 2^30 can reach 4 x 2^30 = 2^32. A 33 bit
signed value tops out at 2^32 - 1, so 34 bits are needed to be exact in every
case. That worst case needs all four coefficients and all four samples at
-32768. It is not a realistic filter, but it is reachable through the generics,
so the width is not reduced. A vector set (`fir4_neg`) drives exactly this
case, and the mutation check confirms a 33 bit accumulator is caught.

Output: `y = (acc + 2^14) >> 15`, then clamp to [-32768, 32767].

## Biquad (`biquad`)

Product: 16 bit sample x 24 bit coefficient gives 40 bits.

Sum: five terms, `ceil(log2 5) = 3` extra bits, so 43 bits. Feedback terms are
subtracted.

Output: `y = (acc + 2^21) >> 22`, clamp to 16 bits. The clamped value is stored
as `y[n-1]`, so saturation is part of the loop and the filter does not carry a
hidden larger state.

## Rounding

Round half up: add half an LSB, then arithmetic shift right (floor). Ties go
toward positive infinity: +0.5 rounds to 1, -0.5 rounds to 0. `numeric_std`
`shift_right` on a `signed` value is an arithmetic shift, and Python's `>>` on
integers is also arithmetic, so the RTL and the model agree bit for bit. A
plain shift without the bias would truncate toward negative infinity instead,
which adds a half LSB of negative DC offset; the mutation check confirms the
bias cannot be dropped unnoticed.

## Saturation

The comparison against 32767 and -32768 is done on the full width scaled
value before narrowing. Narrowing is only done by `resize` after that check.
Nothing casts a wide value straight to 16 bits.

## DC gain and headroom

The FIR coefficients sum to exactly 32768, so DC gain is exactly 1.0. Because
all four coefficients are positive, the output magnitude never exceeds the
input magnitude and the FIR does not saturate in normal use. Saturation is
still implemented and tested because the generics allow other coefficient sets.

The default biquad has +6 dB of peak gain, so a full scale tone near 1 kHz
would saturate. `eq_top` therefore shifts the input right by `HEADROOM_SHIFT`
bits (default 1, range 0 to 3) before the FIR. One bit costs 6 dB of input
resolution and leaves the +6 dB band at unity overall. Set it to 0 to recover
full resolution when the program material or band gain allows. A test shows
the default is clean and shift 0 clips.

## Biquad rounding noise

Because the rounded 16 bit output is fed back, the difference between this
filter and an ideal floating point filter with the same coefficients is the
rounding error (at most half an LSB) passed through `1 / A(z)`. The hard bound
is `0.5 * sum |g[n]|` where `g` is the impulse response of `1 / A(z)`:

| Coefficient set | Worst case bound |
|---|---|
| Peaking, 1 kHz, +6 dB | 57.5 LSB |
| Low pass, 2 kHz | 9.5 LSB |

`tests/test_dsp_model.py` asserts the observed error on a 700 Hz tone stays
inside the bound. For high quality audio at low frequencies, widen the state
or add error feedback (noise shaping); see `docs/KNOWN_LIMITATIONS.md`.
