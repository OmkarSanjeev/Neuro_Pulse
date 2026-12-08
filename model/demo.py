"""Run the NeuroPulse model on synthetic data and print what the board would show.

    python demo.py            # text report
    python demo.py --plot     # also save demo_filter.png / demo_rhythm.png
"""
import sys
import numpy as np
from neuropulse_model import (PulsePipeline, NLMSFilter, FixedLMS, ArmDriftTest, tilt_cordic,
                              RISK_NAMES, to_float)
import synth


def run(rec, **kw):
    p = PulsePipeline(**kw)
    outs = p.run(rec["ir"], rec["accel_z"])
    return p, outs


def hr_error(outs, true_bpm, skip_s=10):
    v = [o.bpm for o in outs if o.t_ms >= skip_s * 1000 and o.bpm]
    return (float(np.mean(np.abs(np.array(v) - true_bpm))), len(v) / max(1, sum(o.t_ms >= skip_s * 1000 for o in outs))) if v else (float("nan"), 0.0)


def study_filter(plot=False):
    print("== 1. Motion cancellation (72 BPM, 60 s synthetic, 40-record-style single run) ==")
    print(f"{'case':<26}{'filter':<12}{'mean |HR err| (BPM)':>22}{'BPM shown':>12}{'sat. samples':>14}")
    for asr in (0.0, 2.0):
        rec = synth.make_recording(asr=asr, sigma_x=1.0, bpm=72)
        for name, kw in (("none", dict(use_lms=False)), ("fixed LMS", dict(lms=FixedLMS())),
                         ("NLMS (RTL)", dict())):
            p, outs = run(rec, **kw)
            err, frac = hr_error(outs, 72)
            sat_n = getattr(p.lms, "sat_count", 0) if kw.get("use_lms", True) else 0
            print(f"ASR {asr:<3} sigma_x=1       {name:<12}{err:>22.1f}{frac*100:>11.0f}%{sat_n:>14}")
    print("\n   Reference-size sweep at ASR 2 (fixed LMS vs RTL NLMS):")
    for sx in (1, 3, 6, 51):
        rec = synth.make_recording(asr=2.0, sigma_x=sx, bpm=72)
        row = []
        for name, kw in (("fixed", dict(lms=FixedLMS())), ("NLMS", dict())):
            p, outs = run(rec, **kw)
            err, frac = hr_error(outs, 72)
            row.append(f"{name}: err {err:5.1f} BPM, {frac*100:3.0f}% valid, sat {p.lms.sat_count}")
        print(f"   sigma_x={sx:<3} " + " | ".join(row))
    if plot:
        import matplotlib; matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        rec = synth.make_recording(asr=2.0, sigma_x=1.0, bpm=72)
        fig, ax = plt.subplots(3, 1, figsize=(9, 7), sharex=True)
        _, o0 = run(rec, use_lms=False); _, o1 = run(rec)
        t = np.array([o.t_ms for o in o1]) / 1000
        for a, o, title in ((ax[0], o0, "no filter"), (ax[1], o1, "RTL NLMS")):
            a.plot(t, [o_.smooth / 256 for o_ in o], lw=0.8)
            pk = [o_.t_ms / 1000 for o_ in o if o_.peak]
            a.plot(pk, [o[int(x * 100)].smooth / 256 for x in pk], "rv", ms=4)
            a.set_title(f"smoothed PPG, {title}"); a.set_ylabel("Q8.8 units")
        ax[2].plot(t, [o_.bpm for o_ in o0], label="no filter"); ax[2].plot(t, [o_.bpm for o_ in o1], label="NLMS")
        ax[2].axhline(72, color="k", ls=":"); ax[2].set_ylabel("BPM"); ax[2].set_xlabel("s"); ax[2].legend()
        fig.tight_layout(); fig.savefig("demo_filter.png", dpi=130)


def study_rhythm(plot=False):
    print("\n== 2. Irregularity score and risk (clean signal, no motion) ==")
    for label, rr in (("regular sinus ~70 BPM", synth.rr_sinus(60)),
                      ("sinus + premature beats", synth.rr_sinus(60, ectopy=0.08, rng=np.random.default_rng(5))),
                      ("AF-like, CV 0.30", synth.rr_af_like(60, 0.8, 0.30)),
                      ("AF-like, CV 0.15", synth.rr_af_like(60, 0.8, 0.15))):
        bt = synth.beat_times_from_rr(rr)
        dur = float(bt[-1]) + 1
        rec = synth.make_recording(duration=dur, beat_times=bt, asr=0.0, sigma_x=1.0, noise_units=0.2)
        p, outs = run(rec)
        last = outs[-1]
        flags = p.ana.flags
        first_valid = next((o.t_ms for o in outs if o.overall_valid), None)
        print(f"{label:<26} flags {sum(flags)}/{len(flags)}  last score {last.irr_pct:5.1f}%  "
              f"risk {RISK_NAMES[last.overall_risk]:<10} first valid result at "
              f"{'-' if first_valid is None else f'{first_valid/1000:.1f} s'}  BPM {last.bpm}")


def study_arm():
    print("\n== 3. Two-arm drift test (50 Hz gyro, 10 s hold) ==")
    for label, l, r in (("both arms steady", 0.0, 0.0), ("left arm sinks 1 deg/s", 1.0, 0.0),
                        ("both sink 1 deg/s", 1.0, 1.0), ("left sinks 0.4 deg/s", 0.4, 0.0)):
        gl, gr = synth.gyro_arm_pair(14.0, left_drift_dps=l, right_drift_dps=r, drift_start_s=3.0)
        a = ArmDriftTest(); a.start()
        for x, y in zip(gl, gr):
            a.step(int(x), int(y))
            if a.complete: break
        print(f"{label:<26} stage {a.stage}  left {to_float(a.left_angle):6.2f} deg  right "
              f"{to_float(a.right_angle):6.2f} deg  drift flag {a.drift_flag}")


def study_tilt():
    print("\n== 4. CORDIC tilt vs exact atan (raw +/-2 g LSB) ==")
    worst = 0
    import math
    for ax, ay, az in ((0, 0, 16384), (8192, 0, 14189), (11585, 0, 11585), (0, 16384, 3000), (5000, 5000, 15000), (16000, 0, 100)):
        got = tilt_cordic(ax, ay, az) / 256
        ref = math.degrees(math.atan2(math.hypot(ax, ay), abs(az)))
        worst = max(worst, abs(got - ref))
        print(f"   a=({ax:6d},{ay:6d},{az:6d})  cordic {got:6.2f} deg   exact {ref:6.2f} deg")
    print(f"   worst error {worst:.2f} deg (includes the max+3/8*min magnitude approximation)")


if __name__ == "__main__":
    plot = "--plot" in sys.argv
    study_filter(plot); study_rhythm(plot); study_arm(); study_tilt()
