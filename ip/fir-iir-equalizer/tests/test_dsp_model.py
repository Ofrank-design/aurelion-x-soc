"""Independent checks of the reference models and coefficient design.

The models are compared against floating-point DSP (numpy/scipy), which does
not share any code with them, so an arithmetic mistake in the model shows up
here rather than only as a matching mistake in both model and RTL.
"""
import math
import os
import random
import re
import sys
import unittest

import numpy as np
from scipy.signal import lfilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))

import coeff_design as cd          # noqa: E402
import dsp_model as dm             # noqa: E402

_, HQ = cd.design_fir()
PEAK = cd.biquad_set("peak")
LPF = cd.biquad_set("lpf")


def run_fir(model, xs, gap=0):
    out = []
    for x in xs:
        r = model.step(0, 1, x)
        if r[0]:
            out.append(r[1])
        for _ in range(gap):
            r = model.step(0, 0, 0)
            if r[0]:
                out.append(r[1])
    for _ in range(model.DEPTH + 2):
        r = model.step(0, 0, 0)
        if r[0]:
            out.append(r[1])
    return out


def run_bq(model, xs, spacing=6):
    out = []
    for x in xs:
        _, v, o = model.step(0, 1, x)
        if v:
            out.append(o)
        for _ in range(spacing - 1):
            _, v, o = model.step(0, 0, 0)
            if v:
                out.append(o)
    for _ in range(8):
        _, v, o = model.step(0, 0, 0)
        if v:
            out.append(o)
    return out


class CoefficientTests(unittest.TestCase):
    def test_fir_dc_gain_is_exactly_one(self):
        self.assertEqual(sum(HQ), 1 << 15)

    def test_fir_is_symmetric_and_fits_16_bits(self):
        self.assertEqual(HQ, HQ[::-1])
        self.assertTrue(all(-32768 <= h <= 32767 for h in HQ))

    def test_fir_response_shape(self):
        db = lambda v: 20 * math.log10(v)  # noqa: E731
        r = cd.fir_response(HQ, [0, 6000, 18000])
        self.assertAlmostEqual(db(r[0]), 0.0, places=6)
        self.assertGreater(db(r[1]), -1.5)           # about -1.1 dB at fc
        self.assertLess(db(r[2]), -10.0)             # about -11 dB at 18 kHz

    def test_biquad_coefficients_stable_and_in_range(self):
        for c in (PEAK, LPF):
            self.assertTrue(cd.is_stable(c[3], c[4]))
            self.assertTrue(all(-(1 << 23) <= v < (1 << 23) for v in c))

    def test_vhdl_package_matches_design(self):
        with open(os.path.join(ROOT, "rtl", "eq_coeffs_pkg.vhd")) as fh:
            txt = fh.read()
        vals = {k: int(v) for k, v in re.findall(r"constant (\w+) : integer := (-?\d+);", txt)}
        self.assertEqual([vals[f"FIR_H{i}"] for i in range(4)], HQ)
        self.assertEqual([vals[k] for k in ("BQ_B0", "BQ_B1", "BQ_B2", "BQ_A1", "BQ_A2")], PEAK)


