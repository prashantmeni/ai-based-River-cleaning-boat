================================================================================
  RiverClean Boat - ESP32 Main Controller (Arduino IDE Sketch)
================================================================================

REQUIRED LIBRARIES (install via Arduino Library Manager):
  - WebSockets by Links2004 (^2.0.0)
  - PubSubClient by Nick O'Leary (^2.8)
  - BluetoothSerial (included with ESP32 Arduino framework)
  - WiFi (included with ESP32 Arduino framework)

BOARD SETTINGS:
  - Board: ESP32 Dev Module
  - Flash Mode: dio
  - Flash Size: 4MB
  - Upload Speed: 115200
  - Monitor Speed: 115200

PIN ASSIGNMENTS (see boat_config.h):
  - Motor Left ENA (PWM): GPIO25  (remove jumper cap!)
  - Motor Left IN1 (Dir A): GPIO17
  - Motor Left IN2 (Dir B): GPIO16
  - Motor Right ENB (PWM): GPIO27 (remove jumper cap!)
  - Motor Right IN3 (Dir A): GPIO14
  - Motor Right IN4 (Dir B): GPIO19
  - Ultrasonic Left TRIG: GPIO32
  - Ultrasonic Left ECHO: GPIO33 (5V->3.3V divider required!)
  - Ultrasonic Right TRIG: NOT USED (bin status only)
  - Ultrasonic Right ECHO: GPIO15 (spare)
  - Conveyor EN (PWM): GPIO23 (remove jumper cap!)
  - Conveyor IN1: GPIO22 (fixed HIGH)
  - Conveyor IN2: GPIO21 (fixed LOW)
  - GPS UART RX: GPIO4 (NMEA @9600)
  - GPS UART TX: GPIO13
  - TDS Sensor ADC: GPIO34 (ADC1_CH6, 0-2.3V max, NEVER >3.6V)
  - Buzzer: GPIO5
  - Status LED Red: GPIO26 (fault / not ready)
  - Status LED Green: GPIO18 (ready)
  - Status LED Blue: GPIO2 (Internet blink / solid)
  - CAM Flash LED: GPIO4 (via ESP-NOW cmd 9)

IMPORTANT: Remove ENA/ENB jumper caps on L298N driver boards!
ESP-NOW runs on Wi-Fi channel 1. The main controller hosts a WPA2 SoftAP
"RiverClean-Boat" (password: riverclean2026) on IP 192.168.4.1 port 81
for the WebSocket dashboard gateway.

FLASHING INSTRUCTIONS:
1. Install Arduino IDE (https://www.arduino.cc/)
2. Add ESP32 board manager URL: https://raw.githubusercontent.com/espressif/arduino-esp32/gh-pages/package_esp32_index.json
3. Install ESP32 Arduino package via Board Manager
4. Install required libraries via Library Manager (WebSockets, PubSubClient)
5. Extract this zip, open main.ino in Arduino IDE
6. Select Tools > Board > ESP32 Arduino > ESP32 Dev Module
7. Select Tools > Port > COMx (your ESP32 port)
8. Click Upload (hold GPIO0 to GND and press Reset if needed)

================================================================================