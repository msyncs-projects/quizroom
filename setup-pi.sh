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
echo "[1/7] Installiere Systempakete (Node.js, Chromium, Cage, Audio, Avahi, Hotspot, HDMI-CEC)..."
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
  v4l-utils \
  iw \
  rfkill \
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
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/99-quizbox-wifi-powersave-off.conf <<'WIFIPS'
[connection]
wifi.powersave = 2
WIFIPS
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

# Wake Wi-Fi hardware cleanly (prevents soft-reboot brcmfmac / rfkill lockups)
rfkill unblock wifi >/dev/null 2>&1 || true
nmcli radio wifi on >/dev/null 2>&1 || true
nmcli dev set wlan0 managed yes >/dev/null 2>&1 || true
iw dev wlan0 set power_save off >/dev/null 2>&1 || true

get_dev_ip() {
  nmcli -t -f IP4.ADDRESS dev show "\$1" 2>/dev/null | awk -F: 'NF>=2 && \$2 != "" { sub(/\/.*/, "", \$2); print \$2; exit }'
}

check_lan_or_wifi() {
  local eth_state wlan_state wlan_con ip ssid
  eth_state="\$(nmcli -t -f DEVICE,STATE dev status 2>/dev/null | awk -F: '\$1 == "eth0" { print \$2; exit }')"
  if [ "\$eth_state" = "connected" ]; then
    ip="\$(get_dev_ip eth0 || true)"
    if [ -n "\$ip" ]; then
      printf '{"mode":"lan","ip":"%s"}\n' "\$ip" > "\$STATUS_FILE"
      chmod 644 "\$STATUS_FILE"
      return 0
    fi
  fi

  wlan_state="\$(nmcli -t -f DEVICE,STATE dev status 2>/dev/null | awk -F: '\$1 == "wlan0" { print \$2; exit }')"
  wlan_con="\$(nmcli -t -f DEVICE,CONNECTION dev status 2>/dev/null | awk -F: '\$1 == "wlan0" { print \$2; exit }')"
  if [ "\$wlan_state" = "connected" ] && [ -n "\$wlan_con" ] && [ "\$wlan_con" != "\$HOTSPOT_NAME" ]; then
    ip="\$(get_dev_ip wlan0 || true)"
    if [ -n "\$ip" ] && [ "\$ip" != "\$HOTSPOT_IP" ]; then
      iw dev wlan0 set power_save off >/dev/null 2>&1 || true
      ssid="\$(nmcli -g 802-11-wireless.ssid con show "\$wlan_con" 2>/dev/null | head -n1 || echo "\$wlan_con")"
      python3 -c 'import json,sys; print(json.dumps({"mode":"wifi","ssid":sys.argv[1],"ip":sys.argv[2]}))' "\$ssid" "\$ip" > "\$STATUS_FILE"
      chmod 644 "\$STATUS_FILE"
      return 0
    fi
  fi
  return 1
}

has_saved_wifi() {
  nmcli -t -f NAME,TYPE con show 2>/dev/null | awk -F: -v hs="\$HOTSPOT_NAME" '
    \$2 == "802-11-wireless" && \$1 != hs { found=1 }
    END { exit(found ? 0 : 1) }
  '
}

# If saved Wi-Fi exists and wlan0 is sitting disconnected after soft reboot, nudge NM explicitly
WAIT_SECS=10
CONNECT_PID=""
if has_saved_wifi; then
  WAIT_SECS=25
  WLAN_STATE="\$(nmcli -t -f DEVICE,STATE dev status 2>/dev/null | awk -F: '\$1 == "wlan0" { print \$2; exit }')"
  if [ "\$WLAN_STATE" = "disconnected" ]; then
    nmcli dev wifi rescan ifname wlan0 >/dev/null 2>&1 || true
    nmcli dev connect wlan0 >/dev/null 2>&1 &
    CONNECT_PID=\$!
  fi
fi

for _ in \$(seq 1 "\$WAIT_SECS"); do
  if check_lan_or_wifi; then
    if [ -n "\$CONNECT_PID" ]; then
      kill "\$CONNECT_PID" >/dev/null 2>&1 || true
    fi
    exit 0
  fi
  sleep 1
done

if [ -n "\$CONNECT_PID" ]; then
  kill "\$CONNECT_PID" >/dev/null 2>&1 || true
  wait "\$CONNECT_PID" 2>/dev/null || true
fi

# Fallback to QuizBox Hotspot with retries and verification
for _ in 1 2 3; do
  nmcli dev disconnect wlan0 >/dev/null 2>&1 || true
  sleep 1
  if nmcli con up "\$HOTSPOT_NAME" >/dev/null 2>&1; then
    sleep 1
    HS_IP="\$(get_dev_ip wlan0 || true)"
    if [ -n "\$HS_IP" ]; then
      python3 -c 'import json,os,sys; p=sys.argv[1]; tmp=p+".tmp"; open(tmp,"w").write(json.dumps({"mode":"hotspot","ssid":sys.argv[2],"password":sys.argv[3],"ip":sys.argv[4]})+"\n"); os.chmod(tmp,0o644); os.replace(tmp,p)' \
        "\$STATUS_FILE" "\$HOTSPOT_SSID" "\$HOTSPOT_PASS" "\${HS_IP:-\$HOTSPOT_IP}"
      exit 0
    fi
  fi
  sleep 2
done

