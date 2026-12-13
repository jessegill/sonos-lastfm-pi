# sonos-lastfm-pi

Scrobble everything your Sonos speakers play to [Last.fm](https://www.last.fm), from a Raspberry Pi.

Sonos dropped its built-in Last.fm scrobbling in 2024. This turns a spare Raspberry Pi into an always-on scrobbler for every room, with every source (Spotify, Apple Music, radio, your own music library). Setup is one command, and the only things you type are your Last.fm login and API key.

It wraps [sonos-lastfm](https://github.com/denya/sonos-lastfm) by Denis Moskalets, which does the actual scrobbling, and handles the setup around it: installing it, checking your login, finding your speakers and starting it automatically on boot.

## What you need

- **A Raspberry Pi** with networking: Zero 2 W, 3, 4 or 5. (The original Zero W also works, but use the 32-bit OS.)
- **A microSD card, 4GB or bigger**, and a power supply for the Pi.
- **The Pi on the same network as your Sonos speakers.** If your Sonos is on a separate guest or IoT network, the Pi has to join that one.
- **A Last.fm account** and a free **Last.fm API key** (step 1).

## Setup

### 1. Get a Last.fm API key (2 minutes)

Go to **https://www.last.fm/api/account/create**, fill in any app name (e.g. "Sonos scrobbler") and submit. It shows an **API key** and a **Shared secret**.

> ⚠️ **Copy the shared secret now. Last.fm only shows it once.** Your [API accounts page](https://www.last.fm/api/accounts) lists the key later but never the secret. If you lose it, create a new API key (it's free and takes a minute) and disable the old one.

> **Use your Last.fm *username*, not your email address.** It's the name in your profile URL: `last.fm/user/<username>`.
> If you sign in to Last.fm with Google or Apple, your account may not have a password. Set one first (Last.fm settings, or "forgot password").

### 2. Put Raspberry Pi OS Lite on the card

1. Install **[Raspberry Pi Imager](https://www.raspberrypi.com/software/)** on your computer.
2. Choose your **Raspberry Pi model** → OS: **Raspberry Pi OS (other) → Raspberry Pi OS Lite (64-bit)** → your SD card.
3. When it asks about OS customisation, click **Edit settings**:
   - **Hostname:** `scrobbler`
   - **Username and password:** anything you'll remember (you'll use them in step 4)
   - **Wireless LAN:** your Wi-Fi name and password, if you're not plugging the Pi in with a cable
   - **Services tab:** turn on **Enable SSH** → *Use password authentication*
   - You don't need Raspberry Pi Connect.
4. Write the card.

### 3. Start the Pi

Put the card in the Pi, plug in the network cable if you're using one, then power it on. Give it **3–5 minutes** for the first boot.

### 4. Run the installer

On a Mac, open **Terminal**. On Windows, open **PowerShell**. Connect to the Pi (use the username from step 2):

```
ssh <username>@scrobbler.local
```

Type `yes` if it asks about trusting the host, then your Pi password. Now run:

```
curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/install.sh | bash
```

It asks for four things: **Last.fm username, Last.fm password, API key, shared secret**. It checks them with Last.fm right away, before installing anything, so if one is wrong it tells you and lets you try again. After that it runs on its own for a few minutes, and when it's done it lists the Sonos speakers it found.

That's it. Play something on Sonos: it appears as "now playing" on your Last.fm profile right away and is scrobbled once about 25% of the track has played. It keeps running and starts by itself whenever the Pi powers up.

## Check that it's working

From your computer, without logging in to the Pi first:

```
ssh <username>@scrobbler.local '~/.local/bin/sonos-lastfm info'
```

This shows your Last.fm account and your **last 10 scrobbles**. If what you just played on Sonos is in the list, everything is working.

To see whether the scrobbler is running and what it's done recently:

```
ssh <username>@scrobbler.local 'systemctl --user status sonos-lastfm'
```

Look for `active (running)`, along with lines like `New speaker found: Kitchen`, `Now playing on Kitchen: …` and `Scrobbled: …`.

## Managing it

Run these on the Pi (after `ssh <username>@scrobbler.local`):

| To… | Run |
|---|---|
| See recent scrobbles | `sonos-lastfm info` |
| See status and recent activity | `systemctl --user status sonos-lastfm` |
| Watch activity live | `journalctl _SYSTEMD_USER_UNIT=sonos-lastfm.service -f` |
| Change your Last.fm login or API key | `curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/install.sh \| bash -s -- --reconfigure` |
| Update to the latest version | `curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/install.sh \| bash -s -- --update` |
| Restart it | `systemctl --user restart sonos-lastfm` |
| Remove it | `curl -fsSL https://raw.githubusercontent.com/jessegill/sonos-lastfm-pi/main/uninstall.sh \| bash` |

## Troubleshooting

**"Authentication Failed" when checking your login.** Most often one of:
- you entered your email instead of your Last.fm username
- the API key and shared secret come from two different Last.fm API apps
- your account uses Google or Apple sign-in and has no Last.fm password
- a stray space got pasted along with a value

**"Invalid API key".** The key was mistyped or incomplete. It's 32 letters and numbers; copy it again from https://www.last.fm/api/accounts.

**Lost the shared secret?** Last.fm doesn't show it again. Create a new API key at https://www.last.fm/api/account/create, then run the `--reconfigure` command (see *Managing it*) with the new key and secret.

**`ssh: Could not resolve hostname scrobbler.local`.** The Pi isn't on the network yet. Wait a few more minutes after first boot. If it's still not there, the Wi-Fi details in Imager were probably wrong: plug the Pi into your router with a network cable and power-cycle it. You can also look for the Pi in your router's list of connected devices and use its IP address instead of `scrobbler.local`.

**"No speakers found".** The Pi and the Sonos speakers are on different networks or subnets (check for a guest or IoT network). The scrobbler keeps looking every 10 seconds, so once they're on the same network it finds them automatically.

**Red light on the Pi flashing instead of solid.** The Pi isn't getting enough power. Use a proper 5V supply (2.5A for a Pi 3, 3A for a Pi 4) and a short, thick cable.

**Wrong things getting scrobbled, or something you only half-heard counting.** The scrobbler counts a track once about 25% of it has played. To match Last.fm's usual rule (half the track or 4 minutes), add `--threshold 50` to the `ExecStart` line in `~/.config/systemd/user/sonos-lastfm.service`, then run `systemctl --user daemon-reload && systemctl --user restart sonos-lastfm`.

## How it works

- Everything installs into your own user account on the Pi: Python packages in `~/.local/share/sonos-lastfm-pi/`, and the service as a systemd *user* service. **No sudo or admin password is needed.**
- Your Last.fm credentials are saved in `~/.sonos_lastfm/.env`, readable only by your Pi user.
- The scrobbler finds Sonos speakers on your local network with [SoCo](https://github.com/SoCo/SoCo), checks what's playing every second, and sends "now playing" updates and scrobbles to Last.fm.
- A fresh Raspberry Pi OS Lite install leaves about 400MB free on a 4GB card; this uses well under 100MB of that.

## Credits

- [sonos-lastfm](https://github.com/denya/sonos-lastfm) by Denis Moskalets (MIT): the scrobbler itself
- [SoCo](https://github.com/SoCo/SoCo) and [pylast](https://github.com/pylast/pylast)

## License

MIT
