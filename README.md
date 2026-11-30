# esp32-adb — Wi-Fi do ESP32 até o Mac via `adb reverse`

Qualquer dispositivo conectado ao Wi-Fi do ESP32 acessa um servidor rodando na
porta **8080 do Mac**. O caminho passa por um celular Android ligado ao Mac por USB,
usando só `adb reverse`: **sem app no celular e sem ponte serial no Mac**.

```
iPhone / notebook / qualquer cliente Wi-Fi
        │  http://192.168.4.1:8080  (ou :80, ou qualquer hostname)
        ▼
ESP32  ── AP "ESP32-ADB-TUNEL" (192.168.4.1) + DNS captivo + repasse TCP
        │  conecta em <IP do celular>:8080 na rede do próprio AP
        ▼
Celular Android (cliente do AP do ESP32, ligado ao Mac por USB)
        │  adb reverse tcp:8080 tcp:8080
        ▼
Mac  ── localhost:8080 (seu servidor)
```

## Como funciona

- O **ESP32** cria a rede Wi-Fi, responde a qualquer consulta DNS com o próprio IP
  e aceita conexões TCP nas portas **80** e **8080**.
- Cada conexão é repassada para o **celular**, que também está conectado ao AP.
  O ESP32 acha o celular sozinho, testando a porta 8080 de 192.168.4.2 até .21,
  e guarda o IP que respondeu.
- No celular, o `adb reverse tcp:8080 tcp:8080` faz a porta 8080 apontar para a 8080 do Mac.
  No aparelho testado (ASUS ROG Phone 5, Android 13), o `adbd` escuta essa porta em
  todas as interfaces, então o ESP32 consegue alcançá-la pelo Wi-Fi.

## Requisitos

- ESP32 (testado no ESP32-D0WDQ6 clássico, placa `esp32dev`)
- Celular Android com depuração USB ativa, ligado ao Mac
- `adb` (Android platform-tools)
- [PlatformIO](https://platformio.org/): `uv tool install platformio` ou `pip install platformio`

## Uso

1. **Gravar o firmware** (uma vez, com o ESP32 no USB):
   ```bash
   cd firmware && pio run -t upload
   ```
2. **Plugar o celular** no computador por USB, com a depuração USB ativa e o modo
   "Transferência de arquivos". O cabo precisa ser de dados.
3. **Ligar o túnel**, em qualquer computador:
   ```bash
   ./start.sh
   ```
   O script verifica e corrige cada peça e mostra ✔ ou ✘ em cada uma:
   - celular no adb;
   - servidor na 8080 (se não houver, sobe a página de teste de `server/`);
   - `adb reverse`;
   - porta acessível pelo Wi-Fi (se não for, liga o relay `nc`);
   - celular no Wi-Fi do ESP32 (se não estiver, abre as configurações de Wi-Fi para você escolher a rede).

   No fim, faz um teste ponta a ponta. Depois **fica vigiando** e refaz o
   `adb reverse` se o cabo for replugado. Para só configurar e sair, use `./start.sh --once`.
   Para outro servidor/porta: `PORT=3000 ./start.sh`. Se a porta mudar, o firmware também precisa mudar.
4. **Em outro dispositivo**, conecte no `ESP32-ADB-TUNEL` (senha padrão `adbtunel`)
   e abra `http://192.168.4.1:8080`.
   No iPhone, se aparecer a tela de portal, toque em *Cancelar* → *Usar Sem Internet*.

## Não funcionou em outro computador?

Rode `./start.sh` nele. Os motivos mais comuns:
- **`adb reverse` sumiu.** Ele é apagado sempre que o cabo sai ou o adb reinicia,
  e precisa ser refeito em cada computador. O `start.sh` faz isso e vigia.
- **O celular saiu do Wi-Fi do ESP32.** O Android troca sozinho para uma rede salva com
  internet (Wi-Fi da empresa, de casa). Mantenha o celular no `ESP32-ADB-TUNEL`, ou "esqueça"
  as outras redes durante o uso.
- **Nada escutando na 8080** do computador novo.
- **Celular não aparece no adb:** cabo só de carga, hub USB sem dados, depuração USB
  não autorizada naquele computador (aceite o aviso no celular) ou adb bloqueado pela TI.
- **Mensagem `ESP32: celular com adb reverse nao encontrado`** no navegador: o ESP32 está
  funcionando, mas não achou o celular na rede dele.

## Configuração

Em [`firmware/src/main.cpp`](firmware/src/main.cpp):

| Constante     | Padrão            | Descrição                                   |
|---------------|-------------------|---------------------------------------------|
| `AP_SSID`     | `ESP32-ADB-TUNEL` | Nome da rede                                |
| `AP_PASS`     | `adbtunel`        | Senha WPA2 (mín. 8 caracteres) — **troque** |
| `TARGET_PORT` | `8080`            | Porta do `adb reverse` no celular           |
| `MAX_PAIRS`   | `8`               | Conexões simultâneas                        |

Log do ESP32: `cd firmware && pio device monitor` (115200 baud).

## Limitações e soluções

- O celular precisa **ficar no Wi-Fi do ESP32**, porque é ele que faz a ponte até o USB.
  Enquanto isso, ele fica sem internet pelo Wi-Fi.
- O ESP32 clássico não tem USB nativo (só um conversor serial). Por isso ele não
  conversa direto com o Android sem um app, e o caminho passa pelo Wi-Fi do celular.
- **VPN no cliente:** VPNs como o NordVPN capturam o DNS, então o DNS captivo não pega.
  Use o IP `192.168.4.1` direto.
- **`adbd` que só escuta em localhost** (outros aparelhos/versões): o `start.sh` detecta isso
  e liga um relay sem instalar app (`adb shell nc -L -p 8888 nc 127.0.0.1 8080`). O ESP32 tenta
  a 8080 e depois a 8888 automaticamente.
- O Android não deixa o shell do adb trocar de rede (`cmd wifi connect-network` é
  bloqueado). A conexão ao AP precisa ser feita pela tela de Configurações.

## Estrutura

```
firmware/   firmware PlatformIO (Arduino) do ESP32
server/     página de teste servida na 8080
start.sh    verifica/corrige o túnel, testa ponta a ponta e vigia reconexões
```
