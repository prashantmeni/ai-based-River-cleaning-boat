================================================================================
  RiverClean Boat - ESP32-CAM AI Vision Unit (Arduino IDE Sketch)
================================================================================

REQUIRED LIBRARIES (install via Arduino Library Manager):
  - ESP32 Arduino Camera (esp_camera) - included with ESP32 Arduino framework
  - WiFi (included with ESP32 Arduino framework)

BOARD SETTINGS:
  - Board: AI Thinker ESP32-CAM
  - Flash Mode: dio
  - Flash Size: 4MB
  - Upload Speed: 115200
  - Monitor Speed: 115200
  - Partition Scheme: Default 4MB with spiffs

PIN ASSIGNMENTS (see ai_config.h):
  - Camera Pins (AI-Thinker fixed - DO NOT REPURPOSE):
    D0: GPIO4, D1: GPIO5, D2: GPIO18, D3: GPIO19
    D4: GPIO21, D5: GPIO36, D6: GPIO39, D7: GPIO34
    XCLK: GPIO0, PCLK: GPIO22, VSYNC: GPIO25, HREF: GPIO23
    SDA: GPIO26, SCL: GPIO27, PWDN: GPIO32, RESET: -1
  - Camera Flash LED: GPIO4
  - Status LED: GPIO33 (built-in LED)
  - Camera Frame Size: QQVGA (160x120 grayscale)
  - Model Input: 96x96 grayscale
  - Confidence Threshold: 70

ESP-NOW:
  - Channel: 1 (fixed)
  - Peer: Broadcast (FF:FF:FF:FF:FF:FF)
  - No pairing required

Wi-Fi:
  - Tries router "Redmi 12" first, then "Laxmi_Venkateshwar_Krupa"
  - Falls back to SoftAP "RiverClean-Boat" (password: riverclean2026)
  - Stream server on port 8080 (/stream endpoint)

IMPORTANT: GPIO0 must be pulled LOW during boot to enter flash mode.
Camera pins are FIXED on AI-Thinker ESP32-CAM - do not repurpose!
Camera flash LED (GPIO4) is shared with camera data - avoid using for other purposes.

FLASHING INSTRUCTIONS:
1. Install Arduino IDE (https://www.arduino.cc/)
2. Add ESP32 board manager URL: https://raw.githubusercontent.com/espressif/arduino-esp32/gh-pages/package_esp32_index.json
3. Install ESP32 Arduino package via Board Manager
4. Extract this zip, open main.ino in Arduino IDE
5. Select Tools > Board > ESP32 Arduino > AI Thinker ESP32-CAM
6. Select Tools > Port > COMx (your ESP32-CAM port)
7. Click Upload (connect GPIO0 to GND, press Reset, release GPIO0)

================================================================================