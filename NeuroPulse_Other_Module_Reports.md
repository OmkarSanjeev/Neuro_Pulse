# NeuroPulse RTL: Short Reports on the Other Modules

This document summarizes the NeuroPulse modules other than `lms_adaptive_filter`. Each section gives the module's purpose, a key part of its RTL, and its status in the integrated design. Page references are to the printed page numbers in Appendix B of the project report.

## 1. `de2_115_neuropulse_top`

**Source:** Appendix B.1, printed pp. 33–35.  
**Purpose:** Connects the FPGA board pins to the sensor reader, DSP core, LCD controller, UART transmitter, push-buttons, and status LEDs.

### Important code

```verilog
wire rst_n = KEY[0];
wire arm_start = key_previous && !key_sync;
```

`KEY[0]` is the active-low reset. A synchronized falling edge on `KEY[1]` creates the one-clock `arm_start` pulse.

The top-level module instantiates `i2c_sensor_reader`, `stroke_screen_top`, `telemetry_uart`, and `lcd_risk_display`. Its LED assignments expose PPG link, heartbeat, risk, finger detection, and sensor errors.

**Status:** Active as the board-level top module. The integrated DSP core currently ties arm-drift status low, so the button does not activate an arm-drift test in the final build.

## 2. `i2c_sensor_reader`

**Source:** Appendix B.2, printed pp. 35–40.  
**Purpose:** Initializes and polls the MAX30102 and MPU6050 on one shared I²C bus.

### Important code

```verilog
localparam MAX_W = 8'hAE, MAX_R = 8'hAF; // MAX30102 @ 0x57
localparam MPU_W = 8'hD0, MPU_R = 8'hD1; // MPU6050 @ 0x68

assign sda = (sda_oe && !sda_out) ? 1'b0 : 1'bz;
```

The address constants include the I²C read/write bit. The SDA assignment implements open-drain behavior by pulling the line low or releasing it.

The FSM generates START, transmit, repeated START, receive, and STOP sequences. It configures the MAX30102, checks its FIFO pointers, reads queued PPG samples, and burst-reads 14 bytes from the MPU6050. The configured clock divider targets a 100 kHz I²C clock.

**Status:** Active. The reader provides PPG and inertial samples to the processing core. The integrated LMS reference currently uses the MPU6050 Z-axis sample.

## 3. `ppg_peak_detector`

**Source:** Appendix B.3, printed pp. 41–42.  
**Purpose:** Detects pulse peaks in the LMS-cleaned PPG waveform.

### Important code

```verilog
wire signed [DATA_WIDTH-1:0] adaptive_threshold =
    ((peak_envelope >>> 1) > PEAK_THRESHOLD)
        ? (peak_envelope >>> 1) : PEAK_THRESHOLD;
```

This chooses the larger of half the tracked peak envelope and a fixed minimum threshold.

```verilog
if (ppg_in <= REARM_THRESHOLD) armed <= 1'b1;

if (lockout == 0 && armed && previous >= adaptive_threshold &&
    previous >= previous_previous && previous > ppg_in) begin
    peak_valid <= 1;
    lockout <= MIN_DISTANCE;
    armed <= 1'b0;
end
```

The detector re-arms after a trough and accepts a local maximum only when it clears the threshold and lockout conditions.

**Status:** Active. Its output is passed to `pulse_interval_analyzer`.

## 4. `pulse_interval_analyzer`

**Source:** Appendix B.3, printed pp. 42–43.  
**Purpose:** Measures RR intervals, calculates BPM, and scores changes between successive intervals.

### Important code

```verilog
wire [31:0] rr_ms_now = elapsed_cycles / MS_CYCLES;
wire [31:0] delta_ms = (rr_ms_now > previous_rr)
    ? (rr_ms_now - previous_rr) : (previous_rr - rr_ms_now);
wire irregular_now =
    (delta_ms * 32'd1000) >=
    (previous_rr * IRREGULAR_THRESHOLD_X10);
```

The elapsed FPGA clock cycles are converted to milliseconds. The interval difference is compared with the prior interval to flag a relative change.

```verilog
div_numerator <= 16'd60000 + (bpm_interval_ms >> 1);
div_denominator <= bpm_interval_ms;
div_busy <= 1;
```

The module uses a restoring divider to calculate rounded BPM from the mean of the latest two RR intervals. It stores recent irregularity flags and assigns a pulse-risk band using configured thresholds.

**Status:** Active. The report should note that RR intervals outside the accepted 500–1200 ms range are ignored by the shown logic; the implementation does not perform the described long-interval re-anchor. The combinational division used to convert elapsed cycles to milliseconds should also be checked in synthesis.

## 5. `arm_drift_test`

