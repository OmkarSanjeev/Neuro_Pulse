"""Synthetic sensor streams for exercising the NeuroPulse model (numpy).

Signal scales follow the RTL: the MAX30102 value is the 16-bit IR sample
(IR[17:2]); one Q8.8 value unit of the cleaned signal equals 32 raw counts
(baseline removal then x8, then /256).  The accelerometer is raw LSB at +/-2 g
(16384 LSB/g); reference rms sigma_x (Q8.8 units) = 512 * a_rms(g).
"""
import numpy as np

COUNTS_PER_UNIT = 32          # raw 16-bit counts per Q8.8 value unit
IR_DC = 27000                 # typical finger-on IR level


def pulse_wave(t_beats, fs, duration, gauss=((0.0, 0.070, 1.0), (0.280, 0.100, 0.333))):
    """Two-Gaussian pulse (widths 70/100 ms, amplitude 3:1, 280 ms apart)."""
    n = int(duration * fs)
    t = np.arange(n) / fs
    x = np.zeros(n)
    for tb in t_beats:
        for off, w, a in gauss:
            x += a * np.exp(-0.5 * ((t - tb - off) / w) ** 2)
    return x


def beat_times_regular(bpm, duration, jitter_ms=20.0, rng=None):
    rng = rng or np.random.default_rng(0)
    rr = 60.0 / bpm
    ts, t = [], 0.5
    while t < duration:
        ts.append(t)
        t += rr + rng.normal(0, jitter_ms / 1000)
    return np.array(ts)


def beat_times_from_rr(rr_s, start=0.5):
    return start + np.concatenate([[0.0], np.cumsum(rr_s)])


def rr_af_like(n, mean_s=0.8, cv=0.30, rng=None):
    """Independent log-normal intervals (AF-like), as in the paper's study."""
    rng = rng or np.random.default_rng(1)
    s = np.sqrt(np.log(1 + cv ** 2))
    return rng.lognormal(np.log(mean_s) - s * s / 2, s, n)


def rr_sinus(n, mean_s=0.85, rng=None, ectopy=0.0):
    """Sinus rhythm: slow AR(1) + respiratory variation; optional premature
    beats (0.70x followed by 1.25x)."""
    rng = rng or np.random.default_rng(2)
    rr, x = [], 0.0
    for i in range(n):
        x = 0.9 * x + rng.normal(0, 0.008)
        rr.append(mean_s + x + 0.02 * np.sin(2 * np.pi * i / 4.0))
    rr = np.array(rr)
    if ectopy:
        i = 0
        while i < n - 1:
            if rng.random() < ectopy:
                rr[i] *= 0.70
                rr[i + 1] *= 1.25
                i += 2
            else:
                i += 1
    return rr


def motion_reference(duration, fs, sigma_x, rng=None):
    """Motion reference in Q8.8 value units (rms sigma_x): 1-2.6 Hz tone, its
    harmonic and 0.5-5 Hz band noise."""
    rng = rng or np.random.default_rng(3)
    n = int(duration * fs)
    t = np.arange(n) / fs
    f0 = 1.0 + 1.6 * (0.5 + 0.5 * np.sin(2 * np.pi * 0.05 * t))
    ph = 2 * np.pi * np.cumsum(f0) / fs
    m = np.sin(ph) + 0.4 * np.sin(2 * ph + 1.0)
    w = rng.normal(0, 1, n)
    W = np.fft.rfft(w)
    f = np.fft.rfftfreq(n, 1 / fs)
    W[(f < 0.5) | (f > 5.0)] = 0
    m += 0.5 * np.fft.irfft(W, n) / (np.std(np.fft.irfft(W, n)) + 1e-9)
    m = (m - m.mean()) / m.std()
    return sigma_x * m


def make_recording(duration=60.0, fs=100, bpm=72, beat_times=None, asr=2.0, sigma_x=1.0,
                   pulse_rms_units=2.36, noise_units=0.3, path=(0.6, 0.35, -0.2, 0.1),
                   ref_noise=0.2, seed=0):
    """Returns dict(ir, accel_z, true_beats_s, ...) in raw sensor counts.

    ir      = IR_DC + 32*(pulse + asr*pulse_rms * normalised(path * motion) + noise)
    accel_z = 16384 + 32*(motion + ref_noise)       (gravity + motion, raw LSB)
    """
    rng = np.random.default_rng(seed)
    if beat_times is None:
        beat_times = beat_times_regular(bpm, duration, rng=rng)
    p = pulse_wave(beat_times, fs, duration)
    p = (p - p.mean()) / p.std() * pulse_rms_units
    mot = motion_reference(duration, fs, sigma_x, rng)
    art = np.convolve(mot, np.array(path), mode="full")[:len(mot)]
    art = art / (art.std() + 1e-9) * asr * pulse_rms_units
    noise = rng.normal(0, noise_units, len(p))
    units = p + art + noise
    ir = np.clip(np.round(IR_DC + COUNTS_PER_UNIT * units), 0, 65535).astype(int)
    az = np.round(16384 + COUNTS_PER_UNIT * (mot + rng.normal(0, ref_noise, len(mot)))).astype(int)
    return dict(ir=ir, accel_z=az, beat_times=np.asarray(beat_times), fs=fs, pulse_units=p)


def gyro_arm_pair(duration_s=12.0, fs=50, left_drift_dps=0.0, right_drift_dps=0.0,
                  bias_l=35, bias_r=-20, noise=3.0, drift_start_s=2.0, seed=0):
    """Raw gyro (131 LSB per deg/s) for two arms: constant bias + noise + a
    constant downward rotation rate after drift_start_s."""
    rng = np.random.default_rng(seed)
    n = int(duration_s * fs)
    t = np.arange(n) / fs
    def ch(bias, rate):
        g = bias + rng.normal(0, noise, n)
        g = g + np.where(t >= drift_start_s, rate * 131.0, 0.0)
        return np.round(g).astype(int)
    return ch(bias_l, left_drift_dps), ch(bias_r, right_drift_dps)
