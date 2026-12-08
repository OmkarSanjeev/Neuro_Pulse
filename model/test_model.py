"""Unit tests for the NeuroPulse model.  Run:  python -m unittest -v test_model

The first test replays the sequence of Driver_armdrift/simulation/rtl/
tb_neuropulse_rtl.sv against the model, so the model is checked against the
same expectations the RTL testbench enforces.
"""
import math
import unittest
import numpy as np
from neuropulse_model import (IntervalAnalyzer, PulsePipeline, NLMSFilter, ArmDriftTest,
                              tilt_cordic, risk_fusion, HIGH, LOW, CONFIRMING, to_float)
import synth


class IntervalAnalyzerVsTestbench(unittest.TestCase):
    def test_tb_neuropulse_rtl_sequence(self):
        a = IntervalAnalyzer()
        def beat(ms):
            a.tick(ms); a.peak()
        def expect(rr, bpm):
            self.assertEqual((a.rr_ms, a.bpm), (rr, bpm))
        beat(100)
        beat(800);  expect(800, 0)            # BPM waits for three intervals
        beat(1000); expect(1000, 0)
        beat(1000); expect(1000, 60)          # median of 800, 1000, 1000
        for _ in range(10): beat(1000)
        self.assertTrue(a.ready and not a.pending)
        self.assertEqual((a.pulse_risk, a.irr_x10), (0, 0))
        beat(600);  expect(600, 60)           # one early beat does not move BPM
        for _ in range(5 + 8): beat(1000)
        for i in range(10): beat(1000 if i % 2 else 700)
        self.assertTrue(a.pending and not a.ready)
        self.assertEqual((a.pulse_risk, a.irr_x10), (0, 1000))
        a.tick(10100)                          # 10 s confirmation
        self.assertEqual(a.pulse_risk, 2)
        self.assertTrue(a.ready and not a.pending)
        a.tick(100); a.peak()                  # long gap re-anchors
        expect(0, 0)
        self.assertEqual(a.pulse_risk, 0)
        self.assertFalse(a.ready)
        beat(800); beat(800); beat(800); expect(800, 75)
        beat(300); expect(800, 75)             # rejected, timer keeps running
        beat(500); expect(800, 75)             # 300 + 500 = 800 ms accepted
        beat(1500); expect(800, 75)            # one missed beat keeps BPM
        beat(1500); expect(0, 0)               # two long gaps clear it
        beat(800); beat(800); beat(800); expect(800, 75)
        a.tick(4100); expect(0, 0)             # beats stop -> timeout


class Blocks(unittest.TestCase):
    def test_tilt_cordic_matches_tb(self):
        for ax, az, deg in ((0, 16384, 0), (16384, 0, 90), (11585, 11585, 45)):
            self.assertLessEqual(abs(tilt_cordic(ax, 0, az) - deg * 256), 128)

    def test_irregularity_needs_nine_intervals(self):
        a = IntervalAnalyzer()
        a.tick(0); a.peak()
        shown = None
        for k in range(1, 12):
            a.tick(800 if k % 2 else 1000); a.peak()
            if a.irr_x10 and shown is None:
                shown = k
        self.assertEqual(shown, 9)             # 9 intervals -> 8 comparisons

    def test_rr_gate(self):
        a = IntervalAnalyzer()
        a.tick(0); a.peak()
        a.tick(450); a.peak()                  # < 500 ms ignored
        self.assertEqual(a.rr_ms, 0)
        a.tick(400); a.peak()                  # 850 ms since the anchor: accepted
        self.assertEqual(a.rr_ms, 850)

    def test_fusion_priority(self):
        self.assertEqual(risk_fusion(0, True, False, True, True), (HIGH, True))   # arm flag wins
        self.assertEqual(risk_fusion(0, False, True, False, False), (CONFIRMING, False))
        self.assertEqual(risk_fusion(1, True, False, False, False), (1, True))
        self.assertEqual(risk_fusion(0, False, False, False, False), (LOW, False))

    def test_nlms_cancels_known_path(self):
        rng = np.random.default_rng(0)
        f = NLMSFilter()
        x = (rng.normal(0, 512, 4000)).astype(int)
        path = np.array([0.5, 0.25, -0.1, 0.05])
        d = np.convolve(x, path)[:len(x)].astype(int)
        e = [f.step(int(di), int(xi)) for di, xi in zip(d, x)]
        self.assertLess(np.std(e[-500:]), 0.2 * np.std(d[-500:]))


