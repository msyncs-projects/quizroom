#!/usr/bin/env bash
# ==============================================================================
# Quizshow — Raspberry Pi QuizBox Ein-Befehl-Installer
# Verwandelt ein frisches Raspberry Pi OS Lite (64-Bit, Bookworm/Trixie) in eine
# schlüsselfertige Plug-&-Play-Quizkonsole (TV-Kiosk, Moderator-QR, Boot-Splash,
# PS3-Buzz-Controller-Support & Auto-Fallback-Hotspot "QuizBox").
#
# Verwendung:
#   curl -fsSL https://quizroom-azure.vercel.app/setup-pi.sh | sudo bash
#
# Optionale Umgebungsvariablen:
#   QUIZSHOW_BASE_URL   Basis-URL des Portals (Standard: https://quizroom-azure.vercel.app)
#   QUIZBOX_USER        Linux-Benutzer auf dem Pi (Standard: SUDO_USER oder erster UID-1000-User)
#   HOTSPOT_SSID        WLAN-Name für Fallback-Hotspot (Standard: QuizBox)
#   HOTSPOT_PASS        WLAN-Passwort für Fallback-Hotspot (Standard: quizshow2026)
# ==============================================================================
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Bitte mit sudo ausführen: curl -fsSL https://quizroom-azure.vercel.app/setup-pi.sh | sudo bash" >&2
  exit 1
fi

BASE_URL="${QUIZSHOW_BASE_URL:-https://quizroom-azure.vercel.app}"
BUNDLE_URL="${QUIZSHOW_BUNDLE_URL:-${BASE_URL%/}/quizshow-pi-bundle.tar.gz}"
HOTSPOT_NAME="${HOTSPOT_SSID:-QuizBox}"
HOTSPOT_SSID="${HOTSPOT_SSID:-QuizBox}"
HOTSPOT_PASS="${HOTSPOT_PASS:-quizshow2026}"
HOTSPOT_IP="10.42.0.1"

# Ziel-Benutzer ermitteln (SUDO_USER -> quizbox -> UID 1000)
TARGET_USER="${QUIZBOX_USER:-${SUDO_USER:-}}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = "root" ]; then
  if id -u quizbox >/dev/null 2>&1; then
    TARGET_USER="quizbox"
  else
    TARGET_USER="$(awk -F: '$3 == 1000 { print $1; exit }' /etc/passwd || true)"
  fi
fi
if [ -z "$TARGET_USER" ]; then
  echo "Kein normaler Benutzer gefunden. Bitte QUIZBOX_USER=<name> angeben." >&2
  exit 1
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
CURRENT_HOST="$(hostname)"
PUBLIC_HOST="${QUIZBOX_PUBLIC_HOST:-${CURRENT_HOST}.local}"

echo "============================================================"
echo "  QUIZSHOW — Raspberry Pi QuizBox Setup"
echo "  Benutzer:    ${TARGET_USER} (${TARGET_HOME})"
echo "  Hostname:    ${PUBLIC_HOST}"
echo "  Bundle-URL:  ${BUNDLE_URL}"
echo "============================================================"

# 1. Pakete installieren
echo "[1/7] Installiere Systempakete (Node.js, Chromium, Cage, Audio, Avahi, Hotspot)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y --no-install-recommends \
  nodejs \
  chromium \
  cage \
  pipewire-audio \
  fbi \
  avahi-daemon \
  dnsmasq-base \
  curl \
  ca-certificates \
  python3

# 2. Benutzer-Gruppen & PS3-Buzz-Controller udev-Regeln
echo "[2/7] Konfiguriere Geräte-Rechte und PS3-Buzz-Controller..."
usermod -aG video,render,input,audio,plugdev "$TARGET_USER" || true

cat > /etc/udev/rules.d/99-ps3-buzz.rules <<'UDEV'
# Sony PS3 Wireless Buzz! Receiver
SUBSYSTEM=="hidraw", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="1000", MODE="0666", GROUP="plugdev"
SUBSYSTEM=="usb", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="1000", MODE="0666", GROUP="plugdev"
# Sony Wired Buzz! Controller
SUBSYSTEM=="hidraw", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="0002", MODE="0666", GROUP="plugdev"
SUBSYSTEM=="usb", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="0002", MODE="0666", GROUP="plugdev"
UDEV
udevadm control --reload-rules && udevadm trigger || true

