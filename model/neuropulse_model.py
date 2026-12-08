"""
NeuroPulse bit-level Python model of the processing pipeline in
Driver_armdrift/ (lms_adaptive_filter.v + de2_115_neuropulse_top.v).

Blocks, in signal order (module name in the RTL in brackets):

    IR sample --> finger test + baseline removal + x8 Q8.8 scaling   [stroke_screen_top]
    accel Z   --> baseline removal + x8 Q8.8 scaling                 [stroke_screen_top]
    both      --> 4-tap normalised LMS                               [lms_adaptive_filter]
              --> 8-sample moving average                            [ppg_smoother]
              --> adaptive-threshold peak detector                   [ppg_peak_detector]
              --> RR gate, median BPM, irregularity score, risk      [pulse_interval_analyzer]
    gyro L/R  --> two-arm drift test                                 [arm_drift_test]
    accel XYZ --> 12-step CORDIC tilt                                [tilt_cordic]
    all       --> risk fusion                                        [risk_fusion_engine]

All arithmetic uses Python integers with the same widths, saturation, floor
(arithmetic-shift) rounding and reset behaviour as the RTL.  Timing that the RTL
takes from the 50 MHz clock (the millisecond timer and the 10 s risk-confirmation
timer) is derived here from the sample index (1 sample = 1000/fs_hz ms), and the
few-clock pipeline latencies between blocks are collapsed to zero.  Not modelled:
I2C, UART, LCD.

Educational, non-diagnostic prototype.  Thresholds (20 %, 45 %, 5 degrees) are
bench parameters, not clinical cut-offs.
"""
from dataclasses import dataclass, field
from typing import List, Optional
import math

# ---------------------------------------------------------------- helpers
def sat(v: int, bits: int) -> int:
    hi, lo = (1 << (bits - 1)) - 1, -(1 << (bits - 1))
    return hi if v > hi else lo if v < lo else v

def q88(x: float) -> int:
    return int(round(x * 256))

def to_float(q: int) -> float:
    return q / 256.0

LOW, MODERATE, HIGH, CONFIRMING = 0, 1, 2, 3
RISK_NAMES = {0: "LOW", 1: "MODERATE", 2: "HIGH", 3: "CONFIRMING"}


# ---------------------------------------------------------------- LMS
class NLMSFilter:
    """lms_adaptive_filter: serial shift-normalised LMS, signed Q8.8 in/out.

    mu = 2**-MU_SHIFT; the step is divided by the reference power rounded up to
    a power of two; weights carry WEIGHT_EXTRA extra fraction bits.
    """
    def __init__(self, taps=4, mu_shift=6, weight_extra=16, frac_bits=8,
                 epsilon=1048576, data_width=16):
        self.taps, self.mu_shift = taps, mu_shift
        self.wx, self.fb, self.eps, self.dw = weight_extra, frac_bits, epsilon, data_width
        self.ref_line = [0] * taps
        self.weights = [0] * taps           # width = data_width + weight_extra
        self.sat_count = 0

    def step(self, desired: int, reference: int) -> int:
        self.ref_line = [reference] + self.ref_line[:-1]
        acc, power = 0, self.eps
        for i in range(self.taps):
            w_q88 = self.weights[i] >> self.wx          # top 16 bits, floor
            acc += w_q88 * self.ref_line[i]
            power += self.ref_line[i] * self.ref_line[i]
        e_wide = desired - (acc >> self.fb)
        e = sat(e_wide, self.dw)
        if e != e_wide:
            self.sat_count += 1
        shift = power.bit_length() + self.mu_shift - self.fb - self.wx
        for i in range(self.taps):
            upd = (e * self.ref_line[i]) >> shift if shift >= 0 else (e * self.ref_line[i]) << -shift
            self.weights[i] = sat(self.weights[i] + upd, self.dw + self.wx)
        return e


class FixedLMS(NLMSFilter):
    """The paper's earlier fixed-step LMS (w += mu*e*x, mu = 2**-7, saturated
    Q8.8 weights, truncating update), kept for comparison studies."""
    def __init__(self, taps=4, mu_shift=7):
        super().__init__(taps=taps, mu_shift=mu_shift, weight_extra=0)

    def step(self, desired, reference):
        self.ref_line = [reference] + self.ref_line[:-1]
        acc = sum(w * x for w, x in zip(self.weights, self.ref_line))
        e_wide = desired - (acc >> 8)
        e = sat(e_wide, 16)
        self.sat_count += int(e != e_wide)
        self.weights = [sat(w + ((e * x) >> (8 + self.mu_shift)), 16)
                        for w, x in zip(self.weights, self.ref_line)]
        return e


