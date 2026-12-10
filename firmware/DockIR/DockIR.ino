// DockIR firmware - generic USB-serial IR blaster for ESP32 boards.
//
// The PC side does all protocol encoding; this firmware only plays raw
// mark/space timings on a modulated carrier (ESP32 LEDC hardware PWM).
//
// Serial protocol (115200 baud, one command per line, every reply is one line):
//   PING                         -> "DOCKIR <version>"
//   SEND <freq> <d1> <d2> ...    -> "OK"      send timings once (d1 = mark, d2 = space, ...)
//   SAVE <freq> <d1> <d2> ...    -> "OK"      store timings for the physical button and FIRE
//   FIRE                         -> "OK" | "NOCODE"   send the stored timings
//   CLEAR                        -> "OK"      forget the stored timings
//   PIN <gpio>                   -> "OK"      change and store the IR output pin
//   INFO                         -> "PIN <gpio> SAVED <n>"
//   LEDTEST                      -> "OK"      IR LED steadily on for 3 s (phone-camera check)
//   HDMI3                        -> same as FIRE (compatibility with the first prototype)
//
// Default pins are for the M5Stack AtomS3 Lite. Other boards override them at build
// time (DockIR.ps1 does this per board profile), e.g.
//   arduino-cli compile --build-property "compiler.cpp.extra_flags=-DDOCKIR_IR_PIN=4 -DDOCKIR_BTN_PIN=0 -DDOCKIR_RGB_PIN=-1"
// -1 means "not present".

#include <Preferences.h>

#define DOCKIR_VERSION "1.0"

#ifndef DOCKIR_IR_PIN
#define DOCKIR_IR_PIN 4      // AtomS3 Lite built-in IR LED (Grove port: 2)
#endif
#ifndef DOCKIR_BTN_PIN
#define DOCKIR_BTN_PIN 41    // AtomS3 Lite top button
#endif
#ifndef DOCKIR_RGB_PIN
#define DOCKIR_RGB_PIN 35    // AtomS3 Lite WS2812 LED
#endif

const int DEFAULT_IR_PIN = DOCKIR_IR_PIN;
const int BTN_PIN        = DOCKIR_BTN_PIN;
const int RGB_PIN        = DOCKIR_RGB_PIN;

const size_t MAX_TIMINGS = 1024;
const uint8_t DUTY = 85;         // ~33% of 255

Preferences prefs;
int irPin = DEFAULT_IR_PIN;
uint32_t carrierHz = 38000;

uint32_t savedFreq = 0;
uint16_t savedCount = 0;
uint32_t savedTimings[MAX_TIMINGS];

uint32_t workTimings[MAX_TIMINGS];

void led(uint8_t r, uint8_t g, uint8_t b) {
  if (RGB_PIN >= 0) rgbLedWrite(RGB_PIN, r, g, b);
}

void irAttach(uint32_t freq) {
  ledcDetach(irPin);
  ledcAttach(irPin, freq, 8);
  ledcWrite(irPin, 0);
  carrierHz = freq;
}

void sendTimings(uint32_t freq, const uint32_t* t, size_t n) {
  if (freq < 10000 || freq > 100000) freq = 38000;
  if (freq != carrierHz) irAttach(freq);
  led(0, 40, 0);
  for (size_t i = 0; i < n; i++) {
    ledcWrite(irPin, (i % 2 == 0) ? DUTY : 0);   // even index = mark, odd = space
    delayMicroseconds(t[i]);
  }
  ledcWrite(irPin, 0);
  led(0, 0, 0);
}

// Parses "<freq> <d1> <d2> ..." into freq/out. Returns timing count, 0 on error.
size_t parseTimings(const char* s, uint32_t& freq, uint32_t* out) {
  char* end;
  freq = strtoul(s, &end, 10);
  if (end == s) return 0;
  size_t n = 0;
  s = end;
  while (n < MAX_TIMINGS) {
    uint32_t v = strtoul(s, &end, 10);
    if (end == s) break;
    out[n++] = v;
    s = end;
  }
  return n;
}

void loadSaved() {
  irPin = prefs.getInt("pin", DEFAULT_IR_PIN);
  savedFreq = prefs.getUInt("freq", 0);
  size_t bytes = prefs.getBytesLength("t");
  savedCount = 0;
  if (savedFreq && bytes && bytes <= sizeof(savedTimings)) {
    prefs.getBytes("t", savedTimings, bytes);
    savedCount = bytes / sizeof(uint32_t);
  }
}

bool fireSaved() {
  if (!savedCount) {
    led(40, 0, 0); delay(200); led(0, 0, 0);   // red blink = nothing stored
    return false;
  }
  sendTimings(savedFreq, savedTimings, savedCount);
  return true;
}

void handle(String line) {
  line.trim();
  int sp = line.indexOf(' ');
  String cmd = (sp < 0) ? line : line.substring(0, sp);
  String arg = (sp < 0) ? "" : line.substring(sp + 1);
  cmd.toUpperCase();

  if (cmd == "PING") {
    Serial.println("DOCKIR " DOCKIR_VERSION);
  } else if (cmd == "SEND" || cmd == "SAVE") {
    uint32_t freq;
    size_t n = parseTimings(arg.c_str(), freq, workTimings);
    if (!n) { Serial.println("ERR timings"); return; }
    if (cmd == "SAVE") {
      prefs.putUInt("freq", freq);
      prefs.putBytes("t", workTimings, n * sizeof(uint32_t));
      memcpy(savedTimings, workTimings, n * sizeof(uint32_t));
      savedFreq = freq;
      savedCount = n;
    } else {
      sendTimings(freq, workTimings, n);
    }
    Serial.println("OK");
  } else if (cmd == "FIRE" || cmd == "HDMI3") {
    Serial.println(fireSaved() ? "OK" : "NOCODE");
  } else if (cmd == "CLEAR") {
    prefs.remove("freq");
    prefs.remove("t");
    savedCount = 0;
    Serial.println("OK");
  } else if (cmd == "PIN") {
    int p = arg.toInt();
    if (p < 0 || p > 48) { Serial.println("ERR pin"); return; }
    ledcWrite(irPin, 0);
    ledcDetach(irPin);
    irPin = p;
    prefs.putInt("pin", irPin);
    irAttach(carrierHz);
    Serial.println("OK");
  } else if (cmd == "INFO") {
    Serial.printf("PIN %d SAVED %u\n", irPin, savedCount);
  } else if (cmd == "LEDTEST") {
    led(40, 0, 0);
    ledcDetach(irPin);
    pinMode(irPin, OUTPUT);
    digitalWrite(irPin, HIGH);
    delay(3000);
    digitalWrite(irPin, LOW);
    irAttach(carrierHz);
    led(0, 0, 0);
    Serial.println("OK");
  } else if (cmd.length()) {
    Serial.println("ERR unknown");
  }
}

void setup() {
  Serial.setRxBufferSize(8192);
  Serial.begin(115200);
  prefs.begin("dockir", false);
  loadSaved();
  if (BTN_PIN >= 0) pinMode(BTN_PIN, INPUT_PULLUP);
  irAttach(38000);
  led(0, 0, 40); delay(300); led(0, 0, 0);     // blue blink = booted
}

void loop() {
  static String buf;
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\n') { handle(buf); buf = ""; }
    else if (c != '\r' && buf.length() < 8000) buf += c;
  }

  if (BTN_PIN >= 0) {
    static bool last = HIGH;
    bool now = digitalRead(BTN_PIN);
    if (last == HIGH && now == LOW) { fireSaved(); delay(250); }
    last = now;
  }
}
