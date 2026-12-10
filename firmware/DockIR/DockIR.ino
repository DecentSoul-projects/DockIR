// DockIR firmware - generic USB-serial IR blaster for ESP32 boards.
//
// The PC side does all protocol encoding; this firmware only plays raw
// mark/space timings on a modulated carrier (ESP32 LEDC hardware PWM).
//
// Serial protocol (115200 baud, one command per line, every reply is one line):
//   PING                             -> "DOCKIR <version>"
//   SEND <freq> <d1> <d2> ...        -> "OK"      send timings once (d1 = mark, d2 = space, ...)
//   SAVE <freq> <d1> <d2> ...        -> "OK"      store what a button PRESS sends
//   SAVEHOLD <freq> <d1> <d2> ...    -> "OK"      store what a button HOLD (1 s) sends      (1.1+)
//   FIRE / FIREHOLD                  -> "OK" | "NOCODE"   send the stored press / hold code
//   CLEAR / CLEARHOLD                -> "OK"      forget the stored press / hold code
//   PIN <gpio>                       -> "OK"      change and store the IR output pin
//   INFO                             -> "PIN <gpio> SAVED <n> HOLD <n>"
//   LEDTEST                          -> "OK"      IR LED steadily on for 3 s (phone-camera check)
//   HDMI3                            -> same as FIRE (compatibility with the first prototype)
//
// Button: if no hold code is stored, a press sends the press code immediately.
// If a hold code is stored, a short press sends the press code on release, and
// holding for HOLD_MS sends the hold code.
//
// Default pins are for the M5Stack AtomS3 Lite. Other boards override them at build
// time (DockIR.ps1 does this per board profile), e.g.
//   arduino-cli compile --build-property "compiler.cpp.extra_flags=-DDOCKIR_IR_PIN=4 -DDOCKIR_BTN_PIN=0 -DDOCKIR_RGB_PIN=-1"
// -1 means "not present".

#include <Preferences.h>

#define DOCKIR_VERSION "1.1"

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

const size_t   MAX_TIMINGS = 1024;
const uint8_t  DUTY        = 85;      // ~33% of 255
const uint32_t HOLD_MS     = 1000;
const uint32_t DEBOUNCE_MS = 30;

struct Slot {
  const char* freqKey;
  const char* dataKey;
  uint32_t freq;
  uint16_t count;
  uint32_t t[MAX_TIMINGS];
};

Preferences prefs;
int irPin = DEFAULT_IR_PIN;
uint32_t carrierHz = 38000;

Slot pressSlot = { "freq", "t", 0, 0, {} };     // keys kept from 1.0 so stored codes survive the update
Slot holdSlot  = { "hfreq", "ht", 0, 0, {} };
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

void loadSlot(Slot& s) {
  s.freq = prefs.getUInt(s.freqKey, 0);
  size_t bytes = prefs.getBytesLength(s.dataKey);
  s.count = 0;
  if (s.freq && bytes && bytes <= sizeof(s.t)) {
    prefs.getBytes(s.dataKey, s.t, bytes);
    s.count = bytes / sizeof(uint32_t);
  }
}

void storeSlot(Slot& s, uint32_t freq, const uint32_t* t, size_t n) {
  prefs.putUInt(s.freqKey, freq);
  prefs.putBytes(s.dataKey, t, n * sizeof(uint32_t));
  memcpy(s.t, t, n * sizeof(uint32_t));
  s.freq = freq;
  s.count = n;
}

void clearSlot(Slot& s) {
  prefs.remove(s.freqKey);
  prefs.remove(s.dataKey);
  s.count = 0;
}

bool fireSlot(Slot& s) {
  if (!s.count) {
    led(40, 0, 0); delay(200); led(0, 0, 0);   // red blink = nothing stored
    return false;
  }
  sendTimings(s.freq, s.t, s.count);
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
  } else if (cmd == "SEND" || cmd == "SAVE" || cmd == "SAVEHOLD") {
    uint32_t freq;
    size_t n = parseTimings(arg.c_str(), freq, workTimings);
    if (!n) { Serial.println("ERR timings"); return; }
    if (cmd == "SEND") sendTimings(freq, workTimings, n);
    else storeSlot(cmd == "SAVE" ? pressSlot : holdSlot, freq, workTimings, n);
    Serial.println("OK");
  } else if (cmd == "FIRE" || cmd == "HDMI3") {
    Serial.println(fireSlot(pressSlot) ? "OK" : "NOCODE");
  } else if (cmd == "FIREHOLD") {
    Serial.println(fireSlot(holdSlot) ? "OK" : "NOCODE");
  } else if (cmd == "CLEAR") {
    clearSlot(pressSlot);
    Serial.println("OK");
  } else if (cmd == "CLEARHOLD") {
    clearSlot(holdSlot);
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
    Serial.printf("PIN %d SAVED %u HOLD %u\n", irPin, pressSlot.count, holdSlot.count);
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

void pollButton() {
  static bool down = false;          // debounced state
  static uint32_t changedAt = 0;
  static uint32_t pressedAt = 0;
  static bool handled = false;       // press already acted on (immediate press or hold fired)

  bool raw = digitalRead(BTN_PIN) == LOW;
  uint32_t now = millis();
  if (raw != down) {
    if (now - changedAt < DEBOUNCE_MS) return;
    changedAt = now;
    down = raw;
    if (down) {                                  // pressed
      pressedAt = now;
      handled = false;
      if (!holdSlot.count) { fireSlot(pressSlot); handled = true; }
    } else if (!handled) {                       // released before the hold time
      fireSlot(pressSlot);
    }
    return;
  }
  changedAt = now;
  if (down && !handled && holdSlot.count && now - pressedAt >= HOLD_MS) {
    fireSlot(holdSlot);
    handled = true;
  }
}

void setup() {
  Serial.setRxBufferSize(8192);
  Serial.begin(115200);
  prefs.begin("dockir", false);
  irPin = prefs.getInt("pin", DEFAULT_IR_PIN);
  loadSlot(pressSlot);
  loadSlot(holdSlot);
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
  if (BTN_PIN >= 0) pollButton();
}
