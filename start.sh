#!/bin/sh
# Liga e mantém o túnel: Wi-Fi do ESP32 -> celular (no AP do ESP) -> adb reverse -> Mac:PORT
#
#   ./start.sh            verifica tudo, testa ponta a ponta e fica vigiando
#   ./start.sh --once     só configura e testa, sem vigiar
#
# Variáveis: PORT (padrão 8080), TEST_SERVER=0 para não subir o servidor de teste.
# O adb reverse some sempre que o cabo sai ou o adb reinicia; o modo vigia refaz sozinho.

PORT="${PORT:-8080}"
RELAY_PORT=8888
SSID="ESP32-ADB-TUNEL"
DIR="$(cd "$(dirname "$0")" && pwd)"
ONCE=0; [ "$1" = "--once" ] && ONCE=1

ok()   { printf '  \033[32m✔\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }
err()  { printf '  \033[31m✘\033[0m %s\n' "$*"; }

command -v adb >/dev/null 2>&1 || { err "adb não encontrado (instale o Android platform-tools)"; exit 1; }

phone_state() { adb get-state 2>/dev/null; }

wait_phone() {
  st="$(phone_state)"
  [ "$st" = "device" ] && return 0
  if [ "$(adb devices | grep -c unauthorized)" -gt 0 ]; then
    warn "celular sem autorização: desbloqueie e aceite 'Permitir depuração USB'"
  else
    warn "celular não encontrado no USB (cabo de dados? modo 'Transferência de arquivos'? depuração USB?)"
  fi
  adb wait-for-device
  ok "celular conectado: $(adb shell getprop ro.product.model | tr -d '\r')"
}

mac_server() {
  if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    ok "servidor no Mac escutando na $PORT"
  elif [ "${TEST_SERVER:-1}" = "1" ]; then
    (cd "$DIR/server" && nohup python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 &)
    sleep 1
    ok "nenhum servidor na $PORT: subi o servidor de teste ($DIR/server)"
  else
    err "nada escutando na porta $PORT do Mac"
  fi
}

reverse() {
  adb reverse "tcp:$PORT" "tcp:$PORT" >/dev/null && ok "adb reverse tcp:$PORT -> Mac:$PORT"
}

# The ESP32 reaches the phone over Wi-Fi, so the reverse port must listen on all
# interfaces. If this phone's adbd binds it to localhost only, run a no-app relay.
check_bind() {
  hex=$(printf '%04X' "$PORT")
  line=$(adb shell "grep -i ':$hex .* 0A ' /proc/net/tcp /proc/net/tcp6" 2>/dev/null)
  if echo "$line" | grep -qE ' (0{8}|0{32}):'"$hex"; then
    ok "porta $PORT do celular aceita conexões do Wi-Fi"
  else
    warn "adbd escuta a $PORT só em localhost: ligando relay nc na $RELAY_PORT"
    adb shell "nohup nc -L -p $RELAY_PORT nc 127.0.0.1 $PORT </dev/null >/dev/null 2>&1 &"
  fi
}

phone_ip() { adb shell ip -4 addr show wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\).*/\1/p' | head -1; }

on_esp_wifi() {
  ip="$(phone_ip)"
  case "$ip" in
    192.168.4.*) ok "celular no Wi-Fi do ESP32 ($ip)"; return 0 ;;
  esac
  warn "celular não está no $SSID (IP atual: ${ip:-nenhum})"
  warn "abri as configurações de Wi-Fi no celular: escolha $SSID e mantenha mesmo 'sem internet'"
  adb shell am start -a android.settings.WIFI_SETTINGS >/dev/null 2>&1
  i=0
  while [ $i -lt 60 ]; do
    sleep 2; i=$((i + 1))
    case "$(phone_ip)" in 192.168.4.*) ok "celular no Wi-Fi do ESP32 ($(phone_ip))"; return 0 ;; esac
  done
  err "o celular não entrou no $SSID"
  return 1
}

e2e() {
  code=$(adb shell "curl -s -m 15 -o /dev/null -w '%{http_code}' http://192.168.4.1:$PORT/" 2>/dev/null | tr -d '\r')
  case "$code" in
    502) err "ESP32 não achou o celular (reverse ativo? celular no $SSID?)"; return 1 ;;
    000|"") err "sem resposta do ESP32 em 192.168.4.1 (ESP32 ligado?)"; return 1 ;;
    *) ok "teste ponta a ponta: celular -> ESP32 -> adb -> Mac respondeu HTTP $code"; return 0 ;;
  esac
}

echo "== túnel ESP32 -> adb -> Mac:$PORT =="
wait_phone
mac_server
reverse
check_bind
on_esp_wifi && e2e
echo "Outros dispositivos: conectem no $SSID e abram http://192.168.4.1:$PORT"

[ "$ONCE" = "1" ] && exit 0

echo "== vigiando (Ctrl+C para sair): refaço o reverse se o celular reconectar =="
was_on=1
while true; do
  sleep 3
  if [ "$(phone_state)" != "device" ]; then
    [ $was_on = 1 ] && warn "celular desconectou do USB, aguardando..."
    was_on=0
    continue
  fi
  if [ $was_on = 0 ] || ! adb reverse --list 2>/dev/null | grep -q "tcp:$PORT"; then
    was_on=1
    ok "celular de volta: reconfigurando"
    reverse; check_bind
    case "$(phone_ip)" in 192.168.4.*) e2e ;; *) warn "celular fora do $SSID (Android troca para redes com internet)";; esac
  fi
done