class FirModelTests(unittest.TestCase):
    def test_round_sat_edges(self):
        self.assertEqual(dm.round_sat(16384, 15), 1)       # exactly half rounds up
        self.assertEqual(dm.round_sat(16383, 15), 0)
        self.assertEqual(dm.round_sat(-16384, 15), 0)      # -0.5 rounds toward +inf
        self.assertEqual(dm.round_sat(-16385, 15), -1)
        self.assertEqual(dm.round_sat(1 << 40, 15), 32767)
        self.assertEqual(dm.round_sat(-(1 << 40), 15), -32768)

    def test_impulse_response_is_the_coefficients_in_order(self):
        asym = [12000, -9000, 5000, 1234]
        out = run_fir(dm.Fir4Model(asym), [16384, 0, 0, 0, 0, 0])
        self.assertEqual(out[:4], [h // 2 for h in asym])   # 16384 / 32768 = 1/2, all even
        self.assertEqual(out[4:], [0, 0])

    def test_constant_input_gives_dc_gain(self):
        out = run_fir(dm.Fir4Model(HQ), [10000] * 20)
        self.assertEqual(out[3:], [10000] * (len(out) - 3))

    def test_matches_float_convolution_within_one_lsb(self):
        rnd = random.Random(7)
        xs = [rnd.randint(-32768, 32767) for _ in range(2000)]
        got = np.array(run_fir(dm.Fir4Model(HQ), xs))
        ref = np.convolve(xs, np.array(HQ) / 32768.0)[: len(xs)]
        ref = np.clip(ref, -32768, 32767)
        self.assertLessEqual(np.max(np.abs(got - ref)), 1.0)

    def test_saturation_both_rails(self):
        out = run_fir(dm.Fir4Model([32767] * 4), [32767] * 8 + [-32768] * 8)
        self.assertEqual(out[3], 32767)
        self.assertEqual(out[-1], -32768)

    def test_worst_case_sum_needs_34_bits(self):
        acc = 4 * (-32768) * (-32768)
        self.assertEqual(acc, 1 << 32)
        self.assertGreater(acc, (1 << 32) - 1)              # does not fit a 33-bit signed value
        self.assertEqual(dm.round_sat(acc, 15), 32767)

    def test_gaps_do_not_change_the_output_stream(self):
        rnd = random.Random(3)
        xs = [rnd.randint(-32768, 32767) for _ in range(200)]
        self.assertEqual(run_fir(dm.Fir4Model(HQ), xs), run_fir(dm.Fir4Model(HQ), xs, gap=3))

    def test_reset_clears_history_and_flushes_pipeline(self):
        m = dm.Fir4Model(HQ)
        for x in (1000, 2000, 3000):
            m.step(0, 1, x)
        self.assertEqual(m.step(1, 0, 0), (0, 0))
        out = run_fir(m, [32767, 0, 0, 0])
        self.assertEqual(out[0], round(HQ[0] * 32767 / 32768))   # zero-history start

    def test_passband_gain_matches_analytic_response(self):
        for f in (500, 1000, 3000):
            xs = [int(round(10000 * math.sin(2 * math.pi * f * n / cd.FS))) for n in range(1200)]
            y = np.array(run_fir(dm.Fir4Model(HQ), xs), dtype=float)
            gain = np.sqrt(np.mean(y[200:] ** 2) / np.mean(np.array(xs[200:len(y)]) ** 2))
            self.assertAlmostEqual(gain, cd.fir_response(HQ, [f])[0], delta=0.01)


class BiquadModelTests(unittest.TestCase):
    def test_peak_gain_at_centre_frequency(self):
        f0 = cd.BQ_PEAK["f0"]
        xs = [int(round(6000 * math.sin(2 * math.pi * f0 * n / cd.FS))) for n in range(4000)]
        y = np.array(run_bq(dm.BiquadModel(*PEAK), xs), dtype=float)
        gain = np.sqrt(np.mean(y[1000:] ** 2) / np.mean(np.array(xs[1000:len(y)]) ** 2))
        self.assertAlmostEqual(20 * math.log10(gain), cd.BQ_PEAK["gain_db"], delta=0.1)

    def test_tracks_float_filter_within_rounding_noise_bound(self):
        # The 16-bit result is fed back, so the only difference from the ideal
        # filter is the output rounding error e[n] (|e| <= 0.5 LSB) passed through
        # 1/A(z). That gives a hard bound of 0.5 * sum|g|, g = impulse response of 1/A.
        for c in (PEAK, LPF):
            xs = [int(round(8000 * math.sin(2 * math.pi * 700 * n / cd.FS))) for n in range(3000)]
            got = np.array(run_bq(dm.BiquadModel(*c), xs), dtype=float)
            b = [v / (1 << 22) for v in c[:3]]
            a = [1.0, c[3] / (1 << 22), c[4] / (1 << 22)]
            ref = lfilter(b, a, xs)[: len(got)]
            g = lfilter([1.0], a, np.r_[1.0, np.zeros(20000)])
            bound = 0.5 * np.sum(np.abs(g)) + 1e-6
            self.assertLessEqual(np.max(np.abs(got - ref)), bound)

    def test_busy_cycles_ignore_input(self):
        m = dm.BiquadModel(*PEAK)
        m.step(0, 1, 1000)
        _, v, _ = m.step(0, 1, 30000)          # accepted nothing: phase 1 -> 2
        self.assertEqual(v, 0)
        ref = dm.BiquadModel(*PEAK)
        ref_out = run_bq(ref, [1000])
        got = []
        for _ in range(6):
            _, v, o = m.step(0, 1, 30000)
            if v:
                got.append(o)
        self.assertEqual(got[:1], ref_out)

    def test_saturates_instead_of_wrapping(self):
        out = run_bq(dm.BiquadModel(*PEAK), [32767, -32768] * 100)
        self.assertTrue(all(-32768 <= v <= 32767 for v in out))
        self.assertIn(32767, out)


class TopModelTests(unittest.TestCase):
    def test_spaced_samples_never_overrun(self):
        m = dm.EqTopModel(HQ, PEAK)
        for i in range(400):
            m.step(0, 1, (i * 977) % 20000 - 10000)
            for _ in range(7):
                m.step(0, 0, 0)
        self.assertEqual(m.overrun, 0)

    def test_back_to_back_samples_set_sticky_overrun_until_reset(self):
        m = dm.EqTopModel(HQ, PEAK)
        for i in range(6):
            m.step(0, 1, 1000 * i)
        for _ in range(20):
            m.step(0, 0, 0)
        self.assertEqual(m.overrun, 1)
        m.step(1, 0, 0)
        self.assertEqual(m.overrun, 0)

    def _sine_through_top(self, headroom):
        m = dm.EqTopModel(HQ, PEAK, headroom=headroom)
        outs = []
        for n in range(2000):
            x = int(round(32767 * math.sin(2 * math.pi * 1000.0 * n / cd.FS)))
            r = m.step(0, 1, x)
            outs.append(r)
            for _ in range(7):
                outs.append(m.step(0, 0, 0))
        return [o for v, o, _ in outs if v]

    def test_full_scale_1khz_clips_without_headroom(self):
        out = self._sine_through_top(0)
        self.assertTrue(any(v in (32767, -32768) for v in out))

    def test_full_scale_1khz_is_clean_with_one_bit_headroom(self):
        out = self._sine_through_top(1)
        self.assertFalse(any(v in (32767, -32768) for v in out))
        self.assertGreater(max(out), 30000)


if __name__ == "__main__":
    unittest.main()
