#!/usr/bin/env bash
# sonos-lastfm-pi installer
# Scrobble everything your Sonos speakers play to Last.fm, from a Raspberry Pi.
#
#   curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/install.sh | bash
#
# Options (pass after `bash -s --` when piping):
#   --reconfigure   ask for Last.fm credentials again even if some are saved
#   --update        upgrade sonos-lastfm and restart, keep credentials
#
# No sudo needed. Everything is installed for the current user.

set -euo pipefail

SONOS_LASTFM_VERSION="${SONOS_LASTFM_VERSION:-1.1.1}"
APP_DIR="$HOME/.local/share/sonos-lastfm-pi"
VENV="$APP_DIR/venv"
BIN_LINK="$HOME/.local/bin/sonos-lastfm"
CRED_DIR="$HOME/.sonos_lastfm"
CRED_FILE="$CRED_DIR/.env"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_FILE="$UNIT_DIR/sonos-lastfm.service"

RECONFIGURE=0
UPDATE_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --reconfigure) RECONFIGURE=1 ;;
    --update) UPDATE_ONLY=1 ;;
    -h|--help) echo "Usage: install.sh [--reconfigure | --update]"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

# ---------- output helpers ----------
if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B=; G=; Y=; R=; N=; fi
step() { printf '\n%s==> %s%s\n' "$B" "$1" "$N"; }
ok()   { printf '%s✓%s %s\n' "$G" "$N" "$1"; }
warn() { printf '%s!%s %s\n' "$Y" "$N" "$1"; }
die()  { printf '%s✗ %s%s\n' "$R" "$1" "$N" >&2; exit 1; }

# Prompts read from the terminal, so this works when piped from curl.
if { : > /dev/tty; } 2>/dev/null; then TTY=/dev/tty; else TTY=/dev/stdin; fi
trim()       { sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
ask()        { local v; printf '%s' "$1" > "$TTY"; IFS= read -r v < "$TTY"; printf '%s' "$v" | trim; }
ask_secret() { local v; printf '%s' "$1" > "$TTY"; IFS= read -rs v < "$TTY"; printf '\n' > "$TTY"; printf '%s' "$v" | trim; }

echo "${B}sonos-lastfm-pi${N} — Sonos → Last.fm scrobbler for Raspberry Pi"

# ---------- 1. preflight ----------
step "Checking this Pi"
[ "$(uname -s)" = "Linux" ] || die "This installer is for Raspberry Pi OS / Linux."
[ "$(id -u)" -ne 0 ] || die "Run this as your normal user, not with sudo."
command -v python3 >/dev/null || die "python3 not found. Use Raspberry Pi OS Lite (Bookworm or newer)."
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3,10) else 1)' \
  || die "Python 3.10+ required (found $(python3 --version)). Use a current Raspberry Pi OS."
command -v systemctl >/dev/null || die "systemd not found."
ok "$(. /etc/os-release && echo "$PRETTY_NAME"), $(python3 --version), $(uname -m)"

if ! curl -fsS --max-time 10 -o /dev/null https://pypi.org/simple/sonos-lastfm/ 2>/dev/null; then
  die "Can't reach the internet (pypi.org). Check the Pi's network connection."
fi
ok "Internet connection"

free_mb=$(df -Pm "$HOME" | awk 'NR==2{print $4}')
if [ "${free_mb:-0}" -lt 200 ]; then
  die "Only ${free_mb}MB free on the card. Need at least 200MB."
fi
ok "${free_mb}MB free on the card"

# ---------- 2. credentials (checked before installing anything) ----------
validate_creds() {
  # Logs in to Last.fm exactly the way the scrobbler will (auth.getMobileSession),
  # using only Python's standard library, so it works before anything is installed.
  # Values come via environment variables, never the command line.
  python3 - <<'PY' 2>&1
import os, sys, hashlib, urllib.request, urllib.parse, urllib.error, xml.etree.ElementTree as ET
p = {"method": "auth.getMobileSession", "api_key": os.environ["V_KEY"],
     "username": os.environ["V_USER"], "password": os.environ["V_PASS"]}
sig = "".join(k + p[k] for k in sorted(p)) + os.environ["V_SECRET"]
p["api_sig"] = hashlib.md5(sig.encode("utf-8")).hexdigest()
req = urllib.request.Request("https://ws.audioscrobbler.com/2.0/",
                             data=urllib.parse.urlencode(p).encode(), method="POST")
try:
    body = urllib.request.urlopen(req, timeout=20).read()
except urllib.error.HTTPError as e:
    body = e.read()
except Exception as e:
    print(f"ERROR: couldn't reach Last.fm ({e})"); sys.exit(1)
try:
    root = ET.fromstring(body)
except ET.ParseError:
    print("ERROR: unexpected reply from Last.fm"); sys.exit(1)
if root.get("status") == "ok":
    print(root.findtext("session/name") or os.environ["V_USER"]); sys.exit(0)
err = root.find("error")
print("ERROR: " + (err.text.strip() if err is not None and err.text else "login failed")); sys.exit(1)
PY
}

have_creds=0
if [ -f "$CRED_FILE" ] && grep -q '^LASTFM_API_SECRET=' "$CRED_FILE"; then have_creds=1; fi

if [ "$UPDATE_ONLY" -eq 1 ] && [ "$have_creds" -eq 0 ]; then
  die "No saved credentials. Run the installer without --update first."
fi

if [ "$UPDATE_ONLY" -eq 0 ] && { [ "$have_creds" -eq 0 ] || [ "$RECONFIGURE" -eq 1 ]; }; then
  step "Last.fm account"
  cat > "$TTY" <<EOF
You need 4 things. Get an API key and shared secret at:
  https://www.last.fm/api/account/create   (any app name works)
