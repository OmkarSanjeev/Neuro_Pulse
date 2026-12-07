// ESP32 I2C scanner for the NeuroPulse sensor bus.
// Wiring: SDA -> GPIO21, SCL -> GPIO22, VCC -> 3V3, GND -> GND.
// Disconnect the bus from the DE2-115 GPIO header while scanning.
// Expected: 0x57 (MAX30102), 0x68 (left MPU, AD0 low), 0x69 (right MPU, AD0 high).
#include <Wire.h>

void setup() {
  Serial.begin(115200);
  Wire.begin(21, 22);
  Wire.setClock(100000);
  delay(500);
}

void loop() {
  Serial.println("\nScanning...");
  int found = 0;
  for (uint8_t addr = 1; addr < 127; addr++) {
    Wire.beginTransmission(addr);
    if (Wire.endTransmission() == 0) {
      Serial.printf("  found 0x%02X", addr);
      if (addr == 0x57) Serial.print("  MAX30102");
      if (addr == 0x68) Serial.print("  MPU6050 (AD0 low)  -> LEFT");
      if (addr == 0x69) Serial.print("  MPU6050 (AD0 high) -> RIGHT");
      Serial.println();
      found++;
    }
  }
  if (!found) Serial.println("  nothing found - check SDA/SCL/power");
  if (found) {
    // Read WHO_AM_I (0x75) from each MPU address; a genuine MPU6050 returns 0x68.
    for (uint8_t addr = 0x68; addr <= 0x69; addr++) {
      Wire.beginTransmission(addr);
      Wire.write(0x75);
      if (Wire.endTransmission(false) == 0 && Wire.requestFrom(addr, (uint8_t)1) == 1)
        Serial.printf("  WHO_AM_I @0x%02X = 0x%02X\n", addr, Wire.read());
    }
  }
  delay(3000);
}
