#!/bin/sh
# Liga o túnel: Wi-Fi do ESP32 -> celular (no AP do ESP) -> adb reverse -> Mac:8080
# Pré-requisito: celular conectado via USB (adb) e no Wi-Fi "ESP32-ADB-TUNEL".
adb reverse tcp:8080 tcp:8080 && adb reverse --list
echo "IP do celular no AP do ESP:"; adb shell ip -4 addr show wlan0 | grep inet
echo "Teste: adb shell curl -s http://192.168.4.1:8080/"