# ---------------------------------------------------------------- smoother
class Smoother:
    """ppg_smoother: 8-sample moving average, output = sum >> 3 (floor)."""
    def __init__(self):
        self.reset()
    def reset(self):
        self.hist, self.sum = [0] * 8, 0
    def step(self, x: int) -> int:
        self.sum += x - self.hist[7]
        self.hist = [x] + self.hist[:7]
        return self.sum >> 3


# ---------------------------------------------------------------- peak detector
class PeakDetector:
    """ppg_peak_detector: local maximum above max(env/2, PEAK_THRESHOLD),
    re-armed below REARM_THRESHOLD, with a sample lockout."""
    def __init__(self, peak_threshold=768, rearm=384, min_distance=40):
        self.pt, self.rearm, self.md = peak_threshold, rearm, min_distance
        self.reset()
    def reset(self):
        self.prev = self.prev2 = 0
        self.lockout, self.armed, self.env = 0, True, 0
    def step(self, x: int) -> bool:
        thr = max(self.env >> 1, self.pt)
        peak = (self.lockout == 0 and self.armed and self.prev >= thr
                and self.prev >= self.prev2 and self.prev > x)
        # register updates (all use the old values above)
        if self.lockout:
            self.lockout -= 1
        if x > self.env:
            self.env += (x - self.env) >> 2
        elif self.env > 0:
            self.env -= self.env >> 6
        if x <= self.rearm:
            self.armed = True
        if peak:
            self.lockout, self.armed = self.md, False
        self.prev2, self.prev = self.prev, x
        return peak


# ---------------------------------------------------------------- interval analyser
class IntervalAnalyzer:
    """pulse_interval_analyzer: RR gate 500..1200 ms, median-of-5 BPM (50..120),
    8-comparison irregularity score, 10 s risk confirmation."""
    def __init__(self, window=8, irregular_x10=200, high_x10=450,
                 confirm_ms=10000, timeout_ms=4000):
        self.window, self.thr_irr, self.thr_high = window, irregular_x10, high_x10
        self.confirm_ms, self.timeout_ms = confirm_ms, timeout_ms
        self.reset()
    def reset(self):
        self.elapsed = 0
        self.have_peak = False
        self.previous_rr = 0
        self.rr_hist: List[int] = []        # newest first, max 5
        self.rr_count = 0
        self.long_gap_seen = False
        self.hist = 0                        # irregular_history bits (bit0 newest)
        self.hist_count = 0
        self.rr_ms = 0
        self.bpm = 0
        self.irr_x10 = 0
        self.pulse_risk = 0
        self.candidate = 0
        self.confirm_elapsed = 0
        self.ready = False
        self.pending = False
        self.flags: List[int] = []           # log of every comparison flag

    @staticmethod
    def _median5(hist: List[int], count: int) -> Optional[int]:
        if count < 3:
            return None
        s = [hist[0], hist[1], hist[2],
             hist[3] if count >= 4 else 0,
             hist[4] if count >= 5 else (0 if count == 4 else 0xFFFF)]
        return sorted(s)[2]

    def _clear_score(self):
        self.hist, self.hist_count = 0, 0
        self.irr_x10, self.pulse_risk = 0, 0
        self.candidate, self.confirm_elapsed = 0, 0
        self.ready = self.pending = False

    def tick(self, dt_ms: int):
        """Advance the millisecond timers by one sample period."""
        if self.have_peak:
            self.elapsed = min(self.elapsed + dt_ms, 0xFFFF)
        if self.candidate and self.pulse_risk == 0 and self.confirm_elapsed < self.confirm_ms:
            self.confirm_elapsed += dt_ms
            if self.confirm_elapsed >= self.confirm_ms:
                self.pulse_risk, self.ready, self.pending = self.candidate, True, False
        if self.have_peak and self.elapsed >= self.timeout_ms:
            self.bpm = self.rr_ms = self.rr_count = 0

    def peak(self):
        e = self.elapsed
        if not self.have_peak:
            self.have_peak = True
        elif 500 <= e <= 1200:
            self.rr_ms = e
            self.rr_hist = ([e] + self.rr_hist)[:5]
            self.rr_count = min(self.rr_count + 1, 5)
            self.long_gap_seen = False
            m = self._median5(self.rr_hist, self.rr_count)
            if m is not None:
                b = (60000 + (m >> 1)) // m
                self.bpm = b if 50 <= b <= 120 else 0
            if self.previous_rr != 0:
                flag = int(abs(e - self.previous_rr) * 1000 >= self.previous_rr * self.thr_irr)
                self.flags.append(flag)
                self._score(flag)
            self.previous_rr = e
        elif e > 1200:
            if self.long_gap_seen:
                self.bpm = self.rr_ms = self.rr_count = 0
            self.long_gap_seen = True
            self.previous_rr = 0
            self._clear_score()
        # accepted (>=500 ms) or first peak restarts the interval timer
        if not self.have_peak or e >= 500:
            self.elapsed = 0
        self.have_peak = True

    def _score(self, flag: int):
        n = self.window
        mask = (1 << n) - 1
        if self.hist_count >= n - 1:
            new_hist = ((self.hist << 1) | flag) & mask
            self.irr_x10 = bin(new_hist).count("1") * 1000 // n
            nxt = 2 if self.irr_x10 >= self.thr_high else 1 if self.irr_x10 >= self.thr_irr else 0
            if nxt == 0:
                self.candidate, self.confirm_elapsed = 0, 0
                self.ready, self.pending = True, False
                self.pulse_risk = 0
            elif self.pulse_risk != 0:
                self.pulse_risk, self.ready, self.pending = nxt, True, False
            else:
                if self.candidate == 0:
                    self.confirm_elapsed = 0
                self.candidate, self.ready, self.pending = nxt, False, True
        self.hist = ((self.hist << 1) | flag) & mask
        self.hist_count = min(self.hist_count + 1, n)