**Source:** Appendix B.3, printed pp. 44–45.  
**Purpose:** Estimates gyroscope bias, integrates two timed arm movements, then compares their angle magnitudes.

### Important code

```verilog
wire signed [16:0] gyro_corrected = $signed(gyro_in) - $signed(gyro_bias);
wire signed [31:0] product = gyro_corrected * 32'sd10;
wire signed [DATA_WIDTH-1:0] increment = product >>> 8;
wire signed [DATA_WIDTH:0] next_angle = angle_q8_8 + increment;
```

The gyro bias is subtracted before the rate is accumulated into the angle estimate.

The state machine uses 50 valid samples for bias calibration and 500 samples for each 10-second arm measurement at 50 Hz. It stores the first arm magnitude, measures the second, and sets `drift_flag` if their absolute difference reaches the configured threshold.

**Status:** The module is present in the source but is not instantiated by the integrated `stroke_screen_top`. Its output therefore does not affect the prototype's displayed risk result.

## 6. `risk_fusion_engine`

**Source:** Appendix B.3, printed pp. 45–46.  
**Purpose:** Combines the pulse-risk band and arm-drift result into a two-bit overall code.

### Important code

```verilog
wire [1:0] effective_pulse_risk = pulse_score_valid
    ? pulse_risk : pulse_latched;
wire effective_drift = drift_test_done ? drift_flag : drift_latched;
```

The module uses the current result when valid and otherwise retains the last latched value.

```verilog
if (effective_drift || effective_pulse_risk == 2)
    overall_risk <= 2;
else if (effective_pulse_risk == 1)
    overall_risk <= 1;
else
    overall_risk <= 0;
```

The output codes are 0 = Low, 1 = Moderate, and 2 = High. `overall_valid` follows the pulse-score-ready signal.

**Status:** The module is instantiated, but the integrated design supplies a constant-low drift input. Thus the current overall result follows pulse risk alone.

## 7. `stroke_screen_top`

**Source:** Appendix B.3, printed pp. 45–47.  
**Purpose:** Connects preprocessing, LMS filtering, peak detection, interval analysis, tilt calculation, and risk fusion.

### Important code

```verilog
wire ppg_present = ppg_sample_in >= IR_FINGER_THRESHOLD;
wire ppg_process_valid = ppg_sample_valid && ppg_present;
wire signed [20:0] ppg_scaled = ppg_difference <<< 3;
```

These signals check for a finger, gate PPG samples, and scale the baseline-corrected signal before filtering.

The core passes `ppg_q8_8` and `accel_q8_8` into `lms_adaptive_filter`, then sends cleaned samples to `ppg_peak_detector`. A CORDIC function estimates tilt from the accelerometer axes. The arm-drift outputs are assigned constants, including `drift_flag = 1'b0`.

**Status:** Active as the processing core. Pulse analysis and accelerometer tilt are integrated; arm drift is not.

## 8. `lcd_risk_display`

**Source:** Appendix B.4, printed pp. 47–49.  
**Purpose:** Initializes and refreshes the DE2-115 16×2 character LCD.

### Important code

```verilog
assign lcd_rw = 1'b0;
assign lcd_on = 1'b1;
assign lcd_blon = 1'b1;
```

The LCD is configured for writes, with display power and backlight enabled. A control FSM sends the initialization commands, positions the cursor, and writes the display characters.

The first row displays BPM. The second displays signed accelerometer tilt in degrees with one decimal place. The angle shown is tilt from the Z axis, not the result of the two-arm drift test.

**Status:** Active.

## 9. `telemetry_uart`

**Source:** Appendix B.5, printed pp. 49–52.  
**Purpose:** Formats measurements into a CSV-like record and transmits it to the ESP32 BLE bridge.

### Important code

```verilog
parameter CLOCK_HZ = 50000000,
parameter BAUD = 9600,
parameter FRAME_INTERVAL = 10000000
```

These settings target 9600-baud UART transmission and a new snapshot every 10,000,000 FPGA clock cycles (0.2 seconds at 50 MHz).

```verilog
localparam integer RECORD_LENGTH = 49;
```

The record carries seven fields: heart rate, irregularity, left angle, right angle, raw IR, filtered PPG, and risk code. The code prepares decimal characters before sending the bytes using an 8-N-1 UART transmitter.

**Status:** Active. In the current top-level wiring, the right-angle field is tied to zero because only one MPU6050 is used.

## Overall integration status

The active data path reads the sensors, processes PPG through the LMS filter and peak detector, calculates pulse intervals and BPM, displays BPM and tilt, and transmits telemetry. The arm-drift module is included in the source but is not connected to the integrated core, so it currently has no effect on the risk output.