Last.fm shows the shared secret ONCE, at creation. If you didn't save it,
just create a new API key.

Use your Last.fm USERNAME, not your email address. It's the name in your
profile URL: last.fm/user/<username>.
If you sign in to Last.fm with Google/Apple, set a Last.fm password first
(Settings → Password, or "forgot password").
Password and secret are hidden as you type.

EOF
  for attempt in 1 2 3; do
    LF_USER=$(ask        "Last.fm username:      ")
    while [[ "$LF_USER" == *@* ]]; do
      warn "That's an email address. Last.fm needs your USERNAME — it's in your profile URL: last.fm/user/<username>"
      LF_USER=$(ask      "Last.fm username:      ")
    done
    LF_PASS=$(ask_secret "Last.fm password:      ")
    LF_KEY=$(ask         "API key:               ")
    LF_SECRET=$(ask_secret "Shared secret:         ")
    if ! [[ "$LF_KEY" =~ ^[0-9a-fA-F]{32}$ ]]; then warn "That API key doesn't look right (expected 32 letters/numbers)."; fi
    printf 'Checking with Last.fm... ' > "$TTY"
    if out=$(V_USER="$LF_USER" V_PASS="$LF_PASS" V_KEY="$LF_KEY" V_SECRET="$LF_SECRET" validate_creds); then
      printf '\n' > "$TTY"; ok "Logged in to Last.fm as ${out}"
      break
    fi
    printf '\n' > "$TTY"
    warn "Last.fm said: ${out#ERROR: }"
    cat > "$TTY" <<'EOF'
Most common causes:
  • key and secret are from two different API apps
  • email entered instead of username
  • account uses Google/Apple sign-in and has no Last.fm password
  • a stray space when pasting
EOF
    [ "$attempt" -lt 3 ] || die "Couldn't log in after 3 tries. Re-run the installer when ready."
    echo "Try again:" > "$TTY"
  done
  mkdir -p "$CRED_DIR"; chmod 700 "$CRED_DIR"
  ( umask 077
    { echo "LASTFM_USERNAME=$LF_USER"; echo "LASTFM_PASSWORD=$LF_PASS";
      echo "LASTFM_API_KEY=$LF_KEY";   echo "LASTFM_API_SECRET=$LF_SECRET"; } > "$CRED_FILE" )
  chmod 600 "$CRED_FILE"
  unset LF_PASS LF_SECRET
  ok "Credentials saved to $CRED_FILE (readable only by $(id -un))"
  echo "That's all the input needed — the rest runs on its own (2–5 minutes)."
else
  ok "Using saved Last.fm credentials (re-run with --reconfigure to change)"
fi

# ---------- 3. install ----------
step "Installing sonos-lastfm ${SONOS_LASTFM_VERSION}"
mkdir -p "$APP_DIR" "$HOME/.local/bin"
if [ ! -x "$VENV/bin/python" ]; then
  python3 -m venv "$VENV" 2>/dev/null || die "Couldn't create a Python environment. Run: sudo apt install -y python3-venv  — then re-run this installer."
fi
"$VENV/bin/pip" install --quiet --disable-pip-version-check --no-cache-dir --upgrade "sonos-lastfm==${SONOS_LASTFM_VERSION}" \
  || die "Install failed. Check the network and re-run."
ln -sf "$VENV/bin/sonos-lastfm" "$BIN_LINK"
ok "Installed (command: sonos-lastfm)"

# ---------- 4. find speakers ----------
step "Looking for Sonos speakers"
speakers=$("$VENV/bin/python" - <<'PY' 2>/dev/null || true
import soco
zs = soco.discover(timeout=8) or set()
for z in sorted(zs, key=lambda z: z.player_name):
    print(f"{z.player_name} ({z.ip_address})")
PY
)
if [ -n "$speakers" ]; then
  while IFS= read -r s; do ok "$s"; done <<< "$speakers"
else
  warn "No speakers found yet. The Pi must be on the same network as your Sonos"
  warn "(not a guest/IoT network). The scrobbler keeps looking every 10s, so this"
  warn "is fine if your speakers are asleep or on another network you'll fix later."
fi

# ---------- 5. run on boot ----------
step "Setting it to run automatically"
mkdir -p "$UNIT_DIR"
cat > "$UNIT_FILE" <<EOF
[Unit]
Description=Sonos to Last.fm scrobbler (sonos-lastfm-pi)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$VENV/bin/sonos-lastfm run --daemon
Restart=always
RestartSec=15

[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload
systemctl --user enable sonos-lastfm >/dev/null 2>&1
systemctl --user restart sonos-lastfm

# Linger = keep user services running after reboot without anyone logged in.
if loginctl enable-linger "$(id -un)" 2>/dev/null && \
   [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" = "yes" ]; then
  ok "Starts on boot"
else
  warn "Couldn't enable start-on-boot without admin rights. Run this once:"
  warn "  sudo loginctl enable-linger $(id -un)"
fi

sleep 5
if systemctl --user is-active --quiet sonos-lastfm; then
  ok "Scrobbler is running"
else
  systemctl --user status sonos-lastfm --no-pager -n 20 || true
  die "The scrobbler didn't start. See the log above."
fi

cat <<EOF

${G}${B}Done.${N} Play something on Sonos — it shows as "now playing" on Last.fm
right away and scrobbles once ~25% of the track has played.

  Recent scrobbles:           sonos-lastfm info
  Check status / recent log:  systemctl --user status sonos-lastfm
  Live log:                   journalctl _SYSTEMD_USER_UNIT=sonos-lastfm.service -f
  Change Last.fm login:       curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/install.sh | bash -s -- --reconfigure
  Update:                     curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/install.sh | bash -s -- --update
  Uninstall:                  curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/uninstall.sh | bash
EOF
