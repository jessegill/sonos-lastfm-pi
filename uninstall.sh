#!/usr/bin/env bash
# sonos-lastfm-pi uninstaller. Removes the scrobbler, its service and (optionally) your saved Last.fm credentials.
#   curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/uninstall.sh | bash
set -uo pipefail

if { : > /dev/tty; } 2>/dev/null; then TTY=/dev/tty; else TTY=/dev/stdin; fi

systemctl --user disable --now sonos-lastfm >/dev/null 2>&1 || true
rm -f "$HOME/.config/systemd/user/sonos-lastfm.service"
systemctl --user daemon-reload 2>/dev/null || true
rm -rf "$HOME/.local/share/sonos-lastfm-pi"
rm -f "$HOME/.local/bin/sonos-lastfm"
echo "✓ Scrobbler and service removed"

printf 'Also delete your saved Last.fm credentials? [y/N] ' > "$TTY"
IFS= read -r ans < "$TTY" || ans=""
case "$ans" in
  y|Y|yes|YES) rm -rf "$HOME/.sonos_lastfm"; echo "✓ Credentials deleted" ;;
  *) echo "Kept credentials in ~/.sonos_lastfm" ;;
esac

# Only turn off linger if nothing else of this user's needs it.
if [ -z "$(ls -A "$HOME/.config/systemd/user/default.target.wants" 2>/dev/null)" ]; then
  loginctl disable-linger "$(id -un)" 2>/dev/null || true
fi
echo "Done."
