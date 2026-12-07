# ESP32 MAX30102 + MPU6050 logger

## Connections

| ESP32 | MAX30102 | MPU6050 |
| --- | --- | --- |
| 3V3 | VCC / VIN | VCC / VIN |
| GND | GND | GND |
| GPIO 21 | SDA | SDA |
| GPIO 22 | SCL | SCL |

Join both SDA pins to GPIO 21 and both SCL pins to GPIO 22. Set the MPU6050 `AD0` pin to GND so it uses address `0x68`; MAX30102 uses `0x57`.

Use 3.3 V for the sensor breakout boards and their I2C pull-ups. Do not add external pull-ups unless the bus fails; common breakout boards already include them.

## Record

1. In Arduino IDE, select your ESP32 board and upload `esp32_ppg_mpu_logger.ino`.
2. Open Serial Monitor at `115200` baud.
3. Copy the CSV stream to a file such as `still.csv` for a stationary 30–60 second recording, then `motion.csv` while moving the wrist.

The rows sent over USB Serial are `time_ms,ax,ay,az,gx,gy,gz,bpm`, at 10 updates per second. PPG values are still read internally at full rate to calculate BPM. The estimator rejects readings while the gyro is active, waits for four valid beat intervals, then uses a five-interval median and a slow display update. Hold the sensor still and allow 10–15 seconds for it to settle. `bpm` remains `0` if the IR contact signal is below `3000`; lower `MIN_IR_FOR_CONTACT` only if firm finger contact consistently produces lower IR values. If a stationary BPM is still high, increase `MIN_PULSE_AMPLITUDE` from `120` to `160`.

## ESP32 BLE dashboard

The ESP32 advertises as `NeuroPulse-ESP32` and sends the same CSV row as BLE notifications. Open `Driver/hc05_dashboard/index.html` in Chrome or Edge, click **Connect ESP32**, and select `NeuroPulse-ESP32`. No HC-05 wiring or Windows Bluetooth pairing is needed.

Accelerometer readings use ±2 g and gyro readings use ±250 deg/s. They need scaling and calibration before physical interpretation.