# ---------------------------------------------------------------- tilt (CORDIC)
_ATAN_Q88 = [11520, 6801, 3593, 1824, 915, 458, 229, 115, 57, 29, 14, 7]

def tilt_cordic(ax: int, ay: int, az: int) -> int:
    """tilt_cordic: angle from the Z axis, 0..90 degrees in Q8.8, 12 steps."""
    axa, aya, aza = abs(ax), abs(ay), abs(az)
    if axa >= aya:
        y = axa + (aya >> 1) - (aya >> 3)
    else:
        y = aya + (axa >> 1) - (axa >> 3)
    x, z = aza, 0
    for s in range(12):
        if y > 0:
            x, y, z = x + (y >> s), y - (x >> s), z + _ATAN_Q88[s]
        else:
            x, y, z = x - (y >> s), y + (x >> s), z - _ATAN_Q88[s]
    if axa == 0 and aya == 0:
        return 0
    if aza == 0:
        return 23040
    return 0 if z < 0 else min(z, 23040)


# ---------------------------------------------------------------- arm-drift test
class ArmDriftTest:
    """arm_drift_test: calibrate gyro bias, integrate both arms 500 samples
    (10 s at 50 Hz), flag drift when the two angle changes differ by >= 5 deg."""
    IDLE, CALIBRATE, MEASURE, DONE, FAULT, MOVED = range(6)
    CAL_SAMPLES = 64

    def __init__(self, test_samples=500, threshold_q88=1280, right_invert=False,
                 settle=25, still_limit=655, max_restarts=7):
        self.n, self.thr, self.inv = test_samples, threshold_q88, right_invert
        self.settle, self.still, self.max_restarts = settle, still_limit, max_restarts
        self.stage, self.drift_flag = self.IDLE, False
        self.left_angle = self.right_angle = 0

    @staticmethod
    def _angle(acc: int) -> int:
        return sat(((acc << 3) + (acc << 1)) >> 14, 16)

    def start(self, sensors_ok=True):
        self.drift_flag = False
        self.lb = self.rb = self.lacc = self.racc = 0
        self.cal = self.cnt = self.settle_cnt = self.restarts = 0
        self.lfirst = self.rfirst = 0
        self.left_angle = self.right_angle = 0
        self.stage = self.CALIBRATE if sensors_ok else self.FAULT

    @property
    def active(self):
        return self.stage in (self.CALIBRATE, self.MEASURE)

    @property
    def complete(self):
        return self.stage == self.DONE

    def step(self, gyro_left: int, gyro_right: int, sensors_ok=True):
        if not self.active:
            return
        if not sensors_ok:
            self.stage = self.FAULT
            return
        l, r = gyro_left, (-gyro_right if self.inv else gyro_right)
        if self.stage == self.CALIBRATE:
            if self.settle_cnt != self.settle:
                self.settle_cnt += 1
                return
            moved = abs(l - self.lfirst) > self.still or abs(r - self.rfirst) > self.still
            if self.cal != 0 and moved:
                self.cal, self.lb, self.rb = 0, 0, 0
                if self.restarts == self.max_restarts:
                    self.stage = self.MOVED
                else:
                    self.restarts += 1
                return
            if self.cal == 0:
                self.lfirst, self.rfirst = l, r
            self.lb += l
            self.rb += r
            if self.cal == self.CAL_SAMPLES - 1:
                self.stage = self.MEASURE
            else:
                self.cal += 1
        elif self.stage == self.MEASURE:
            self.lacc += (l << 6) - self.lb
            self.racc += (r << 6) - self.rb
            self.left_angle, self.right_angle = self._angle(self.lacc), self._angle(self.racc)
            if self.cnt == self.n - 1:
                diff = self.left_angle - self.right_angle
                self.drift_flag = diff >= self.thr or diff <= -self.thr
                self.stage = self.DONE
            else:
                self.cnt += 1


