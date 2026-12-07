# RTL simulations

From the project directory, run both the sensor-driver check and the full top-level check with:

```powershell
vsim -c -do Driver/simulation/questa/run_rtl.do
```

`tb_neuropulse_system` instantiates `de2_115_neuropulse_top`, models the MAX30102 and MPU6050 I²C responses, feeds a repeatable pulse waveform, then checks decoded samples, LMS activity, beat/BPM output, and fused risk. Its clock and I²C divider parameters are scaled for a short simulation; the hardware defaults are unchanged. The RTL sensor decoder keeps MAX30102 bits `[17:2]` as the 16-bit PPG sample.
