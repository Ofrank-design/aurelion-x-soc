"""Generate cycle-accurate test vectors from the reference models.

Each line of a vector file is one clock cycle:
  fir4    : rst valid sample | exp_valid exp_out
  biquad  : rst valid sample | exp_ready exp_valid exp_out
  eq_top  : rst valid sample | exp_valid exp_out exp_overrun
Inputs are applied before the rising edge; expected values are what the DUT
shows right after that edge. exp_out is only compared when exp_valid = 1.
"""
import math
import os
import random

import coeff_design as cd
import dsp_model as dm

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VEC = os.path.join(ROOT, "sim", "vectors")
SEED = 20261029
FULL = 32767

FIR_SAT = [32767] * 4
FIR_MIX = [-32768, 32767, -32768, 32767]
FIR_ASYM = [12000, -9000, 5000, 1234]      # asymmetric: exposes tap-order mistakes
FIR_NEG = [-32768] * 4                      # worst case: four products of +2**30 sum to 2**32


def sine(n, f, amp=0.8):
    return [int(round(amp * FULL * math.sin(2 * math.pi * f * i / cd.FS)))
            for i in range(n)]


def stream(samples, gap=0):
    """Valid samples separated by `gap` idle cycles."""
    out = []
    for s in samples:
        out.append((0, 1, s))
        out.extend([(0, 0, 0)] * gap)
    return out


def idle(n):
    return [(0, 0, 0)] * n


def reset(n=2):
    return [(1, 0, 0)] * n


def fir_stimulus():
    rnd = random.Random(SEED)
    s = reset(3)
    s += stream([FULL] + [0] * 9)                       # impulse
    s += stream([-32768] + [0] * 9)                     # negative full-scale impulse
    s += stream([0] * 4 + [10000] * 14)                 # step then DC
    s += stream([FULL, -32768] * 10)                    # alternating extremes
    s += stream([FULL] * 12) + stream([-32768] * 12)    # rails
    s += stream([1, -1, 2, -2, 0, 0, 0, 0, 0])          # small values
    s += stream(sine(300, 1000)) + stream(sine(300, 18000))   # passband, stopband
    s += stream(sine(80, 5000, amp=1.0))
    s += idle(6)
    # valid gaps: a short pattern must give the same outputs as a gapless one
    s += stream([1000, 2000, 3000, 4000, 5000], gap=3)
    s += reset(2)
    s += stream([FULL, FULL, FULL]) + reset(1) + stream([5, 6, 7, 8, 9, 10])
    # randomised with random gaps and rare resets
    for _ in range(3000):
        r = rnd.random()
        if r < 0.002:
            s.append((1, rnd.randint(0, 1), rnd.randint(-32768, FULL)))
        elif r < 0.30:
            s.append((0, 0, rnd.randint(-32768, FULL)))   # invalid, garbage data
        else:
            s.append((0, 1, rnd.randint(-32768, FULL)))
    s += idle(8)
    return s


def biquad_stimulus():
    rnd = random.Random(SEED + 1)
    s = reset(3)
    s += stream([FULL] + [0] * 40, gap=4)
    s += stream([0] * 3 + [12000] * 60, gap=4)
    s += stream(sine(240, 1000), gap=4)
    s += stream(sine(240, 8000, amp=1.0), gap=4)
    s += stream([FULL, -32768] * 30, gap=4)
    s += stream([FULL] * 40, gap=4)
    s += idle(6)
    # valid pulses while busy must be ignored
    for _ in range(40):
        s += [(0, 1, rnd.randint(-32768, FULL))] * rnd.randint(1, 3)
        s += idle(rnd.randint(0, 6))
    # reset during computation
    s += stream([20000], gap=1) + reset(1) + stream([100, 200, 300], gap=5)
    s += stream([FULL]) + idle(2) + reset(2) + stream([1, 2, 3], gap=5)
    for _ in range(3000):
        r = rnd.random()
        if r < 0.002:
            s.append((1, rnd.randint(0, 1), rnd.randint(-32768, FULL)))
        elif r < 0.5:
            s.append((0, 0, rnd.randint(-32768, FULL)))
        else:
            s.append((0, 1, rnd.randint(-32768, FULL)))
    s += idle(10)
    return s


def top_stimulus():
    rnd = random.Random(SEED + 2)
    s = reset(3)
    s += stream([FULL] + [0] * 30, gap=7)
    s += stream([0] * 3 + [9000] * 40, gap=7)
    s += stream(sine(300, 1000), gap=7)
    s += stream(sine(300, 15000), gap=7)
    s += stream([FULL, -32768] * 20, gap=7)
    s += idle(12)
    # contract violation: consecutive samples; overrun must set and stay set
    s += stream([1000, 2000, 3000, 4000, 5000, 6000]) + idle(12)
    s += stream([100, 200], gap=7)
    s += reset(1)                                  # clears overrun
    s += stream(sine(100, 2000), gap=7)
    s += stream([30000], gap=2) + reset(1) + stream([5000] * 6, gap=7)  # reset in flight
    for _ in range(500):
        s += stream([rnd.randint(-32768, FULL)], gap=rnd.randint(4, 9))
    s += idle(16)
    return s


def write(name, stim, model, cols):
    path = os.path.join(VEC, name)
    n_valid = 0
    with open(path, "w") as f:
        for r, v, x in stim:
            res = model.step(r, v, x)
            if cols == "fir" or cols == "top":
                n_valid += res[0]
            else:
                n_valid += res[1]
            f.write(" ".join(str(int(t)) for t in (r, v, x) + tuple(res)) + "\n")
    print(f"{name}: {len(stim)} cycles, {n_valid} checked outputs")


def main():
    os.makedirs(VEC, exist_ok=True)
    _, hq = cd.design_fir()
    peak, lpf = cd.biquad_set("peak"), cd.biquad_set("lpf")

    write("fir4_main.txt", fir_stimulus(), dm.Fir4Model(hq), "fir")
    write("fir4_sat.txt", fir_stimulus(), dm.Fir4Model(FIR_SAT), "fir")
    write("fir4_mix.txt", fir_stimulus(), dm.Fir4Model(FIR_MIX), "fir")
    write("fir4_asym.txt", fir_stimulus(), dm.Fir4Model(FIR_ASYM), "fir")
    write("fir4_neg.txt", fir_stimulus(), dm.Fir4Model(FIR_NEG), "fir")
    write("biquad_peak.txt", biquad_stimulus(), dm.BiquadModel(*peak), "bq")
    write("biquad_lpf.txt", biquad_stimulus(), dm.BiquadModel(*lpf), "bq")
    write("eq_top.txt", top_stimulus(), dm.EqTopModel(hq, peak, headroom=1), "top")

    def g(names, vals):
        return " ".join(f"-g{n}={v}" for n, v in zip(names, vals))

    with open(os.path.join(VEC, "params.mk"), "w") as f:
        f.write("# Generated by scripts/gen_vectors.py\n")
        f.write("FIR_SAT_G := " + g(["H0", "H1", "H2", "H3"], FIR_SAT) + "\n")
        f.write("FIR_MIX_G := " + g(["H0", "H1", "H2", "H3"], FIR_MIX) + "\n")
        f.write("FIR_ASYM_G := " + g(["H0", "H1", "H2", "H3"], FIR_ASYM) + "\n")
        f.write("FIR_NEG_G := " + g(["H0", "H1", "H2", "H3"], FIR_NEG) + "\n")
        f.write("BQ_LPF_G := " + g(["B0", "B1", "B2", "A1", "A2"], lpf) + "\n")


if __name__ == "__main__":
    main()
