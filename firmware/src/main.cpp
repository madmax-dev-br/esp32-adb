// ESP32 Wi-Fi AP + TCP port forwarder.
//
//   Wi-Fi device --> ESP32 (192.168.4.1:80 / :8080) --> phone on this AP (:8080)
//   phone :8080 is `adb reverse tcp:8080 tcp:8080` --> Mac localhost:8080
//
// Nothing runs on the Mac except adb and the server. The ESP32 finds the phone
// by probing the AP's DHCP clients for an open TCP 8080.
#include <Arduino.h>
#include <WiFi.h>
#include <DNSServer.h>

#define AP_SSID "ESP32-ADB-TUNEL"
#define AP_PASS "adbtunel"
#define TARGET_PORT 8080      // port adb reverse listens on in the phone
#define MAX_PAIRS 8
#define BUF 1460

WiFiServer srv8080(8080);
WiFiServer srv80(80);
DNSServer dns;

struct Pair { WiFiClient a, b; bool on = false; };
Pair pairs[MAX_PAIRS];
IPAddress target;            // cached phone IP (0.0.0.0 = unknown)
uint8_t buf[BUF];

// 8080: adb reverse port (when the phone's adbd listens on all interfaces).
// 8888: fallback relay `adb shell nc -L -p 8888 nc 127.0.0.1 8080` for phones
//       whose adbd binds the reverse port to localhost only.
const uint16_t PORTS[] = {TARGET_PORT, 8888};
uint16_t targetPort = TARGET_PORT;

bool connectTarget(WiFiClient &out, IPAddress from) {
  if (target != IPAddress(0, 0, 0, 0) && out.connect(target, targetPort, 1500)) return true;
  // Probe DHCP range 192.168.4.2..21; the phone is the one answering.
  for (uint16_t port : PORTS) {
    for (int h = 2; h <= 21; h++) {
      IPAddress ip(192, 168, 4, h);
      if (out.connect(ip, port, 200)) {
        if (target != ip || targetPort != port)
          Serial.printf("phone/target found at %s:%u\n", ip.toString().c_str(), port);
        target = ip;
        targetPort = port;
        return true;
      }
    }
  }
  target = IPAddress(0, 0, 0, 0);
  return false;
}

void accept(WiFiServer &srv) {
  WiFiClient c = srv.accept();
  if (!c) return;
  int s = -1;
  for (int i = 0; i < MAX_PAIRS; i++) if (!pairs[i].on) { s = i; break; }
  if (s < 0) { c.stop(); return; }
  WiFiClient t;
  if (!connectTarget(t, c.remoteIP())) {
    Serial.println("no target (is the phone on the AP with adb reverse tcp:8080?)");
    c.print("HTTP/1.0 502 Bad Gateway\r\nContent-Type: text/plain\r\n\r\n"
            "ESP32: celular com adb reverse nao encontrado nesta rede\r\n");
    c.stop();
    return;
  }
  c.setNoDelay(true); t.setNoDelay(true);
  pairs[s].a = c; pairs[s].b = t; pairs[s].on = true;
  Serial.printf("[%d] %s -> %s:%d\n", s, c.remoteIP().toString().c_str(),
                target.toString().c_str(), targetPort);
}

// Move what is available from src to dst; returns false when src is finished.
bool pump(WiFiClient &src, WiFiClient &dst) {
  int n = src.available();
  if (n > 0) {
    n = src.read(buf, n > BUF ? BUF : n);
    if (n > 0) dst.write(buf, n);
    return true;
  }
  return src.connected();
}

void setup() {
  Serial.begin(115200);
  WiFi.mode(WIFI_AP);
  WiFi.softAP(AP_SSID, AP_PASS);
  WiFi.setSleep(false);
  dns.start(53, "*", WiFi.softAPIP());  // any hostname -> 192.168.4.1
  srv8080.begin(); srv80.begin();
  srv8080.setNoDelay(true); srv80.setNoDelay(true);
  Serial.printf("AP %s up at %s\n", AP_SSID, WiFi.softAPIP().toString().c_str());
}

void loop() {
  dns.processNextRequest();
  accept(srv8080);
  accept(srv80);
  for (int i = 0; i < MAX_PAIRS; i++) {
    Pair &p = pairs[i];
    if (!p.on) continue;
    bool ra = pump(p.a, p.b);
    bool rb = pump(p.b, p.a);
    if (!ra || !rb) {
      // drain whatever is left on the side still open, then close both
      while (p.b.available()) { int n = p.b.read(buf, BUF); if (n > 0) p.a.write(buf, n); }
      while (p.a.available()) { int n = p.a.read(buf, BUF); if (n > 0) p.b.write(buf, n); }
      p.a.stop(); p.b.stop(); p.on = false;
      Serial.printf("[%d] closed\n", i);
    }
  }
  delay(1);
}