# ---------------------------------------------------------------- fusion
def risk_fusion(pulse_risk, pulse_ready, pulse_pending, drift_complete, drift_flag):
    """risk_fusion_engine -> (overall_risk, overall_valid)."""
    if drift_complete and drift_flag:
        return HIGH, True
    if pulse_pending:
        return CONFIRMING, False
    if pulse_ready:
        return pulse_risk, True
    return LOW, False


# ---------------------------------------------------------------- top level
@dataclass
class PulseOutput:
    t_ms: int
    finger: bool
    ppg_q88: int = 0
    accel_q88: int = 0
    cleaned: int = 0
    smooth: int = 0
    peak: bool = False
    bpm: int = 0
    rr_ms: int = 0
    irr_pct: float = 0.0
    pulse_risk: int = 0
    overall_risk: int = 0
    overall_valid: bool = False


class PulsePipeline:
    """stroke_screen_top, pulse half.  Call step(ir16, accel_z) once per PPG
    sample (fs_hz, default 100); the accelerometer is sampled at accel_hz and
    held between updates, exactly as the sensor reader does."""
    def __init__(self, fs_hz=100, accel_hz=50, ppg_baseline_shift=8, accel_baseline_shift=4,
                 ir_finger_threshold=12500, peak_threshold=768, rearm=384, min_distance=40,
                 use_lms=True, lms=None):
        self.fs, self.accel_every = fs_hz, fs_hz // accel_hz
        self.dt_ms = 1000 // fs_hz
        self.bshift, self.ashift = ppg_baseline_shift, accel_baseline_shift
        self.ir_thr = ir_finger_threshold
        self.use_lms = use_lms
        self.lms = lms if lms is not None else NLMSFilter()
        self.smoother = Smoother()
        self.peaks = PeakDetector(peak_threshold, rearm, min_distance)
        self.ana = IntervalAnalyzer()
        self.base_acc, self.base_valid = 0, False       # 17.8 fixed point
        self.acc_base, self.acc_base_valid = 0, False
        self.n = 0
        self.arm = ArmDriftTest()

    def _accel_update(self, accel_z):
        if not self.acc_base_valid:
            self.acc_base, self.acc_base_valid = accel_z, True
        else:
            self.acc_base += (accel_z - self.acc_base) >> self.ashift

    def step(self, ir16: int, accel_z: int) -> PulseOutput:
        t = self.n * self.dt_ms
        if self.n % self.accel_every == 0:
            self._accel_update(accel_z)
        self.n += 1
        present = ir16 >= self.ir_thr
        out = PulseOutput(t_ms=t, finger=present)
        # baseline (uses the baseline from before this sample, as the RTL does)
        baseline = self.base_acc >> 8
        diff = ir16 - baseline
        ppg_q = 0 if not self.base_valid else sat(diff << 3, 16)
        if not present:
            self.base_acc, self.base_valid = 0, False
        elif not self.base_valid:
            self.base_acc, self.base_valid = ir16 << 8, True
        else:
            self.base_acc += diff << (8 - self.bshift)
        acc_q = sat((accel_z - self.acc_base) << 3, 16)
        out.ppg_q88, out.accel_q88 = ppg_q, acc_q

        if not present:            # every finger-qualified block is held in reset
            self.smoother.reset()
            self.peaks.reset()
            self.ana.reset()
        else:
            cleaned = self.lms.step(ppg_q, acc_q) if self.use_lms else ppg_q
            out.cleaned = cleaned
            out.smooth = self.smoother.step(cleaned)
            out.peak = self.peaks.step(out.smooth)
            self.ana.tick(self.dt_ms)
            if out.peak:
                self.ana.peak()
        a = self.ana
        out.bpm, out.rr_ms, out.irr_pct, out.pulse_risk = a.bpm, a.rr_ms, a.irr_x10 / 10.0, a.pulse_risk
        out.overall_risk, out.overall_valid = risk_fusion(
            a.pulse_risk, a.ready, a.pending, self.arm.complete, self.arm.drift_flag)
        return out

    def run(self, ir, accel_z) -> List[PulseOutput]:
        return [self.step(int(i), int(a)) for i, a in zip(ir, accel_z)]