printf '{"mode":"unknown","lastError":"Netzwerk wird neu versucht…"}\n' > "\${STATUS_FILE}.tmp"
chmod 644 "\${STATUS_FILE}.tmp"
mv -f "\${STATUS_FILE}.tmp" "\$STATUS_FILE"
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
    /usr/local/bin/quizbox-wifi hotspot
    echo "Hotspot \${HOTSPOT_SSID} wird aktiviert (\${HOTSPOT_IP}, Passwort: \${HOTSPOT_PASS})"
    ;;
  off)
    nmcli con down "\$HOTSPOT_NAME" >/dev/null 2>&1 || true
    nmcli dev connect wlan0 >/dev/null 2>&1 || true
    printf '{"mode":"lan"}\n' > "\$STATUS_FILE"
    chmod 644 "\$STATUS_FILE"
    echo "Hotspot deaktiviert, zurück im normalen WLAN."
    ;;
  status)
    /usr/local/bin/quizbox-wifi status
    ;;
  *)
    echo "Usage: quizbox-hotspot {on|off|status}" >&2
    exit 1
    ;;
esac
TOGGLE
chmod +x /usr/local/bin/quizbox-hotspot

cat > /usr/local/bin/quizbox-wifi <<WIFIPY_HDR
#!/usr/bin/env python3
HOTSPOT_NAME = ${HOTSPOT_NAME@Q}
HOTSPOT_SSID = ${HOTSPOT_SSID@Q}
HOTSPOT_PASS = ${HOTSPOT_PASS@Q}
HOTSPOT_IP = ${HOTSPOT_IP@Q}
WIFIPY_HDR
cat >> /usr/local/bin/quizbox-wifi <<'WIFIPY'
import fcntl
import json
import os
import shutil
import subprocess
import sys
import time

STATUS_DIR = "/run/quizshow"
STATUS_FILE = os.path.join(STATUS_DIR, "network-mode.json")
LOCK_FILE = os.path.join(STATUS_DIR, "wifi.lock")
UPDATE_STATUS_FILE = os.path.join(STATUS_DIR, "update-status.json")


def run(cmd, timeout=15):
    try:
        return subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=timeout,
        )
    except Exception as exc:
        return subprocess.CompletedProcess(cmd, 1, "", str(exc))