# 3. Quizshow-Bundle herunterladen und installieren
echo "[3/7] Lade Quizshow-Bundle herunter..."
mkdir -p /opt/quizshow/quizzes
TMP_TAR="$(mktemp /tmp/quizshow-pi-bundle.XXXXXX.tar.gz)"
trap 'rm -f "$TMP_TAR"' EXIT
curl -fsSL "$BUNDLE_URL" -o "$TMP_TAR"
tar -xzf "$TMP_TAR" -C /opt/quizshow
if [ -d /opt/quizshow/sample-quizzes ]; then
  cp -rn /opt/quizshow/sample-quizzes/* /opt/quizshow/quizzes/ 2>/dev/null || true
fi
chown -R "${TARGET_USER}:${TARGET_USER}" /opt/quizshow

# 4. Unsichtbarer 24x24 Mauszeiger & Chromium-Kiosk-Policy
echo "[4/7] Deaktiviere Mauszeiger und Browser-Popups..."
mkdir -p /etc/chromium/policies/managed
cat > /etc/chromium/policies/managed/quizshow-kiosk.json <<'POLICY'
{
  "TranslateEnabled": false,
  "PasswordManagerEnabled": false,
  "AutofillAddressEnabled": false,
  "AutofillCreditCardEnabled": false
}
POLICY

python3 - <<'PY'
import os, struct

base = "/usr/share/icons/quizbox-nocursor"
cdir = os.path.join(base, "cursors")
os.makedirs(cdir, exist_ok=True)
with open(os.path.join(base, "index.theme"), "w") as f:
    f.write("[Icon Theme]\nName=quizbox-nocursor\nComment=Invisible Kiosk Cursor\n")

size = 24
pixels = b"\x00" * (size * size * 4)
data = (
    b"Xcur"
    + struct.pack("<III", 16, 0x10000, 1)
    + struct.pack("<III", 0xfffd0002, size, 28)
    + struct.pack("<IIIIIIIII", 36, 0xfffd0002, size, 1, size, size, 0, 0, 0)
    + pixels
)

names = [
    "default", "left_ptr", "arrow", "pointer", "hand", "hand1", "hand2",
    "xterm", "text", "watch", "wait", "top_left_arrow", "crosshair",
    "grab", "grabbing", "move", "all-scroll", "not-allowed", "progress"
]
first = os.path.join(cdir, names[0])
with open(first, "wb") as f:
    f.write(data)
for name in names[1:]:
    dst = os.path.join(cdir, name)
    if os.path.lexists(dst):
        os.unlink(dst)
    os.symlink(names[0], dst)
PY

mkdir -p /usr/share/icons/default "${TARGET_HOME}/.icons/default"
cat > /usr/share/icons/default/index.theme <<'THEME'
[Icon Theme]
Inherits=quizbox-nocursor
THEME
cp /usr/share/icons/default/index.theme "${TARGET_HOME}/.icons/default/index.theme"
chown -R "${TARGET_USER}:${TARGET_USER}" "${TARGET_HOME}/.icons"

# 5. Auto-Fallback-Hotspot ("QuizBox") über NetworkManager
echo "[5/7] Richte WLAN Auto-Fallback-Hotspot (${HOTSPOT_SSID}) ein..."
if command -v nmcli >/dev/null 2>&1; then
  nmcli con delete "$HOTSPOT_NAME" >/dev/null 2>&1 || true
  nmcli con add \
    type wifi \
    ifname wlan0 \
    con-name "$HOTSPOT_NAME" \
    autoconnect no \
    ssid "$HOTSPOT_SSID" \
    mode ap \
    802-11-wireless.band bg \
    ipv4.method shared \
    ipv4.addresses "${HOTSPOT_IP}/24" \
    wifi-sec.key-mgmt wpa-psk \
    wifi-sec.psk "$HOTSPOT_PASS" >/dev/null 2>&1 || true
fi

cat > /opt/quizshow/ensure-network.sh <<NETSH
#!/usr/bin/env bash
set -euo pipefail

HOTSPOT_NAME="${HOTSPOT_NAME}"
HOTSPOT_SSID="${HOTSPOT_SSID}"
HOTSPOT_PASS="${HOTSPOT_PASS}"
HOTSPOT_IP="${HOTSPOT_IP}"
STATUS_DIR="/run/quizshow"
STATUS_FILE="\${STATUS_DIR}/network-mode.json"

mkdir -p "\$STATUS_DIR"

if ! command -v nmcli >/dev/null 2>&1; then
  printf '{"mode":"lan"}\n' > "\$STATUS_FILE"
  chmod 644 "\$STATUS_FILE"
  exit 0
fi

is_lan_connected() {
  nmcli -t -f DEVICE,STATE,CONNECTION dev status | awk -F: -v hs="\$HOTSPOT_NAME" '
    (\$1 == "eth0" || \$1 == "wlan0") && \$2 == "connected" && \$3 != hs { found=1 }
    END { exit(found ? 0 : 1) }
  '
}

for _ in \$(seq 1 15); do
  if is_lan_connected; then
    printf '{"mode":"lan"}\n' > "\$STATUS_FILE"
    chmod 644 "\$STATUS_FILE"
    exit 0
  fi
  sleep 1
done

nmcli con up "\$HOTSPOT_NAME" || true
printf '{"mode":"hotspot","ssid":"%s","password":"%s","ip":"%s"}\n' \
  "\$HOTSPOT_SSID" "\$HOTSPOT_PASS" "\$HOTSPOT_IP" > "\$STATUS_FILE"
chmod 644 "\$STATUS_FILE"
NETSH
chmod +x /opt/quizshow/ensure-network.sh

cat > /usr/local/bin/quizbox-hotspot <<TOGGLE
#!/usr/bin/env bash
set -euo pipefail

HOTSPOT_NAME="${HOTSPOT_NAME}"
HOTSPOT_SSID="${HOTSPOT_SSID}"
HOTSPOT_PASS="${HOTSPOT_PASS}"
HOTSPOT_IP="${HOTSPOT_IP}"
STATUS_DIR="/run/quizshow"
STATUS_FILE="\${STATUS_DIR}/network-mode.json"

mkdir -p "\$STATUS_DIR"

case "\${1:-status}" in
  on)
    nmcli con up "\$HOTSPOT_NAME"
    printf '{"mode":"hotspot","ssid":"%s","password":"%s","ip":"%s"}\n' \
      "\$HOTSPOT_SSID" "\$HOTSPOT_PASS" "\$HOTSPOT_IP" > "\$STATUS_FILE"
    chmod 644 "\$STATUS_FILE"
    echo "Hotspot \${HOTSPOT_SSID} aktiviert (\${HOTSPOT_IP}, Passwort: \${HOTSPOT_PASS})"
    ;;
  off)
    nmcli con down "\$HOTSPOT_NAME" >/dev/null 2>&1 || true
    nmcli dev connect wlan0 >/dev/null 2>&1 || true
    printf '{"mode":"lan"}\n' > "\$STATUS_FILE"
    chmod 644 "\$STATUS_FILE"
    echo "Hotspot deaktiviert, zurück im normalen WLAN."
    ;;
  status)
    cat "\$STATUS_FILE" 2>/dev/null || echo '{"mode":"unknown"}'
    nmcli -t -f DEVICE,STATE,CONNECTION dev status
    ;;
  *)
    echo "Usage: quizbox-hotspot {on|off|status}" >&2
    exit 1
    ;;
esac
TOGGLE
chmod +x /usr/local/bin/quizbox-hotspot

# 6. systemd-Services (Netzwerk, Server, Boot-Splash, Kiosk)
echo "[6/7] Erstelle systemd-Services und Boot-Splash..."
cat > /etc/systemd/system/quizshow-network.service <<'NSVC'
[Unit]
Description=Quizshow Network Auto-Fallback (LAN or QuizBox Hotspot)
After=NetworkManager.service NetworkManager-wait-online.service
Wants=NetworkManager.service
Before=quizshow.service

[Service]
Type=oneshot
ExecStart=/opt/quizshow/ensure-network.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
NSVC

cat > /etc/systemd/system/quizshow.service <<SVC
[Unit]
Description=Quizshow Local Server
After=network-online.target quizshow-network.service
Wants=network-online.target quizshow-network.service

[Service]
Type=simple
User=${TARGET_USER}
Group=${TARGET_USER}
WorkingDirectory=/opt/quizshow
Environment=PORT=3000
Environment=HOST=0.0.0.0
Environment=PUBLIC_HOST=${PUBLIC_HOST}
Environment=QUIZ_DIR=/opt/quizshow/quizzes
Environment=STATIC_DIR=/opt/quizshow/web-ui
ExecStart=/usr/bin/node /opt/quizshow/server.mjs
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
SVC

cat > /opt/quizshow/start-kiosk.sh <<KIOSK
#!/usr/bin/env bash
set -euo pipefail

for _ in \$(seq 1 40); do
  if curl -sf http://127.0.0.1:3000/api/health >/dev/null 2>&1; then
    break
  fi
  sleep 0.5
done

export WLR_LIBINPUT_NO_DEVICES=1
export MOZ_ENABLE_WAYLAND=1
export XDG_SESSION_TYPE=wayland
export XCURSOR_THEME=quizbox-nocursor
export XCURSOR_SIZE=24

exec /usr/bin/cage -s -- /usr/bin/chromium \
  --kiosk \
  --lang=de-DE \
  --accept-lang=de-DE,de \
  --noerrdialogs \
  --disable-infobars \
  --no-first-run \
  --disable-session-crashed-bubble \
  --disable-features=Translate,TranslateUI \
  --autoplay-policy=no-user-gesture-required \
  --ozone-platform=wayland \
  --password-store=basic \
  --check-for-update-interval=31536000 \
  --user-data-dir="${TARGET_HOME}/.cache/quizshow-chromium" \
  "http://127.0.0.1:3000/display?kiosk=1"
KIOSK
chmod +x /opt/quizshow/start-kiosk.sh
chown "${TARGET_USER}:${TARGET_USER}" /opt/quizshow/start-kiosk.sh

cat > /opt/quizshow/show-splash.sh <<'SPLASHSH'
#!/usr/bin/env bash
[ -f /opt/quizshow/boot-splash.png ] || exit 0
for _ in $(seq 1 20); do
  [ -e /dev/fb0 ] && break
  sleep 0.2
done
exec /usr/bin/fbi -d /dev/fb0 -T 1 --noverbose -a /opt/quizshow/boot-splash.png
SPLASHSH
chmod +x /opt/quizshow/show-splash.sh

cat > /etc/systemd/system/quizshow-splash.service <<'SPLASH'
[Unit]
Description=Quizshow Boot Splash
DefaultDependencies=no
After=local-fs.target systemd-udev-trigger.service
Before=quizshow-kiosk.service

[Service]
Type=forking
ExecStart=/opt/quizshow/show-splash.sh
StandardInput=tty
StandardOutput=null
TTYPath=/dev/tty1

[Install]
WantedBy=sysinit.target
SPLASH

cat > /etc/systemd/system/quizshow-kiosk.service <<KSVC
[Unit]
Description=Quizshow TV Kiosk (Cage + Chromium)
After=quizshow.service systemd-user-sessions.service plymouth-quit-wait.service
Wants=quizshow.service
Conflicts=getty@tty1.service quizshow-splash.service

[Service]
Type=simple
User=${TARGET_USER}
Group=${TARGET_USER}
PAMName=login
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
TTYVTDisallocate=yes
StandardInput=tty
StandardOutput=journal
StandardError=journal
ExecStart=/opt/quizshow/start-kiosk.sh
Restart=always
RestartSec=3

[Install]
WantedBy=graphical.target
KSVC

# 7. Sauberer Boot (ohne Regenbogen-Quadrat & Himbeeren)
echo "[7/7] Konfiguriere sauberen Boot und aktiviere Services..."
BOOT_DIR="/boot/firmware"
[ -d "$BOOT_DIR" ] || BOOT_DIR="/boot"

if [ -f "${BOOT_DIR}/config.txt" ] && ! grep -q "^disable_splash=1" "${BOOT_DIR}/config.txt"; then
  printf "\n# Quizshow clean boot\ndisable_splash=1\n" >> "${BOOT_DIR}/config.txt"
fi

if [ -f "${BOOT_DIR}/cmdline.txt" ]; then
  if [ ! -f "${BOOT_DIR}/cmdline.txt.bak" ]; then
    cp "${BOOT_DIR}/cmdline.txt" "${BOOT_DIR}/cmdline.txt.bak"
  fi
  CMDLINE="$(cat "${BOOT_DIR}/cmdline.txt")"
  CMDLINE="${CMDLINE/console=tty1/console=tty3}"
  for flag in logo.nologo quiet loglevel=3 vt.global_cursor_default=0; do
    if [[ "$CMDLINE" != *"$flag"* ]]; then
      CMDLINE="${CMDLINE} ${flag}"
    fi
  done
  echo "$CMDLINE" > "${BOOT_DIR}/cmdline.txt"
fi

systemctl set-default graphical.target
systemctl disable getty@tty1.service >/dev/null 2>&1 || true
systemctl enable avahi-daemon quizshow-network.service quizshow.service quizshow-splash.service quizshow-kiosk.service
systemctl daemon-reload
systemctl start avahi-daemon quizshow-network.service quizshow.service
systemctl stop getty@tty1.service >/dev/null 2>&1 || true
systemctl restart quizshow-kiosk.service

echo ""
echo "============================================================"
echo "  QuizBox ist fertig eingerichtet!"
echo "  TV-Ansicht startet jetzt automatisch auf dem Monitor."
echo "  Moderator-URL:  http://${PUBLIC_HOST}:3000/moderator"
echo "  Fallback-WLAN:  ${HOTSPOT_SSID} (Passwort: ${HOTSPOT_PASS})"
echo "  Tipp: Einmal neu starten (sudo reboot), um den Boot-Splash"
echo "        zu testen."
echo "============================================================"
