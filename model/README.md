# NeuroPulse Python model

Bit-level software model of the processing pipeline in `Driver_armdrift/` (the latest RTL build).
Needs only Python 3 and `numpy` (`matplotlib` for `--plot`).

| Model | RTL module |
|---|---|
| `PulsePipeline` (baseline, finger test, x8 Q8.8) | `stroke_screen_top` |
| `NLMSFilter` (4 taps, mu = 2^-6, 16 extra weight bits) | `lms_adaptive_filter` |
| `FixedLMS` (earlier fixed-step build, for comparison) | paper, first build |
| `Smoother` (8-sample average) | `ppg_smoother` |
| `PeakDetector` | `ppg_peak_detector` |
| `IntervalAnalyzer` (500-1200 ms gate, median-of-5 BPM, 8-comparison score, 10 s confirmation) | `pulse_interval_analyzer` |
| `ArmDriftTest` | `arm_drift_test` |
| `tilt_cordic` | `tilt_cordic` |
| `risk_fusion` | `risk_fusion_engine` |

Not modelled: I2C, UART, LCD. Millisecond and 10 s timers come from the sample index; inter-block pipeline latency (a few clocks) is ignored.

```
python demo.py [--plot]            # filter study, rhythm study, arm test, tilt check on synthetic data
python -m unittest -v test_model   # includes a replay of tb_neuropulse_rtl.sv
```

`synth.py` builds synthetic IR / accelerometer / gyro streams in raw sensor counts (paper Section VI-C recipe).

Non-diagnostic educational model; all studies are on synthetic data and are not clinical results.
