"""Bit-accurate, cycle-level reference models of the RTL.

These are written from the arithmetic specification (docs/ARITHMETIC.md), not
transcribed from the VHDL. Every step() call is one rising clock edge and
returns what the DUT outputs show right after that edge.
"""

INT16_MIN, INT16_MAX = -(1 << 15), (1 << 15) - 1


def round_sat(acc, frac, out_bits=16):
    """Round half up, drop `frac` fractional bits, saturate to out_bits."""
    hi = (1 << (out_bits - 1)) - 1
    lo = -(1 << (out_bits - 1))
    scaled = (acc + (1 << (frac - 1))) >> frac      # python >> is arithmetic
    return max(lo, min(hi, scaled))


class Fir4Model:
    """Direct-form FIR, 4 clock edges from input capture to visible output."""
    DEPTH = 4

    def __init__(self, h, frac=15):
        self.h = list(h)
        self.frac = frac
        self.reset()

    def reset(self):
        self.hist = [0] * len(self.h)
        self.pipe = [(0, 0)] * self.DEPTH

    def step(self, rst, valid, x):
        if rst:
            self.reset()
            return (0, 0)
        if valid:
            assert INT16_MIN <= x <= INT16_MAX
            self.hist = [x] + self.hist[:-1]
            acc = sum(hk * xk for hk, xk in zip(self.h, self.hist))
            entry = (1, round_sat(acc, self.frac))
        else:
            entry = (0, 0)
        self.pipe = [entry] + self.pipe[: self.DEPTH - 1]
        return self.pipe[-1]


class BiquadModel:
    """Direct form I, one sample per 4 clocks, ready low while busy.

    step() returns (ready, out_valid, out) as seen right after the edge.
    """

    def __init__(self, b0, b1, b2, a1, a2, frac=22):
        self.c = (b0, b1, b2, a1, a2)
        self.frac = frac
        self.reset()

    def reset(self):
        self.x1 = self.x2 = self.y1 = self.y2 = 0
        self.phase = 0
        self.pending = 0

    def step(self, rst, valid, x):
        if rst:
            self.reset()
            return (1, 0, 0)
        b0, b1, b2, a1, a2 = self.c
        out_valid, out = 0, 0
        if self.phase == 0:
            if valid:
                assert INT16_MIN <= x <= INT16_MAX
                acc = (b0 * x + b1 * self.x1 + b2 * self.x2
                       - a1 * self.y1 - a2 * self.y2)
                y = round_sat(acc, self.frac)
                self.x2, self.x1 = self.x1, x
                self.y2, self.y1 = self.y1, y
                self.pending = y
                self.phase = 1
        elif self.phase == 3:
            out_valid, out = 1, self.pending
            self.phase = 0
        else:
            self.phase += 1
        return (1 if self.phase == 0 else 0, out_valid, out)


class EqTopModel:
    """FIR low-pass followed by one biquad band, with the sticky overrun flag."""

    def __init__(self, h, bq, fir_frac=15, bq_frac=22, headroom=0):
        self.headroom = headroom
        self.fir = Fir4Model(h, fir_frac)
        self.bq = BiquadModel(*bq, frac=bq_frac)
        self.reset()

    def reset(self):
        self.fir.reset()
        self.bq.reset()
        self.prev = (0, 0)
        self.overrun = 0

    def step(self, rst, valid, x):
        if rst:
            self.reset()
            return (0, 0, 0)
        busy = self.bq.phase != 0
        if self.prev[0] and busy:
            self.overrun = 1
        _, ov, o = self.bq.step(0, self.prev[0], self.prev[1])
        self.prev = self.fir.step(0, valid, x >> self.headroom)
        return (ov, o, self.overrun)
