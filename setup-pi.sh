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

cat > /usr/local/bin/quizbox-wifi <<WIFIPY_HDR
#!/usr/bin/env python3
HOTSPOT_NAME = ${HOTSPOT_NAME@Q}
HOTSPOT_SSID = ${HOTSPOT_SSID@Q}
HOTSPOT_PASS = ${HOTSPOT_PASS@Q}
HOTSPOT_IP = ${HOTSPOT_IP@Q}
WIFIPY_HDR
cat >> /usr/local/bin/quizbox-wifi <<'WIFIPY'
import json
import os
import subprocess
import sys
import time

STATUS_DIR = "/run/quizshow"
STATUS_FILE = os.path.join(STATUS_DIR, "network-mode.json")


def run(cmd, timeout=15):
    return subprocess.run(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )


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


def get_saved_wifi_ssids():
    res = run(["nmcli", "-t", "-f", "NAME,TYPE", "con", "show"])
    names = []
    for line in res.stdout.splitlines():
        parts = line.rsplit(":", 1)
        if len(parts) == 2 and parts[1] == "802-11-wireless":
            con_name = parts[0]
            if con_name == HOTSPOT_NAME:
                continue
            ssid_res = run(["nmcli", "-g", "802-11-wireless.ssid", "con", "show", con_name])
            ssid = ssid_res.stdout.strip() or con_name
            if ssid and ssid != HOTSPOT_SSID and ssid not in names:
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

    if hotspot_active:
        mode = "hotspot"
    elif active_ssid:
        mode = "wifi"
    elif eth_connected:
        mode = "lan"
    else:
        mode = "unknown"

    stored = read_status_file()
    out = {
        "available": True,
        "mode": mode,
        "hotspotActive": hotspot_active,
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
    run(["nmcli", "con", "up", HOTSPOT_NAME], timeout=20)
    data = {
        "mode": "hotspot",
        "ssid": HOTSPOT_SSID,
        "password": HOTSPOT_PASS,
        "ip": HOTSPOT_IP,
    }
    if last_error:
        data["lastError"] = last_error
    write_status(data)


def do_connect_worker(ssid, password):
    time.sleep(1.0)
    run(["nmcli", "con", "down", HOTSPOT_NAME], timeout=15)
    time.sleep(1.0)
    try:
        run(["nmcli", "dev", "wifi", "rescan", "ifname", "wlan0"], timeout=10)
        time.sleep(2.5)
    except Exception:
        pass

    # If a saved profile for this SSID already exists and no new password was supplied, try bringing it up first
    existing_con = None
    con_res = run(["nmcli", "-t", "-f", "NAME,TYPE", "con", "show"])
    for line in con_res.stdout.splitlines():
        parts = line.rsplit(":", 1)
        if len(parts) == 2 and parts[1] == "802-11-wireless" and parts[0] != HOTSPOT_NAME:
            s = run(["nmcli", "-g", "802-11-wireless.ssid", "con", "show", parts[0]]).stdout.strip()
            if s == ssid:
                existing_con = parts[0]
                break

    connected = False
    if existing_con and not password:
        r = run(["nmcli", "con", "up", existing_con], timeout=25)
        connected = r.returncode == 0
    else:
        if existing_con:
            run(["nmcli", "con", "delete", existing_con], timeout=10)
        cmd = ["nmcli", "dev", "wifi", "connect", ssid, "ifname", "wlan0"]
        if password:
            cmd += ["password", password]
        r = run(cmd, timeout=30)
        connected = r.returncode == 0

        if not connected:
            # Fallback: create explicit profile (works for hidden SSIDs or slow scans)
            con_name = f"quizbox-wifi-{ssid}"
            run(["nmcli", "con", "delete", con_name], timeout=10)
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
            r2 = run(["nmcli", "con", "up", con_name], timeout=30)
            connected = r2.returncode == 0
            if not connected:
                run(["nmcli", "con", "delete", con_name], timeout=10)

    if connected:
        for _ in range(15):
            ip = get_device_ip("wlan0")
            if ip:
                write_status({"mode": "lan", "ssid": ssid, "ip": ip})
                return
            time.sleep(1.0)
        write_status({"mode": "lan", "ssid": ssid})
        return

    activate_hotspot(
        last_error=f"Verbindung zu „{ssid}“ fehlgeschlagen. Bitte WLAN-Name, Passwort und Empfang prüfen."
    )


def do_hotspot_worker():
    time.sleep(1.0)
    activate_hotspot()


def do_power_worker(mode):
    time.sleep(1.0)
    if mode == "reboot":
        subprocess.run(["systemctl", "reboot"], check=False)
    elif mode == "shutdown":
        subprocess.run(["systemctl", "poweroff"], check=False)


UPDATE_STATUS_FILE = "/run/quizshow/update-status.json"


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
    import shutil
    import tarfile
    import urllib.request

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
            tf.extractall(stage_dir)
        if not os.path.isfile(os.path.join(stage_dir, "server.mjs")) or not os.path.isfile(
            os.path.join(stage_dir, "web-ui", "index.html")
        ):
            raise RuntimeError("Ungültiges Update-Paket (server.mjs oder web-ui fehlt).")

        write_update_status("running", "Installiere neue Dateien…", 88)
        owner_uid, owner_gid = None, None
        try:
            st = os.stat(app_dir)
            owner_uid, owner_gid = st.st_uid, st.st_gid
        except Exception:
            pass

        for name in ("server.mjs", "boot-splash.png", "version.json"):
            src = os.path.join(stage_dir, name)
            if os.path.isfile(src):
                shutil.copy2(src, os.path.join(app_dir, name))
        for dirname in ("web-ui", "sample-quizzes"):
            src_d = os.path.join(stage_dir, dirname)
            dst_d = os.path.join(app_dir, dirname)
            if os.path.isdir(src_d):
                shutil.rmtree(dst_d, ignore_errors=True)
                shutil.copytree(src_d, dst_d)

        if owner_uid is not None and owner_gid is not None:
            for root_dir, dirs, files in os.walk(app_dir):
                os.chown(root_dir, owner_uid, owner_gid)
                for f in files:
                    try:
                        os.chown(os.path.join(root_dir, f), owner_uid, owner_gid)
                    except Exception:
                        pass

        write_update_status("restarting", "Starte QuizBox neu…", 96)
        time.sleep(0.6)
        subprocess.run(["systemctl", "restart", "quizshow.service", "quizshow-kiosk.service"], check=False)
    except Exception as exc:
        msg = f"Update fehlgeschlagen: {exc}"
        write_update_status("error", msg, 0)
        write_error(msg)
    finally:
        try:
            os.remove(tmp_tar)
        except Exception:
            pass
        shutil.rmtree(stage_dir, ignore_errors=True)


def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: quizbox-wifi {status|scan|connect|hotspot|power|update}")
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
        env = os.environ.copy()
        env["QB_WIFI_SSID"] = ssid
        env["QB_WIFI_PASS"] = password
        subprocess.Popen(
            [sys.executable, __file__, "_connect-worker"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            env=env,
        )
        print(json.dumps({"ok": True, "switching": True, "ssid": ssid}))
    elif action == "_connect-worker":
        do_connect_worker(os.environ.get("QB_WIFI_SSID", ""), os.environ.get("QB_WIFI_PASS", ""))
    elif action == "hotspot":
        subprocess.Popen(
            [sys.executable, __file__, "_hotspot-worker"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        print(json.dumps({"ok": True, "switching": True}))
    elif action == "_hotspot-worker":
        do_hotspot_worker()
    elif action == "power":
        mode = sys.argv[2] if len(sys.argv) >= 3 else ""
        if mode not in ("reboot", "shutdown"):
            sys.exit("Usage: quizbox-wifi power {reboot|shutdown}")
        subprocess.Popen(
            [sys.executable, __file__, "_power-worker", mode],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        print(json.dumps({"ok": True, "action": mode}))
    elif action == "_power-worker":
        mode = sys.argv[2] if len(sys.argv) >= 3 else ""
        do_power_worker(mode)
    elif action == "update":
        bundle_url = "https://quizroom-azure.vercel.app/quizshow-pi-bundle.tar.gz"
        subprocess.Popen(
            [sys.executable, __file__, "_update-worker", bundle_url],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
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
import json
import os
import re
import subprocess
import time
import urllib.request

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
    "previous-channel": "BACK",
    "root-menu": "MENU",
    "setup-menu": "MENU",
    "contents-menu": "MENU",
    "top-menu": "MENU",
    "device-menu": "MENU",
    "f1-blue": "MENU",
}

CMD_RE = re.compile(r"ui-cmd:\s*([a-z0-9-]+)", re.IGNORECASE)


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


def init_cec():
    subprocess.run(
        ["cec-ctl", "-d0", "--playback", "--osd-name", "QuizBox"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )


def main():
    while True:
        if not os.path.exists("/dev/cec0"):
            time.sleep(5)
            continue
        init_cec()
        proc = subprocess.Popen(
            ["cec-ctl", "-d0", "--monitor"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )
        in_press = False
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                if "USER_CONTROL_PRESSED" in line:
                    in_press = True
                    continue
                if "USER_CONTROL_RELEASED" in line:
                    in_press = False
                    continue
                if in_press:
                    m = CMD_RE.search(line)
                    if m:
                        mapped = KEY_MAP.get(m.group(1).lower())
                        if mapped:
                            post_key(mapped)
                        in_press = False
        except Exception:
            pass
        finally:
            try:
                proc.terminate()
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
systemctl enable avahi-daemon quizshow-network.service quizshow.service quizshow-cec.service quizshow-splash.service quizshow-kiosk.service
systemctl daemon-reload
systemctl start avahi-daemon quizshow-network.service quizshow.service quizshow-cec.service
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