def write_status(data):
    os.makedirs(STATUS_DIR, exist_ok=True)
    tmp = STATUS_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f)
        f.write("\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, STATUS_FILE)


def read_status_file():
    try:
        with open(STATUS_FILE, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def acquire_lock(blocking=True):
    os.makedirs(STATUS_DIR, exist_ok=True)
    fd = open(LOCK_FILE, "w", encoding="utf-8")
    flags = fcntl.LOCK_EX if blocking else (fcntl.LOCK_EX | fcntl.LOCK_NB)
    try:
        fcntl.flock(fd.fileno(), flags)
        return fd
    except BlockingIOError:
        fd.close()
        return None


def wake_wifi_radio():
    run(["rfkill", "unblock", "wifi"], timeout=5)
    run(["nmcli", "radio", "wifi", "on"], timeout=8)
    run(["nmcli", "dev", "set", "wlan0", "managed", "yes"], timeout=8)


def disable_wifi_powersave():
    if shutil.which("iw"):
        run(["iw", "dev", "wlan0", "set", "power_save", "off"], timeout=5)


def get_device_states():
    res = run(["nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev", "status"])
    devices = {}
    for line in res.stdout.splitlines():
        parts = line.split(":", 3)
        if len(parts) == 4:
            devices[parts[0]] = {
                "type": parts[1],
                "state": parts[2],
                "connection": parts[3],
            }
    return devices


def get_device_ip(dev):
    res = run(["nmcli", "-t", "-f", "IP4.ADDRESS", "dev", "show", dev])
    for line in res.stdout.splitlines():
        if ":" in line:
            val = line.split(":", 1)[1].strip()
            if val:
                return val.split("/")[0]
    return None


def get_saved_wifi_profiles():
    res = run(["nmcli", "-t", "-f", "NAME,TYPE", "con", "show"])
    profiles = []
    for line in res.stdout.splitlines():
        parts = line.rsplit(":", 1)
        if len(parts) == 2 and parts[1] == "802-11-wireless":
            con_name = parts[0]
            if con_name == HOTSPOT_NAME:
                continue
            ssid_res = run(["nmcli", "-g", "802-11-wireless.ssid", "con", "show", con_name])
            ssid = ssid_res.stdout.strip() or con_name
            if ssid and ssid != HOTSPOT_SSID:
                profiles.append((con_name, ssid))
    return profiles


def get_saved_wifi_ssids():
    names = []
    for _, ssid in get_saved_wifi_profiles():
        if ssid not in names:
            names.append(ssid)
    return names


def cmd_status():
    devices = get_device_states()
    wlan = devices.get("wlan0", {})
    eth = devices.get("eth0", {})
    wlan_connected = wlan.get("state") == "connected"
    wlan_con = wlan.get("connection") or ""
    hotspot_active = wlan_connected and wlan_con == HOTSPOT_NAME
    eth_connected = eth.get("state") == "connected"

    active_ssid = None
    if wlan_connected and not hotspot_active:
        ssid_res = run(["nmcli", "-g", "802-11-wireless.ssid", "con", "show", wlan_con])
        active_ssid = ssid_res.stdout.strip() or wlan_con

    ip = None
    if wlan_connected and not hotspot_active:
        ip = get_device_ip("wlan0")
    if not ip and eth_connected:
        ip = get_device_ip("eth0")
    if not ip and hotspot_active:
        ip = get_device_ip("wlan0") or HOTSPOT_IP

    stored = read_status_file()
    stored_connecting = (
        stored.get("mode") == "connecting"
        and (int(time.time() * 1000) - int(stored.get("startedAt") or 0)) < 60_000
    )
    target_ssid = stored.get("targetSsid") if stored_connecting else None

    connected_to_target = bool(
        active_ssid and ip and ip != HOTSPOT_IP and (not target_ssid or active_ssid == target_ssid)
    )
    if stored_connecting and not connected_to_target:
        mode = "connecting"
        connecting = True
    elif active_ssid and ip and ip != HOTSPOT_IP:
        mode = "wifi"
        connecting = False
    elif hotspot_active:
        mode = "hotspot"
        connecting = False
    elif eth_connected and ip:
        mode = "lan"
        connecting = False
    else:
        mode = "unknown"
        connecting = False

    out = {
        "available": True,
        "mode": mode,
        "hotspotActive": hotspot_active,
        "connecting": connecting,
        "targetSsid": target_ssid,
        "hotspotSsid": HOTSPOT_SSID,
        "hotspotPassword": HOTSPOT_PASS,
        "hotspotIp": HOTSPOT_IP,
        "activeSsid": active_ssid,
        "ethConnected": eth_connected,
        "ip": ip,
        "savedNetworks": get_saved_wifi_ssids(),
        "lastError": stored.get("lastError"),
    }
    print(json.dumps(out))


def cmd_scan():
    devices = get_device_states()
    wlan = devices.get("wlan0", {})
    hotspot_active = wlan.get("state") == "connected" and wlan.get("connection") == HOTSPOT_NAME

    if not hotspot_active:
        try:
            run(["nmcli", "dev", "wifi", "rescan", "ifname", "wlan0"], timeout=10)
            time.sleep(1.5)
        except Exception:
            pass

    res = run(["nmcli", "-t", "-f", "SSID,SIGNAL,SECURITY,ACTIVE", "dev", "wifi", "list", "--rescan", "no"])
    by_ssid = {}
    for line in res.stdout.splitlines():
        parts = line.rsplit(":", 3)
        if len(parts) != 4:
            continue
        ssid, sig_s, sec, active_s = parts
        ssid = ssid.replace("\\:", ":").strip()
        if not ssid or ssid == HOTSPOT_SSID:
            continue
        try:
            sig = int(sig_s)
        except ValueError:
            sig = 0
        active = active_s.strip().lower() == "yes"
        prev = by_ssid.get(ssid)
        if prev is None or sig > prev["signal"] or active:
            by_ssid[ssid] = {
                "ssid": ssid,
                "signal": sig,
                "security": sec.strip() or "offen",
                "active": active,
            }

    networks = sorted(by_ssid.values(), key=lambda x: (-int(x["active"]), -x["signal"], x["ssid"].lower()))
    out = {"networks": networks}
    if hotspot_active and not networks:
        out["note"] = (
            "Im Hotspot-Modus kann der Raspberry Pi keine fremden WLANs scannen. "
            "Bitte WLAN-Namen (SSID) und Passwort direkt eingeben oder ein gespeichertes WLAN wählen."
        )
    print(json.dumps(out))


def activate_hotspot(last_error=None):
    wake_wifi_radio()
    for _ in range(3):
        run(["nmcli", "dev", "disconnect", "wlan0"], timeout=10)
        time.sleep(1.0)
        r = run(["nmcli", "con", "up", HOTSPOT_NAME], timeout=20)
        if r.returncode == 0:
            time.sleep(1.0)
            ip = get_device_ip("wlan0") or HOTSPOT_IP
            data = {
                "mode": "hotspot",
                "ssid": HOTSPOT_SSID,
                "password": HOTSPOT_PASS,
                "ip": ip,
            }
            if last_error:
                data["lastError"] = last_error
            write_status(data)
            run(["systemctl", "try-reload-or-restart", "avahi-daemon"], timeout=10)
            return True
        time.sleep(1.5)
    write_status({
        "mode": "unknown",
        "lastError": last_error or "Hotspot konnte nicht gestartet werden – Watchdog versucht es erneut.",
    })
    return False


def tune_wifi_profile(con_name):
    if not con_name:
        return
    run(
        [
            "nmcli", "con", "modify", con_name,
            "connection.autoconnect", "yes",
            "connection.autoconnect-priority", "10",
            "connection.autoconnect-retries", "0",
            "802-11-wireless.powersave", "2",
        ],
        timeout=10,
    )


def do_connect_worker(ssid, password):
    lock = acquire_lock(blocking=True)
    try:
        write_status({
            "mode": "connecting",
            "targetSsid": ssid,
            "startedAt": int(time.time() * 1000),
        })
        time.sleep(0.8)
        wake_wifi_radio()
        run(["nmcli", "con", "down", HOTSPOT_NAME], timeout=15)
        time.sleep(1.5)
        run(["nmcli", "dev", "wifi", "rescan", "ifname", "wlan0"], timeout=10)
        time.sleep(2.5)

        existing_cons = [c for c, s in get_saved_wifi_profiles() if s == ssid]
        created_con = None
        connected = False

        if existing_cons and not password:
            active_con = existing_cons[0]
            tune_wifi_profile(active_con)
            r = run(["nmcli", "con", "up", active_con], timeout=25)
            connected = r.returncode == 0
        else:
            for c in existing_cons:
                run(["nmcli", "con", "delete", c], timeout=10)
            con_name = f"quizbox-wifi-{ssid}"
            run(["nmcli", "con", "delete", con_name], timeout=10)
            cmd = ["nmcli", "dev", "wifi", "connect", ssid, "ifname", "wlan0", "name", con_name]
            if password:
                cmd += ["password", password]
            r = run(cmd, timeout=30)
            if r.returncode == 0:
                connected = True
                created_con = con_name
                tune_wifi_profile(con_name)
            else:
                run(["nmcli", "con", "delete", con_name], timeout=10)
                # Fallback: explicit profile (works for hidden SSIDs or slow 5GHz scans)
                add_cmd = [
                    "nmcli", "con", "add",
                    "type", "wifi",
                    "ifname", "wlan0",
                    "con-name", con_name,
                    "autoconnect", "yes",
                    "ssid", ssid,
                ]
                if password:
                    add_cmd += ["wifi-sec.key-mgmt", "wpa-psk", "wifi-sec.psk", password]
                run(add_cmd, timeout=15)
                tune_wifi_profile(con_name)
                r2 = run(["nmcli", "con", "up", con_name], timeout=30)
                connected = r2.returncode == 0
                if connected:
                    created_con = con_name
                else:
                    run(["nmcli", "con", "delete", con_name], timeout=10)

        if connected:
            for _ in range(20):
                ip = get_device_ip("wlan0")
                if ip and ip != HOTSPOT_IP:
                    disable_wifi_powersave()
                    write_status({
                        "mode": "wifi",
                        "ssid": ssid,
                        "ip": ip,
                        "connectedAt": int(time.time() * 1000),
                    })
                    run(["systemctl", "try-reload-or-restart", "avahi-daemon"], timeout=10)
                    return
                time.sleep(1.0)
            # Associated but never got a DHCP IP -> clean up & fall back to hotspot
            if created_con:
                run(["nmcli", "con", "delete", created_con], timeout=10)
            activate_hotspot(
                last_error=f"WLAN „{ssid}“ hat keine IP-Adresse vergeben (DHCP). Hotspot „{HOTSPOT_SSID}“ wieder aktiv."
            )
            return

        activate_hotspot(
            last_error=f"Verbindung zu „{ssid}“ fehlgeschlagen. Bitte WLAN-Name, Passwort und Empfang prüfen."
        )
    finally:
        if lock:
            lock.close()


def do_hotspot_worker():
    lock = acquire_lock(blocking=True)
    try:
        time.sleep(0.8)
        activate_hotspot()
    finally:
        if lock:
            lock.close()


def do_watchdog():
    offline_strikes = 0
    while True:
        time.sleep(20)
        lock = acquire_lock(blocking=False)
        if lock is None:
            # Active user-triggered switch in progress
            offline_strikes = 0
            continue
        try:
            devices = get_device_states()
            wlan = devices.get("wlan0", {})
            eth = devices.get("eth0", {})
            wlan_state = wlan.get("state", "")
            wlan_con = wlan.get("connection", "")
            eth_connected = eth.get("state") == "connected"
            eth_ip = get_device_ip("eth0") if eth_connected else None

            if wlan_state == "connected" and wlan_con and wlan_con != HOTSPOT_NAME:
                wlan_ip = get_device_ip("wlan0")
                if wlan_ip and wlan_ip != HOTSPOT_IP:
                    offline_strikes = 0
                    disable_wifi_powersave()
                    stored = read_status_file()
                    if stored.get("mode") != "wifi" or stored.get("ip") != wlan_ip:
                        ssid = run(["nmcli", "-g", "802-11-wireless.ssid", "con", "show", wlan_con]).stdout.strip() or wlan_con
                        write_status({"mode": "wifi", "ssid": ssid, "ip": wlan_ip})
                    continue

            if eth_connected and eth_ip:
                offline_strikes = 0
                stored = read_status_file()
                if stored.get("mode") != "lan" or stored.get("ip") != eth_ip:
                    write_status({"mode": "lan", "ip": eth_ip})
                continue

            if wlan_state == "connected" and wlan_con == HOTSPOT_NAME:
                hs_ip = get_device_ip("wlan0")
                if hs_ip:
                    offline_strikes = 0
                    stored = read_status_file()
                    if stored.get("mode") != "hotspot":
                        write_status({
                            "mode": "hotspot",
                            "ssid": HOTSPOT_SSID,
                            "password": HOTSPOT_PASS,
                            "ip": hs_ip,
                        })
                    continue

            # Neither LAN nor Wi-Fi nor Hotspot is working!
            offline_strikes += 1
            if offline_strikes == 1:
                wake_wifi_radio()
                if get_saved_wifi_profiles():
                    run(["nmcli", "dev", "wifi", "rescan", "ifname", "wlan0"], timeout=10)
                    run(["nmcli", "dev", "connect", "wlan0"], timeout=20)
            elif offline_strikes >= 2:
                offline_strikes = 0
                activate_hotspot(
                    last_error="WLAN-Verbindung unterbrochen — Fallback-Hotspot automatisch aktiviert."
                )
        except Exception:
            pass
        finally:
            lock.close()


def do_power_worker(mode):
    time.sleep(1.0)
    # Cleanly exit AP mode before soft reboot so brcmfmac initializes reliably on boot
    try:
        devices = get_device_states()
        if devices.get("wlan0", {}).get("connection") == HOTSPOT_NAME:
            run(["nmcli", "con", "down", HOTSPOT_NAME], timeout=10)
            time.sleep(0.5)
    except Exception:
        pass
    if mode == "reboot":
        subprocess.run(["systemctl", "reboot"], check=False)
    elif mode == "shutdown":
        subprocess.run(["systemctl", "poweroff"], check=False)


def write_update_status(state, step, progress):
    try:
        os.makedirs(os.path.dirname(UPDATE_STATUS_FILE), exist_ok=True)
        tmp = UPDATE_STATUS_FILE + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(
                {
                    "state": state,
                    "step": step,
                    "progress": int(max(0, min(100, progress))),
                    "updatedAt": int(time.time() * 1000),
                },
                f,
            )
        os.chmod(tmp, 0o644)
        os.replace(tmp, UPDATE_STATUS_FILE)
    except Exception:
        pass


def do_update_worker(bundle_url):
    import tarfile
    import urllib.request

    os.makedirs(STATUS_DIR, exist_ok=True)
    update_lock_path = os.path.join(STATUS_DIR, "update.lock")
    lock_fd = open(update_lock_path, "w", encoding="utf-8")
    try:
        fcntl.flock(lock_fd.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        lock_fd.close()
        return

    tmp_tar = "/tmp/quizshow-update.tar.gz"
    stage_dir = "/tmp/quizshow-update-stage"
    app_dir = "/opt/quizshow"
    try:
        write_update_status("running", "Verbinde mit Update-Server…", 8)
        time.sleep(0.4)
        shutil.rmtree(stage_dir, ignore_errors=True)
        os.makedirs(stage_dir, exist_ok=True)
        req = urllib.request.Request(
            bundle_url,
            headers={"User-Agent": "QuizBox-Updater/1.0"},
        )
        with urllib.request.urlopen(req, timeout=45) as resp, open(tmp_tar, "wb") as out:
            total = int(resp.headers.get("Content-Length") or 0)
            downloaded = 0
            last_pct = -1
            write_update_status("running", "Lade Update herunter…", 12)
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                out.write(chunk)
                downloaded += len(chunk)
                if total > 0:
                    pct = 12 + int((downloaded / total) * 56)
                    if pct != last_pct:
                        last_pct = pct
                        dl_pct = int((downloaded / total) * 100)
                        write_update_status("running", f"Lade Update herunter… ({dl_pct}%)", pct)

        write_update_status("running", "Prüfe & entpacke Paket…", 74)
        with tarfile.open(tmp_tar, "r:gz") as tf:
            try:
                tf.extractall(stage_dir, filter="data")
            except TypeError:
                stage_real = os.path.realpath(stage_dir)
                for member in tf.getmembers():
                    if member.issym() or member.islnk() or member.isdev():
                        raise RuntimeError(f"Unsicherer Archiv-Eintrag: {member.name}")
                    dest = os.path.realpath(os.path.join(stage_real, member.name))
                    if dest != stage_real and not dest.startswith(stage_real + os.sep):
                        raise RuntimeError(f"Unsicherer Archiv-Pfad: {member.name}")
                tf.extractall(stage_dir)
        if not os.path.isfile(os.path.join(stage_dir, "server.mjs")) or not os.path.isfile(
            os.path.join(stage_dir, "web-ui", "index.html")
        ):
            raise RuntimeError("Ungültiges Update-Paket (server.mjs oder web-ui fehlt).")

        write_update_status("running", "Installiere neue Dateien…", 86)
        owner_uid, owner_gid = None, None
        try:
            st = os.stat(app_dir)
            owner_uid, owner_gid = st.st_uid, st.st_gid
        except Exception:
            pass

        for name in ("server.mjs", "boot-splash.png", "version.json"):
            src = os.path.join(stage_dir, name)
            dst = os.path.join(app_dir, name)
            if os.path.isfile(src):
                tmp_dst = dst + ".new"
                shutil.copy2(src, tmp_dst)
                os.replace(tmp_dst, dst)
        for dirname in ("web-ui", "sample-quizzes"):
            src_d = os.path.join(stage_dir, dirname)
            dst_d = os.path.join(app_dir, dirname)
            if os.path.isdir(src_d):
                new_d = dst_d + ".new"
                old_d = dst_d + ".old"
                shutil.rmtree(new_d, ignore_errors=True)
                shutil.rmtree(old_d, ignore_errors=True)
                shutil.copytree(src_d, new_d)
                if os.path.exists(dst_d):
                    os.replace(dst_d, old_d)
                os.replace(new_d, dst_d)
                shutil.rmtree(old_d, ignore_errors=True)

        if owner_uid is not None and owner_gid is not None:
            for root_dir, dirs, files in os.walk(app_dir):
                os.chown(root_dir, owner_uid, owner_gid)
                for f in files:
                    try:
                        os.chown(os.path.join(root_dir, f), owner_uid, owner_gid)
                    except Exception:
                        pass

        # Ensure HDMI-CEC tools are installed on older Pi setups (never abort restart on apt timeout/offline)
        if not shutil.which("cec-ctl") or not shutil.which("cec-follower"):
            write_update_status("running", "Installiere HDMI-CEC Werkzeuge…", 92)
            env = os.environ.copy()
            env["DEBIAN_FRONTEND"] = "noninteractive"
            try:
                subprocess.run(["apt-get", "update", "-qq"], env=env, check=False, timeout=45)
                subprocess.run(
                    ["apt-get", "install", "-y", "--no-install-recommends", "v4l-utils", "iw", "rfkill"],
                    env=env,
                    check=False,
                    timeout=90,
                )
            except Exception:
                pass

        write_update_status("restarting", "Starte QuizBox neu…", 96)
        time.sleep(0.6)
        subprocess.run(
            ["systemctl", "restart", "quizshow.service", "quizshow-kiosk.service", "quizshow-cec.service"],
            check=False,
        )
    except Exception as exc:
        msg = f"Update fehlgeschlagen: {exc}"
        write_update_status("error", msg, 0)
    finally:
        try:
            os.remove(tmp_tar)
        except Exception:
            pass
        shutil.rmtree(stage_dir, ignore_errors=True)
        try:
            lock_fd.close()
        except Exception:
            pass


def spawn_detached(unit_prefix, args, extra_env=None):
    # Detach into its own systemd transient unit so quizshow.service restarts cannot kill active Wi-Fi/update workers
    env = os.environ.copy()
    if extra_env:
        env.update(extra_env)
    if shutil.which("systemd-run"):
        unit_name = f"quizbox-{unit_prefix}-{int(time.time() * 1000)}"
        cmd = ["systemd-run", "--no-block", "--collect", f"--unit={unit_name}"]
        if extra_env:
            for k in extra_env:
                cmd.append(f"--setenv={k}")
        cmd += [sys.executable, __file__] + args
        try:
            res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=6, env=env)
            if res.returncode == 0:
                return
        except Exception:
            pass
    subprocess.Popen(
        [sys.executable, __file__] + args,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        env=env,
    )


def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: quizbox-wifi {status|scan|connect|hotspot|watchdog|power|update}")
    action = sys.argv[1]
    if action == "status":
        cmd_status()
    elif action == "scan":
        cmd_scan()
    elif action == "connect":
        payload = json.loads(sys.stdin.read() or "{}")
        ssid = str(payload.get("ssid", "")).strip()
        password = str(payload.get("password", ""))
        if not ssid or len(ssid) > 64 or any(c in ssid for c in "\r\n\0"):
            sys.exit("Ungültige SSID")
        spawn_detached("connect", ["_connect-worker"], {"QB_WIFI_SSID": ssid, "QB_WIFI_PASS": password})
        print(json.dumps({"ok": True, "switching": True, "ssid": ssid}))
    elif action == "_connect-worker":
        do_connect_worker(os.environ.get("QB_WIFI_SSID", ""), os.environ.get("QB_WIFI_PASS", ""))
    elif action == "hotspot":
        spawn_detached("hotspot", ["_hotspot-worker"])
        print(json.dumps({"ok": True, "switching": True}))
    elif action == "_hotspot-worker":
        do_hotspot_worker()
    elif action == "watchdog":
        do_watchdog()
    elif action == "power":
        mode = sys.argv[2] if len(sys.argv) >= 3 else ""
        if mode not in ("reboot", "shutdown"):
            sys.exit("Usage: quizbox-wifi power {reboot|shutdown}")
        spawn_detached("power", ["_power-worker", mode])
        print(json.dumps({"ok": True, "action": mode}))
    elif action == "_power-worker":
        mode = sys.argv[2] if len(sys.argv) >= 3 else ""
        do_power_worker(mode)
    elif action == "update":
        bundle_url = "https://quizroom-azure.vercel.app/quizshow-pi-bundle.tar.gz"
        spawn_detached("update", ["_update-worker", bundle_url])
        print(json.dumps({"ok": True, "updating": True}))
    elif action == "_update-worker":
        bundle_url = (
            sys.argv[2]
            if len(sys.argv) >= 3
            else "https://quizroom-azure.vercel.app/quizshow-pi-bundle.tar.gz"
        )
        do_update_worker(bundle_url)
    else:
        sys.exit(f"Unknown action: {action}")


if __name__ == "__main__":
    main()
WIFIPY
chmod 755 /usr/local/bin/quizbox-wifi

cat > /etc/sudoers.d/quizbox-wifi <<SUDOERS
${TARGET_USER} ALL=(root) NOPASSWD: /usr/local/bin/quizbox-wifi
SUDOERS
chmod 440 /etc/sudoers.d/quizbox-wifi

# 6. systemd-Services (Netzwerk, Watchdog, Server, Boot-Splash, Kiosk)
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

cat > /etc/systemd/system/quizshow-network-watchdog.service <<'NWSVC'
[Unit]
Description=Quizshow Network Watchdog (Auto-Recovery to Wi-Fi or Hotspot)
After=quizshow-network.service NetworkManager.service
Wants=NetworkManager.service

[Service]
Type=simple
ExecStart=/usr/local/bin/quizbox-wifi watchdog
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
NWSVC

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

# HDMI-Audio als Standard-Ausgang aktivieren (100%, nicht stumm)
if command -v wpctl >/dev/null 2>&1; then
  export XDG_RUNTIME_DIR="\${XDG_RUNTIME_DIR:-/run/user/\$(id -u)}"
  HDMI_ID="\$(wpctl status 2>/dev/null | awk '/Sinks:/,/Sources:/' | grep -i 'HDMI' | head -n1 | grep -oE '[0-9]+' | head -n1 || true)"
  if [ -n "\$HDMI_ID" ]; then
    wpctl set-default "\$HDMI_ID" >/dev/null 2>&1 || true
    wpctl set-mute "\$HDMI_ID" 0 >/dev/null 2>&1 || true
    wpctl set-volume "\$HDMI_ID" 1.0 >/dev/null 2>&1 || true
  fi
fi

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
  "http://127.0.0.1:3000/tv?kiosk=1"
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

cat > /usr/local/bin/quizbox-cec <<'CECPY'
#!/usr/bin/env python3
import glob
import json
import os
import re
import shutil
import subprocess
import time
import urllib.request

STATUS_DIR = "/run/quizshow"
STATUS_FILE = "/run/quizshow/cec-status.json"

KEY_MAP = {
    "up": "UP",
    "down": "DOWN",
    "left": "LEFT",
    "right": "RIGHT",
    "select": "OK",
    "enter": "OK",
    "exit": "BACK",
    "back": "BACK",
    "return": "BACK",
    "clear": "BACK",
    "previous-channel": "BACK",
    "root-menu": "MENU",
    "setup-menu": "MENU",
    "contents-menu": "MENU",
    "favorite-menu": "MENU",
    "top-menu": "MENU",
    "media-top-menu": "MENU",
    "media-context-sensitive-menu": "MENU",
    "device-menu": "MENU",
    "display-information": "MENU",
    "electronic-program-guide": "MENU",
    "play": "MENU",
    "pause": "MENU",
    "play-function": "MENU",
    "pause-play-function": "MENU",
    "f1-blue": "MENU",
    "f2-red": "MENU",
    "f3-green": "MENU",
    "f4-yellow": "MENU",
    "forward": "RIGHT",
    "backward": "LEFT",
}

HEX_KEY_MAP = {
    "0x00": "OK",
    "0x01": "UP",
    "0x02": "DOWN",
    "0x03": "LEFT",
    "0x04": "RIGHT",
    "0x09": "MENU",
    "0x0a": "MENU",
    "0x0b": "MENU",
    "0x0c": "MENU",
    "0x0d": "BACK",
    "0x10": "MENU",
    "0x11": "MENU",
    "0x2b": "OK",
    "0x2c": "BACK",
    "0x32": "BACK",
    "0x35": "MENU",
    "0x44": "MENU",
    "0x46": "MENU",
    "0x4b": "RIGHT",
    "0x4c": "LEFT",
    "0x53": "MENU",
    "0x60": "MENU",
    "0x61": "MENU",
    "0x71": "MENU",
    "0x72": "MENU",
    "0x73": "MENU",
    "0x74": "MENU",
}

CMD_NAME_RE = re.compile(r"ui-cmd:\s*([a-z0-9-]+)", re.IGNORECASE)
CMD_HEX_RE = re.compile(r"ui-cmd:.*?\b(0x[0-9a-f]{2})\b", re.IGNORECASE)
PA_INFO_RE = re.compile(r"Physical Address\s*:\s*([0-9a-f]\.[0-9a-f]\.[0-9a-f]\.[0-9a-f])", re.IGNORECASE)
PA_EVENT_RE = re.compile(r"State Change:.*?PA:\s*([0-9a-f]\.[0-9a-f]\.[0-9a-f]\.[0-9a-f])", re.IGNORECASE)
PA_LINE_RE = re.compile(r"(?<![a-z-])(?:new-)?phys-addr:\s*([0-9a-f]\.[0-9a-f]\.[0-9a-f]\.[0-9a-f])", re.IGNORECASE)


def write_status(
    available,
    connected,
    device=None,
    physical_address=None,
    follower_running=False,
    last_key=None,
    error=None,
):
    try:
        os.makedirs(STATUS_DIR, exist_ok=True)
        payload = {
            "available": bool(available),
            "connected": bool(connected),
            "device": device,
            "physicalAddress": physical_address,
            "followerRunning": bool(follower_running),
            "lastKey": last_key,
            "error": error,
            "updatedAt": int(time.time() * 1000),
        }
        tmp = STATUS_FILE + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(payload, fh)
        os.chmod(tmp, 0o644)
        os.replace(tmp, STATUS_FILE)
    except Exception:
        pass


def parse_ui_cmd(line):
    m_name = CMD_NAME_RE.search(line)
    if m_name:
        token = m_name.group(1).lower()
        if token in KEY_MAP:
            return KEY_MAP[token]
        if token in HEX_KEY_MAP:
            return HEX_KEY_MAP[token]
    m_hex = CMD_HEX_RE.search(line)
    if m_hex:
        return HEX_KEY_MAP.get(m_hex.group(1).lower())
    return None


def post_key(key):
    data = json.dumps({"key": key}).encode("utf-8")
    req = urllib.request.Request(
        "http://127.0.0.1:3000/api/tv/remote",
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=1.5):
            pass
    except Exception:
        pass


def run_cec(args, timeout=4):
    try:
        return subprocess.run(
            args,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=timeout,
            check=False,
        )
    except Exception:
        return None


def get_physical_address(dev):
    res = run_cec(["cec-ctl", "-d", dev], timeout=4)
    if not res or res.returncode != 0:
        return None
    m = PA_INFO_RE.search(res.stdout)
    if not m:
        return None
    pa = m.group(1).lower()
    return None if pa == "f.f.f.f" else pa


def pick_cec_device():
    devices = sorted(glob.glob("/dev/cec*"))
    if not devices:
        return None, None
    for dev in devices:
        pa = get_physical_address(dev)
        if pa:
            return dev, pa
    return devices[0], None


def init_cec(dev):
    run_cec(["cec-ctl", "-d", dev, "--clear"], timeout=4)
    res = run_cec(
        ["cec-ctl", "-d", dev, "--playback", "--osd-name", "QuizBox", "--cec-version-1.4"],
        timeout=5,
    )
    if not res or res.returncode != 0:
        run_cec(["cec-ctl", "-d", dev, "--playback", "--osd-name", "QuizBox"], timeout=5)
    return get_physical_address(dev)


def announce_menu_active(dev, pa=None, include_active_source=True):
    if include_active_source:
        run_cec(["cec-ctl", "-d", dev, "--to", "0", "--image-view-on"], timeout=3)
        if pa:
            run_cec(["cec-ctl", "-d", dev, "--to", "15", "--active-source", f"phys-addr={pa}"], timeout=3)
    run_cec(["cec-ctl", "-d", dev, "--to", "0", "--menu-status", "menu-state=activated"], timeout=3)


def main():
    while True:
        if not shutil.which("cec-ctl"):
            write_status(
                available=False,
                connected=False,
                error="cec-ctl (Paket v4l-utils) ist nicht installiert.",
            )
            time.sleep(15)
            continue

        dev, pa = pick_cec_device()
        if not dev:
            write_status(
                available=False,
                connected=False,
                error="Kein HDMI-CEC-Adapter (/dev/cec*) gefunden.",
            )
            time.sleep(5)
            continue

        if not pa:
            write_status(
                available=True,
                connected=False,
                device=dev,
                physical_address=None,
                follower_running=False,
                error="Kein aktives HDMI-CEC-Signal vom Fernseher erkannt (HDMI-Kabel und TV-CEC / Samsung Anynet+ prüfen).",
            )
            time.sleep(4)
            continue

        pa = init_cec(dev) or pa
        follower = None
        if shutil.which("cec-follower"):
            try:
                follower = subprocess.Popen(
                    ["cec-follower", "-d", dev],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            except Exception:
                follower = None

        time.sleep(0.4)
        announce_menu_active(dev, pa, include_active_source=True)
        last_key = None
        write_status(
            available=True,
            connected=True,
            device=dev,
            physical_address=pa,
            follower_running=bool(follower and follower.poll() is None),
            last_key=last_key,
        )

        proc = subprocess.Popen(
            ["cec-ctl", "-d", dev, "--monitor"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )
        msg_kind = None
        last_announce_at = time.monotonic()
        last_play_key_at = 0.0
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                if follower is not None and follower.poll() is not None and shutil.which("cec-follower"):
                    try:
                        follower = subprocess.Popen(
                            ["cec-follower", "-d", dev],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                        )
                    except Exception:
                        follower = None

                m_pa = PA_EVENT_RE.search(line)
                if m_pa:
                    new_pa = m_pa.group(1).lower()
                    if new_pa == "f.f.f.f":
                        write_status(
                            available=True,
                            connected=False,
                            device=dev,
                            physical_address=None,
                            follower_running=False,
                            last_key=last_key,
                            error="HDMI-Verbindung unterbrochen — warte auf Fernseher…",
                        )
                        break
                    pa = new_pa
                    announce_menu_active(dev, pa, include_active_source=True)
                    last_announce_at = time.monotonic()
                    write_status(
                        available=True,
                        connected=True,
                        device=dev,
                        physical_address=pa,
                        follower_running=bool(follower and follower.poll() is None),
                        last_key=last_key,
                    )
                    continue

                if "Transmitted" in line and "Received" not in line:
                    msg_kind = None
                    continue

                if "Received" in line:
                    msg_kind = None
                    if "USER_CONTROL_PRESSED" in line:
                        msg_kind = "press"
                        mapped = parse_ui_cmd(line)
                        if mapped:
                            post_key(mapped)
                            last_key = mapped
                            write_status(
                                available=True,
                                connected=True,
                                device=dev,
                                physical_address=pa,
                                follower_running=bool(follower and follower.poll() is None),
                                last_key=last_key,
                            )
                            msg_kind = None
                    elif "USER_CONTROL_RELEASED" in line:
                        msg_kind = None
                    elif "MENU_REQUEST" in line:
                        now = time.monotonic()
                        if now - last_announce_at >= 1.5:
                            announce_menu_active(dev, pa, include_active_source=False)
                            last_announce_at = now
                    elif "SET_STREAM_PATH" in line or "ROUTING_CHANGE" in line:
                        msg_kind = "routing"
                    elif "CEC_MSG_PLAY" in line:
                        now = time.monotonic()
                        if now - last_play_key_at >= 0.6:
                            last_play_key_at = now
                            post_key("MENU")
                            last_key = "MENU"
                            write_status(
                                available=True,
                                connected=True,
                                device=dev,
                                physical_address=pa,
                                follower_running=bool(follower and follower.poll() is None),
                                last_key=last_key,
                            )
                    continue

                if msg_kind == "press":
                    mapped = parse_ui_cmd(line)
                    if mapped:
                        post_key(mapped)
                        last_key = mapped
                        write_status(
                            available=True,
                            connected=True,
                            device=dev,
                            physical_address=pa,
                            follower_running=bool(follower and follower.poll() is None),
                            last_key=last_key,
                        )
                        msg_kind = None
                elif msg_kind == "routing":
                    m_target = PA_LINE_RE.search(line)
                    if m_target and pa and m_target.group(1).lower() == pa:
                        now = time.monotonic()
                        if now - last_announce_at >= 2.0:
                            announce_menu_active(dev, pa, include_active_source=True)
                            last_announce_at = now
                        msg_kind = None
        except Exception:
            pass
        finally:
            for p in (proc, follower):
                if p is not None:
                    try:
                        p.terminate()
                        p.wait(timeout=2)
                    except Exception:
                        try:
                            p.kill()
                            p.wait(timeout=2)
                        except Exception:
                            pass
        time.sleep(2)


if __name__ == "__main__":
    main()
CECPY
chmod 755 /usr/local/bin/quizbox-cec

cat > /etc/systemd/system/quizshow-cec.service <<'CECSVC'
[Unit]
Description=Quizshow HDMI-CEC TV Remote Listener
After=quizshow.service
Wants=quizshow.service

[Service]
Type=simple
ExecStart=/usr/local/bin/quizbox-cec
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
CECSVC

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
systemctl enable avahi-daemon quizshow-network.service quizshow-network-watchdog.service quizshow.service quizshow-cec.service quizshow-splash.service quizshow-kiosk.service
systemctl daemon-reload
systemctl start avahi-daemon quizshow-network.service quizshow-network-watchdog.service quizshow.service quizshow-cec.service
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
