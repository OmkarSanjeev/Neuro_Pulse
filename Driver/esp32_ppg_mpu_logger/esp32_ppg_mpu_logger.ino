#include <Wire.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>

// ESP32 pins. Change these only if your board uses different I2C pins.
constexpr uint8_t SDA_PIN = 21;
constexpr uint8_t SCL_PIN = 22;
constexpr uint8_t MAX30102_ADDR = 0x57;
constexpr uint8_t MPU6050_ADDR = 0x68;
constexpr uint32_t MIN_BEAT_INTERVAL_MS = 300;   // 200 BPM
constexpr uint32_t MAX_BEAT_INTERVAL_MS = 2000;  // 30 BPM
constexpr int32_t MIN_PULSE_AMPLITUDE = 120;
constexpr uint32_t MIN_IR_FOR_CONTACT = 3000;
constexpr int32_t MAX_GYRO_ACTIVITY = 2500;
constexpr uint32_t OUTPUT_INTERVAL_MS = 100;     // 10 BLE dashboard updates/s
constexpr uint8_t BPM_WINDOW_SIZE = 5;
constexpr uint8_t MIN_INTERVALS_FOR_BPM = 4;
constexpr char BLE_DEVICE_NAME[] = "NeuroPulse-ESP32";
constexpr char BLE_SERVICE_UUID[] = "4fafc201-1fb5-459e-8fcc-c5c9c331914b";
constexpr char BLE_DATA_UUID[] = "beb5483e-36e1-4688-b7f5-ea07361b26a8";

static int32_t irBaseline = 0;
static int32_t previousIrAc1 = 0;
static int32_t previousIrAc2 = 0;
static int32_t previousFilteredIr = 0;
static int32_t valleyIr = 0;
static bool rising = false;
static bool valleyKnown = false;
static uint32_t lastBeatMs = 0;
static uint32_t lastOutputMs = 0;
static uint16_t bpm = 0;
static uint16_t beatIntervalsMs[BPM_WINDOW_SIZE] = {};
static uint8_t intervalCount = 0;
static uint8_t intervalSlot = 0;
static BLECharacteristic *bleData = nullptr;

constexpr uint16_t bpmFromInterval(uint32_t intervalMs) {
  return 60000 / intervalMs;
}
static_assert(bpmFromInterval(800) == 75, "BPM conversion must be correct");

void resetBpm() {
  irBaseline = 0;
  previousIrAc1 = 0;
  previousIrAc2 = 0;
  previousFilteredIr = 0;
  valleyKnown = false;
  rising = false;
  lastBeatMs = 0;
  intervalCount = 0;
  intervalSlot = 0;
  bpm = 0;
}

bool sensorIsStill(int16_t gx, int16_t gy, int16_t gz) {
  return abs(gx) + abs(gy) + abs(gz) < MAX_GYRO_ACTIVITY;
}

void addBeatInterval(uint32_t intervalMs) {
  beatIntervalsMs[intervalSlot] = intervalMs;
  intervalSlot = (intervalSlot + 1) % BPM_WINDOW_SIZE;
  if (intervalCount < BPM_WINDOW_SIZE) ++intervalCount;

  if (intervalCount < MIN_INTERVALS_FOR_BPM) return;

  uint16_t ordered[BPM_WINDOW_SIZE];
  for (uint8_t i = 0; i < intervalCount; ++i) ordered[i] = beatIntervalsMs[i];
  for (uint8_t i = 1; i < intervalCount; ++i) {
    uint16_t item = ordered[i];
    uint8_t j = i;
    while (j > 0 && ordered[j - 1] > item) {
      ordered[j] = ordered[j - 1];
      --j;
    }
    ordered[j] = item;
  }

  uint16_t candidateBpm = bpmFromInterval(ordered[intervalCount / 2]);
  bpm = bpm == 0 ? candidateBpm : (3 * bpm + candidateBpm) / 4;
}

bool writeRegister(uint8_t device, uint8_t reg, uint8_t value) {
  Wire.beginTransmission(device);
  Wire.write(reg);
  Wire.write(value);
  return Wire.endTransmission() == 0;
}

bool readRegister(uint8_t device, uint8_t reg, uint8_t &value) {
  Wire.beginTransmission(device);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(device, (uint8_t)1) != 1) return false;
  value = Wire.read();
  return true;
}

bool readMax30102Sample(uint32_t &red, uint32_t &ir) {
  Wire.beginTransmission(MAX30102_ADDR);
  Wire.write(0x07);  // FIFO_DATA
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(MAX30102_ADDR, (uint8_t)6) != 6) return false;

  uint8_t b[6];
  for (uint8_t i = 0; i < 6; ++i) b[i] = Wire.read();
  red = (((uint32_t)b[0] << 16) | ((uint32_t)b[1] << 8) | b[2]) & 0x3FFFF;
  ir = (((uint32_t)b[3] << 16) | ((uint32_t)b[4] << 8) | b[5]) & 0x3FFFF;
  return true;
}

bool readMpu6050(int16_t &ax, int16_t &ay, int16_t &az,
                int16_t &gx, int16_t &gy, int16_t &gz) {
  Wire.beginTransmission(MPU6050_ADDR);
  Wire.write(0x3B);  // ACCEL_XOUT_H
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(MPU6050_ADDR, (uint8_t)14) != 14) return false;

  ax = (Wire.read() << 8) | Wire.read();
  ay = (Wire.read() << 8) | Wire.read();
  az = (Wire.read() << 8) | Wire.read();
  Wire.read(); Wire.read();  // temperature; not logged
  gx = (Wire.read() << 8) | Wire.read();
  gy = (Wire.read() << 8) | Wire.read();
  gz = (Wire.read() << 8) | Wire.read();
  return true;
}

