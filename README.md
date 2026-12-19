# NeuroPulse

An FPGA prototype that reads a wrist PPG sensor (MAX30102) and two motion sensors (MPU6050), cancels motion noise with a normalised LMS adaptive filter in hardware, and reports heart rate, rhythm regularity, tilt and a two-arm drift result in real time. Written in Verilog for a Terasic DE2-115 (Cyclone IV E), with an ESP32 Bluetooth LE bridge and a web dashboard.

**Educational, non-diagnostic engineering prototype.** It has not been compared with ECG or any clinical assessment and cannot diagnose or rule out atrial fibrillation or stroke. The 20%, 45% and 5 degree thresholds are bench parameters, not clinical cut-offs.

## Layout

| Path | What it is |
|---|---|
| `Driver_armdrift/` | Latest build (Dec 2026): two MPU6050s, two-arm drift test, median BPM, PPG smoother. 5,569 logic elements, +4.012 ns setup slack at 50 MHz. |
| `Driver_armdrift/simulation/rtl/` | Self-checking testbenches: I2C with two MPU6050s, arm test, pulse and risk, full KEY1-to-risk path. |
| `Driver/` | Earlier pulse-only build (3,671 logic elements, +3.387 ns), ESP32 BLE bridge sketch, web dashboards. |
| `Driver/esp32_dashboard/` | Live dashboard for the ESP32 logger (`time_ms,ax,ay,az,gx,gy,gz,bpm[,ir]`): BPM, motion state, accel, gyro, tilt. USB serial, BLE, demo mode, CSV replay/export. Single offline `index.html`. |
| `TestBench/`, `ppg/` | Earlier test projects and the MAX30102 sanity design. |
| `model/` | Python model of the Driver_armdrift pipeline (NLMS, smoother, peak detector, interval analyser, arm-drift test, CORDIC tilt, risk fusion), synthetic-data generators, demo and unit tests. See `model/README.md`. |
| `slides_build/` | IEEE paper presentation (`NeuroPulse_Paper_Presentation_v3.pptx`, BEC ECE template) and the scripts that generate it (`build2.js`, `wiring.py`). |
| `deliverables/landing/` | The animated project landing page (`index.html`, single file). |
| `*.md` | Module reports, LMS filter report, wristband layout spec, report revision patch. |

## Modules

`i2c_sensor_reader`, `lms_adaptive_filter`, `ppg_smoother`, `ppg_peak_detector`, `pulse_interval_analyzer`, `arm_drift_test`, `tilt_cordic`, `risk_fusion_engine`, `stroke_screen_top`, `lcd_risk_display`, `telemetry_uart`, `de2_115_neuropulse_top`.

## Build

Open `Driver_armdrift/NeuroPulse.qpf` in Quartus Prime 24.1 Lite and compile. The testbenches run in Questa/ModelSim. Build output (`db/`, `output_files/`, simulation dumps) is not committed.

## Python model

`model/` reproduces the latest RTL in Python so that filter, rhythm and arm-test behaviour can be studied without the board.

```
cd model
python demo.py [--plot]            # filter, rhythm, arm-drift and tilt studies on synthetic data
python -m unittest -v test_model   # includes a replay of tb_neuropulse_rtl.sv
```

The model is checked against the RTL testbench expectations, not bit-for-bit against RTL simulation output. Studies use synthetic data and are not clinical results.

## Paper presentation

`slides_build/NeuroPulse_Paper_Presentation_v3.pptx` presents the paper. Wiring in Fig. 4 shows the DE2-115 TX line feeding the ESP32 only (the ESP32 talks to the dashboard over BLE). Regenerate with `node build2.js` (needs `pptxgenjs`).

## Landing page

Open `deliverables/landing/index.html` in a browser. It has a scroll-built wristband, a live NLMS filter demo and a Resonance HUD skin toggle.
