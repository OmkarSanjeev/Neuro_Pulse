#include <Arduino.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>

// ESP32 DevKit UART2 wiring:
//   DE2-115 UART_TXD -> ESP32 GPIO16 (RX2)
//   DE2-115 GND      -> ESP32 GND
// GPIO17 (TX2) is unused for this one-way bridge.
static const int FPGA_RX_PIN = 16;
static const int FPGA_TX_PIN = 17;
static const uint32_t FPGA_BAUD = 9600;

static const char *SERVICE_UUID = "4fafc201-1fb5-459e-8fcc-c5c9c331914b";
static const char *DATA_UUID    = "beb5483e-36e1-4688-b7f5-ea07361b26a8";

BLECharacteristic *dataCharacteristic;
bool connected = false;
String line;

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer *) override { connected = true; }
  void onDisconnect(BLEServer *server) override {
    connected = false;
    server->getAdvertising()->start();
  }
};

void sendLine(const String &record) {
  if (!connected || record.length() == 0) return;

  // Keep notifications below the default BLE payload size. The dashboard
  // reassembles chunks until it receives the newline terminator.
  for (size_t i = 0; i < record.length(); i += 20) {
    size_t count = min((size_t)20, record.length() - i);
    dataCharacteristic->setValue((uint8_t *)record.c_str() + i, count);
    dataCharacteristic->notify();
    delay(2);
  }
}

void setup() {
  Serial.begin(115200);
  Serial2.begin(FPGA_BAUD, SERIAL_8N1, FPGA_RX_PIN, FPGA_TX_PIN);

  BLEDevice::init("NeuroPulse-ESP32");
  BLEServer *server = BLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());
  BLEService *service = server->createService(SERVICE_UUID);
  dataCharacteristic = service->createCharacteristic(
      DATA_UUID,
      BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
  dataCharacteristic->addDescriptor(new BLE2902());
  dataCharacteristic->setValue("NeuroPulse ready\n");
  service->start();
  server->getAdvertising()->addServiceUUID(SERVICE_UUID);
  server->getAdvertising()->start();
  Serial.println("NeuroPulse BLE bridge ready");
}

void loop() {
  while (Serial2.available()) {
    char c = (char)Serial2.read();
    if (c == '\n') {
      sendLine(line + "\n");
      line = "";
    } else if (c != '\r' && line.length() < 128) {
      line += c;
    } else if (line.length() >= 128) {
      line = ""; // discard an overlong malformed record
    }
  }
  delay(1);
}