bool configureMax30102() {
  if (!writeRegister(MAX30102_ADDR, 0x09, 0x40)) return false;  // reset
  delay(100);
  return writeRegister(MAX30102_ADDR, 0x04, 0x00) &&  // FIFO write pointer
         writeRegister(MAX30102_ADDR, 0x05, 0x00) &&  // FIFO overflow counter
         writeRegister(MAX30102_ADDR, 0x06, 0x00) &&  // FIFO read pointer
         writeRegister(MAX30102_ADDR, 0x08, 0x10) &&  // no averaging, FIFO rollover
         writeRegister(MAX30102_ADDR, 0x0A, 0x27) &&  // 4096 nA, 100 Hz, 411 us
         writeRegister(MAX30102_ADDR, 0x0C, 0x24) &&  // red LED current
         writeRegister(MAX30102_ADDR, 0x0D, 0x24) &&  // IR LED current
         writeRegister(MAX30102_ADDR, 0x09, 0x03);    // SpO2 mode: red + IR
}

bool configureMpu6050() {
  return writeRegister(MPU6050_ADDR, 0x6B, 0x00) &&  // wake up
         writeRegister(MPU6050_ADDR, 0x1A, 0x03) &&  // digital low-pass filter
         writeRegister(MPU6050_ADDR, 0x19, 0x09) &&  // 100 Hz sample rate
         writeRegister(MPU6050_ADDR, 0x1B, 0x00) &&  // gyro ±250 deg/s
         writeRegister(MPU6050_ADDR, 0x1C, 0x00);    // accelerometer ±2 g
}

void updateBpm(uint32_t ir, int16_t gx, int16_t gy, int16_t gz, uint32_t nowMs) {
  if (ir < MIN_IR_FOR_CONTACT || !sensorIsStill(gx, gy, gz)) {
    resetBpm();
    return;
  }

  if (irBaseline == 0) irBaseline = ir;
  irBaseline += ((int32_t)ir - irBaseline) >> 6;  // slow DC baseline
  int32_t irAc = (int32_t)ir - irBaseline;
  int32_t filteredIr = (irAc + previousIrAc1 + previousIrAc2) / 3;
  previousIrAc2 = previousIrAc1;
  previousIrAc1 = irAc;

  if (!valleyKnown || filteredIr < valleyIr) {
    valleyIr = filteredIr;
    valleyKnown = true;
  }

  if (filteredIr > previousFilteredIr) {
    rising = true;
  } else if (rising) {
    int32_t amplitude = previousFilteredIr - valleyIr;
    if (amplitude >= MIN_PULSE_AMPLITUDE) {
      if (lastBeatMs == 0) {
        lastBeatMs = nowMs;
      } else {
        uint32_t intervalMs = nowMs - lastBeatMs;
        if (intervalMs >= MIN_BEAT_INTERVAL_MS && intervalMs <= MAX_BEAT_INTERVAL_MS) {
          addBeatInterval(intervalMs);
          lastBeatMs = nowMs;
        }
      }
    }
    rising = false;
    valleyIr = filteredIr;
    valleyKnown = true;
  }
  previousFilteredIr = filteredIr;
  if (lastBeatMs != 0 && nowMs - lastBeatMs > 2500) bpm = 0;
}

void setup() {
  Serial.begin(115200);
  Wire.begin(SDA_PIN, SCL_PIN);
  Wire.setClock(400000);

  uint8_t maxId, mpuId;
  if (!readRegister(MAX30102_ADDR, 0xFF, maxId) ||
      !readRegister(MPU6050_ADDR, 0x75, mpuId) ||
      !configureMax30102() || !configureMpu6050()) {
    Serial.println("ERROR: Check 3V3, GND, SDA, SCL and MPU6050 AD0 = GND.");
    while (true) delay(1000);
  }

  BLEDevice::init(BLE_DEVICE_NAME);
  BLEServer *bleServer = BLEDevice::createServer();
  BLEService *bleService = bleServer->createService(BLE_SERVICE_UUID);
  bleData = bleService->createCharacteristic(BLE_DATA_UUID, BLECharacteristic::PROPERTY_NOTIFY);
  bleData->addDescriptor(new BLE2902());
  bleService->start();
  BLEDevice::getAdvertising()->addServiceUUID(BLE_SERVICE_UUID);
  BLEDevice::getAdvertising()->start();

  Serial.println("time_ms,ax,ay,az,gx,gy,gz,bpm");
}

void loop() {
  uint8_t writePointer, readPointer;
  if (!readRegister(MAX30102_ADDR, 0x04, writePointer) ||
      !readRegister(MAX30102_ADDR, 0x06, readPointer)) return;

  uint8_t samples = (writePointer - readPointer) & 0x1F;
  while (samples > 0) {
    --samples;
    uint32_t red, ir;
    int16_t ax, ay, az, gx, gy, gz;
    if (!readMax30102Sample(red, ir) || !readMpu6050(ax, ay, az, gx, gy, gz)) return;

    uint32_t nowMs = millis();
    updateBpm(ir, gx, gy, gz, nowMs);
    if (nowMs - lastOutputMs < OUTPUT_INTERVAL_MS) continue;
    lastOutputMs = nowMs;
    char row[96];
    snprintf(row, sizeof(row), "%lu,%d,%d,%d,%d,%d,%d,%u",
             nowMs, ax, ay, az, gx, gy, gz, bpm);
    Serial.println(row);
    bleData->setValue((uint8_t *)row, strlen(row));
    bleData->notify();
  }
}
