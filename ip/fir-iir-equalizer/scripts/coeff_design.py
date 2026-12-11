"""Coefficient design for the equalizer.

Single source of truth for every coefficient used by the RTL, the vector
generator and the unit tests. Run gen_coeffs.py to regenerate the VHDL package.
"""
import math

import numpy as np

FS = 100e6 / 2048.0      # 48828.125 Hz: 100 MHz clock / 2048 (I2S LRCK on Basys 3)

# ---- FIR: 4-tap Hamming-windowed sinc low-pass, Q1.15 ----
FIR_TAPS = 4
FIR_FC = 6_000.0
FIR_FRAC = 15

# ---- Biquad: RBJ cookbook, Q2.22 in a 24-bit word ----
BQ_FRAC = 22
BQ_W = 24
BQ_PEAK = dict(f0=1_000.0, q=1.0, gain_db=6.0)      # default band: +6 dB peak
BQ_LPF = dict(fc=2_000.0, q=0.7071)                 # second set, used in tests


def design_fir():
    n = np.arange(FIR_TAPS) - (FIR_TAPS - 1) / 2.0
    wc = 2.0 * FIR_FC / FS
    ideal = wc * np.sinc(wc * n)
    h = ideal * np.hamming(FIR_TAPS)
    h /= h.sum()
    q = [int(round(v * (1 << FIR_FRAC))) for v in h]
    # force the quantized sum to exactly 1.0 so DC gain is exactly 0 dB
    resid = (1 << FIR_FRAC) - sum(q)
    q[int(np.argmax(np.abs(q)))] += resid
    assert sum(q) == 1 << FIR_FRAC
    assert all(-(1 << 15) <= v < (1 << 15) for v in q)
    return list(h), q


def _norm(b, a):
    return [v / a[0] for v in b], [v / a[0] for v in a]


def rbj_peaking(f0, q, gain_db, fs=FS):
    A = 10 ** (gain_db / 40.0)
    w0 = 2 * math.pi * f0 / fs
    al = math.sin(w0) / (2 * q)
    b = [1 + al * A, -2 * math.cos(w0), 1 - al * A]
    a = [1 + al / A, -2 * math.cos(w0), 1 - al / A]
    return _norm(b, a)


def rbj_lowpass(fc, q, fs=FS):
    w0 = 2 * math.pi * fc / fs
    al = math.sin(w0) / (2 * q)
    c = math.cos(w0)
    b = [(1 - c) / 2, 1 - c, (1 - c) / 2]
    a = [1 + al, -2 * c, 1 - al]
    return _norm(b, a)


def quantize_biquad(b, a):
    """Return [b0,b1,b2,a1,a2] as Q2.22 integers (a0 normalised to 1)."""
    lim = 1 << (BQ_W - 1)
    out = []
    for v in (b[0], b[1], b[2], a[1], a[2]):
        k = int(round(v * (1 << BQ_FRAC)))
        assert -lim <= k < lim, "coefficient does not fit Q2.22"
        out.append(k)
    return out


def biquad_set(kind):
    if kind == "peak":
        b, a = rbj_peaking(**BQ_PEAK)
    else:
        b, a = rbj_lowpass(**BQ_LPF)
    return quantize_biquad(b, a)


def is_stable(a1q, a2q):
    a1 = a1q / (1 << BQ_FRAC)
    a2 = a2q / (1 << BQ_FRAC)
    return all(abs(r) < 1.0 for r in np.roots([1.0, a1, a2]))


def fir_response(hq, freqs):
    h = np.array(hq, dtype=float) / (1 << FIR_FRAC)
    out = []
    for f in freqs:
        w = 2 * math.pi * f / FS
        z = sum(h[k] * np.exp(-1j * w * k) for k in range(len(h)))
        out.append(abs(z))
    return out


def biquad_response(c, freqs):
    b0, b1, b2, a1, a2 = [v / (1 << BQ_FRAC) for v in c]
    out = []
    for f in freqs:
        w = 2 * math.pi * f / FS
        ejw = np.exp(-1j * w)
        num = b0 + b1 * ejw + b2 * ejw ** 2
        den = 1 + a1 * ejw + a2 * ejw ** 2
        out.append(abs(num / den))
    return out


if __name__ == "__main__":
    h, q = design_fir()
    print("FIR float", np.round(h, 5), "Q1.15", q)
    fr = [0, 3000, 6000, 12000, 18000, 24000]
    print("FIR |H| dB", [round(20 * math.log10(max(v, 1e-9)), 2) for v in fir_response(q, fr)])
    for k in ("peak", "lpf"):
        c = biquad_set(k)
        print(k, c, "stable", is_stable(c[3], c[4]))
