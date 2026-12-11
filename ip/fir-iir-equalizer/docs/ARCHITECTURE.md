# Architecture

## Signal path

```
                    +---------------- fir4 ----------------+     +------------- biquad -------------+
sample_in  ------>  | history -> 4 mult -> sum -> round/sat | --> | 5 mult -> sum -> round/sat (DF1) | --> sample_out
sample_in_valid --> | v0 ---------- v1 ---- v2 ----- v3     | --> | idle -> mul -> acc -> out -> idle | --> sample_out_valid
                    +---------------------------------------+     +----------------------------------+
                                       fir_out_valid ------------------> ready ---+
                                                                                  |
                                       overrun flag  <---- (fir_out_valid and not ready)
```

`eq_top` wires the two blocks together and holds the sticky `overrun` flag.

## Blocks

### fir4

Direct form, four taps, fully pipelined. One sample per clock, no back pressure.

| Stage | Registers | Work |
|---|---|---|
| 0 | `d(0..3)`, `v0` | capture the sample; history shifts only when `sample_in_valid = 1` |
| 1 | `prod(0..3)`, `v1` | four 16 x 16 signed products, 32 bits each |
| 2 | `acc`, `v2` | exact sum in 34 bits |
| 3 | `out_r`, `v3` | add 2^14, arithmetic shift right 15, saturate to 16 bits |

Tap order: `H0` multiplies the newest sample `x[n]`, `H3` multiplies `x[n-3]`.
The result for a sample is visible 3 clock edges after the edge that captured
it. `sample_out_valid` is high exactly then.

### biquad

Direct form I, `y[n] = b0 x[n] + b1 x[n-1] + b2 x[n-2] - a1 y[n-1] - a2 y[n-2]`.
The feedback needs the previous output, so samples cannot overlap. A small
state machine takes four clocks per sample:

| State | Work |
|---|---|
| IDLE | `ready = 1`; on `sample_in_valid`, shift `x` history, go to MUL |
| MUL | five products, 40 bits each |
| ACC | exact sum in 43 bits |
| OUT | round, saturate, update `y1`/`y2`, pulse `sample_out_valid`, go to IDLE |

`sample_out_valid` is a one cycle pulse 3 edges after the accepting edge.
`valid` seen while `ready = 0` is ignored.

### eq_top

FIR output feeds the biquad directly. Because the biquad needs four clocks per
sample, consecutive input samples must be at least four clocks apart. At
48.8 kHz that means any clock above 195 kHz, which every real design exceeds.
If the rule is broken, the biquad drops the sample and `overrun` goes high
until reset. Total latency is 7 edges from the FIR capture edge.

## Interfaces

| Signal | Dir | Width | Meaning |
|---|---|---|---|
| `clk` | in | 1 | rising edge active |
| `rst` | in | 1 | synchronous, active high |
| `sample_in` | in | signed 16 | input sample |
| `sample_in_valid` | in | 1 | sample on `sample_in` is new this clock |
| `sample_out` | out | signed 16 | filtered sample; only meaningful while `sample_out_valid = 1` |
| `sample_out_valid` | out | 1 | high for the cycle a result is present |
| `ready` | out | 1 | `biquad` only; high when it can take a sample |
| `overrun` | out | 1 | `eq_top` only; sticky, cleared by reset |

## Reset

Synchronous and active high. One asserted edge clears the sample history, the
biquad history, every pipeline register and every valid flag, so results that
were in flight when reset arrived never appear as output. The first sample
after reset is filtered against zero history. Reset polarity and style are
easy to change in one place per block if your system uses an asynchronous
active low reset.

## Choices and the reasons for them

- **FIR first, then IIR.** The FIR is easy to prove against a convolution. The
  biquad is added as a separate block with its own handshake instead of being
  forced into the same pipeline.
- **Biquad as sequential, not pipelined.** Feedback forces one sample per four
  clocks anyway. A time multiplexed single multiplier version would use fewer
  DSP slices and still fit audio rates; it is a good next step.
- **Direct form I.** The accumulator sees every term, so the single rounding at
  the end is the only quantisation in the loop. Direct form II has narrower
  state registers but needs extra internal headroom to avoid overflow.
- **Generics for coefficients.** They are constants after elaboration, so the
  tool can fold them. Runtime configuration is a deliberate non goal for v0.1.

## Extending it

- **More taps.** `fir4` is written for four taps to keep every width explicit.
  A parameterised version needs an adder tree or a transposed form, and its
  accumulator is `32 + ceil(log2(N))` bits.
- **More bands.** Instantiate more `biquad` blocks in series. Each runs on its
  own stage, so a chain keeps the same four clock per sample requirement.
- **Runtime coefficients.** Add a write port with double buffering, range
  check each value against 24 bits, and swap at a sample boundary while the
  block is idle. Re-run the stability check for the new set before activating
  it, since a quantised coefficient set can move the poles outside the unit
  circle.