class ArmDrift(unittest.TestCase):
    def _run(self, l, r, **kw):
        gl, gr = synth.gyro_arm_pair(14.0, left_drift_dps=l, right_drift_dps=r, drift_start_s=3.0, **kw)
        a = ArmDriftTest(); a.start()
        for x, y in zip(gl, gr):
            a.step(int(x), int(y))
        return a

    def test_steady(self):
        a = self._run(0, 0); self.assertTrue(a.complete); self.assertFalse(a.drift_flag)

    def test_one_arm_sinks(self):
        a = self._run(1.0, 0); self.assertTrue(a.drift_flag)
        self.assertAlmostEqual(to_float(a.left_angle), 8.73, delta=0.3)

    def test_scale_1_dps_for_10_s_is_about_10_deg(self):
        gl = np.full(600, 131 * 1 + 40); gr = np.full(600, 40)
        a = ArmDriftTest(); a.start()
        # first 90 samples (settle + calibration) still: bias only
        for i in range(600):
            l = 40 if i < 90 else 40 + 131
            a.step(l, 40)
        self.assertAlmostEqual(to_float(a.left_angle), 10.0, delta=0.2)

    def test_moving_during_calibration_faults(self):
        a = ArmDriftTest(); a.start()
        rng = np.random.default_rng(1)
        for _ in range(2000):
            a.step(int(rng.integers(-3000, 3000)), 0)
            if a.stage == a.MOVED: break
        self.assertEqual(a.stage, a.MOVED)

    def test_sensor_fault(self):
        a = ArmDriftTest(); a.start()
        a.step(0, 0, sensors_ok=False)
        self.assertEqual(a.stage, a.FAULT)
        self.assertFalse(a.drift_flag)


class Pipeline(unittest.TestCase):
    def test_lms_reduces_hr_error_under_motion(self):
        rec = synth.make_recording(asr=2.0, sigma_x=1.0, bpm=72)
        def err(**kw):
            outs = PulsePipeline(**kw).run(rec["ir"], rec["accel_z"])
            v = [abs(o.bpm - 72) for o in outs if o.t_ms >= 10000 and o.bpm]
            return np.mean(v)
        self.assertLess(err(), 0.5 * err(use_lms=False))

    def test_clean_regular_pulse_reads_correct_bpm_and_low_risk(self):
        rec = synth.make_recording(asr=0.0, bpm=72, noise_units=0.2)
        outs = PulsePipeline().run(rec["ir"], rec["accel_z"])
        last = outs[-1]
        self.assertAlmostEqual(last.bpm, 72, delta=3)
        self.assertEqual((last.overall_risk, last.overall_valid), (LOW, True))

    def test_af_like_raises_risk(self):
        rr = synth.rr_af_like(70, 0.8, 0.30)
        bt = synth.beat_times_from_rr(rr)
        rec = synth.make_recording(duration=float(bt[-1]) + 1, beat_times=bt, asr=0.0, noise_units=0.2)
        outs = PulsePipeline().run(rec["ir"], rec["accel_z"])
        self.assertGreaterEqual(max(o.overall_risk for o in outs if o.overall_valid), 1)

    def test_finger_removal_clears_everything(self):
        rec = synth.make_recording(asr=0.0, bpm=72)
        ir = rec["ir"].copy(); ir[3000:3100] = 0          # finger lifted for 1 s
        outs = PulsePipeline().run(ir, rec["accel_z"])
        self.assertGreater(outs[2999].bpm, 0)
        self.assertEqual(outs[3050].bpm, 0)
        self.assertEqual(outs[3050].finger, False)


if __name__ == "__main__":
    unittest.main()
