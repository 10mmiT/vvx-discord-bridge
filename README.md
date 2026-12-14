# vvx-discord-bridge

A Polycom VVX 201 desk phone as a Discord headset, on Arch Linux + Hyprland.

- Pick up the handset, dial a directory number: the PC rings that Discord DM, or joins that
  server voice channel.
- Someone rings you in a watched DM: the phone rings, showing their name; picking up answers.
- Hang up the handset: the PC leaves the Discord call. Leave in Discord: the phone hangs up.

```
VVX handset ⇄ SIP (cable on eno1) ⇄ baresip ⇄ PipeWire virtual devices ⇄ Discord
                                       ⇅ ctrl_tcp            vvx-bridge ⇄ Discord local RPC
```

## Pieces

| File in repo | Installed to | What it is |
|---|---|---|
| `bin/vvx-bridge` | `~/.local/bin/` | The service: runs baresip, watches Discord over local RPC, glues the two. |
| `bin/discord-leave-voice` | `~/.local/bin/` | Discord RPC client (auth, token refresh); also `--setup` and a standalone "leave voice". |
| `config/baresip.conf` | `~/.config/vvx-bridge/config` | baresip settings: listens on 192.168.50.1 only, G.722 first, auto-answer, ctrl_tcp on 127.0.0.1:4444. |
| `config/bridge.example.json` | `~/.config/vvx-bridge/bridge.json` (only if missing) | Template for the contacts (phone number → DM / voice channel) and options. Your real `bridge.json` stays local and is git-ignored. |
| `systemd/vvx-bridge.service` | `~/.config/systemd/user/` | User service, starts at login. |
| `network/10-polycom.network` | `/etc/systemd/network/` | eno1 = 192.168.50.1, DHCP server, fixed lease 192.168.50.136 for the phone. |
| `phone/vvx-hotline.cfg` | imported on the phone | Line 1 talks straight to baresip, no registration; hot line (auto off-hook) now off. |

Not in the repo (secrets, in `~/.config/vvx-bridge/`): `discord.json` (app client ID + secret),
`discord-token.json` (OAuth token, refreshed automatically). `accounts` is generated from
`bridge.json` at service start.

The PipeWire devices are created by the service: pick **VVX-Mic** as Discord's input and
**VVX-Speaker** as its output. Ignore **VVX-Mic-internal** (internal relay).

## Install / reinstall

```sh
VVX_PHONE_MAC=aa:bb:cc:dd:ee:ff ./install.sh --network
```

`--network` installs the eno1 config with sudo (omit it if that's already in place) and needs
`VVX_PHONE_MAC`, the phone's MAC address, for its fixed DHCP lease. Find it on the label on the
back, or, once the phone has an address, with `networkctl status eno1` ("Offered DHCP leases").

Then, once per machine:

1. **Discord app**: https://discord.com/developers/applications → New Application. Under
   OAuth2, add exactly **one** redirect, `http://localhost`, and save. Copy client ID and
   secret into `~/.config/vvx-bridge/discord.json` (`chmod 600`):
   `{"client_id": "…", "client_secret": "…"}`
2. `discord-leave-voice --setup` and accept the Authorize prompt in Discord.
3. Discord: Voice & Video → Input **VVX-Mic**, Output **VVX-Speaker**.

## The phone

- Admin password: not stored here. Set your own on the phone (Settings → Advanced →
  Administration Settings → Change Admin Password). A short, simple one you'll remember is fine:
  the phone is only reachable over the direct cable to this PC. The default after a factory
  reset is 456. Web UI: http://192.168.50.136, "Admin" login (the web UI sends username
  `Polycom`).
- **Base Profile must be Generic** (Settings → Advanced → Administration Settings). It came in
  Lync/Skype mode: in that mode it signals over TLS on 5061 and never sends a SIP BYE, so
  hang-ups and outgoing calls silently go nowhere. A factory reset does not change it.
- Web server: Administration Settings → Web Server Configuration → Web Server **Enabled**,
  Web Config Mode **HTTP/HTTPS** (both were off after the factory reset).
- Cable goes in the phone's **LAN** port, not the PC port.
- Import `phone/vvx-hotline.cfg` via the web UI: Utilities → Import & Export Configuration.
- Directory: add contacts by hand on the phone (Directories → Contact Directory), using the
  same numbers as `bridge.json`. The web UI has no directory import.
- Factory reset without the password: power-cycle, hold **1 3 5** during boot, and enter the
  phone's MAC address as the password (on the label on the back; lowercase, no colons).

## Contacts (`bridge.json`)

```json
"contacts": {
  "101": {"name": "A friend", "dm": "<DM channel id>"},
  "200": {"name": "A server voice channel", "channel": "<voice channel id>"}
}
```

`dm` entries are called (and watched for incoming calls); `channel` entries are joined. Channel
IDs: Discord Developer Mode → right-click → Copy Channel ID. After editing:
`systemctl --user restart vvx-bridge` (give Discord up to ~30 s to accept the reconnect).
Unknown numbers are answered and hung up.

Other keys: `phone` (SIP URI of the phone), `ring_channels` (extra DMs to watch),
`join_on_pickup` / `call_on_pickup` (legacy hot-line behaviour), `call_shortcut`.

## How the Discord side works, and its limits

- Discord's local RPC (closed beta, works for the app's owner) can **join** a call/channel and
  **leave**, but cannot **ring** anyone or report ringing. So:
  - *Incoming ring*: subscribe to `VOICE_STATE_CREATE` per watched DM; someone else appearing
    there while you're not in voice = ringing. Answer = `SELECT_VOICE_CHANNEL` on the DM.
    Approach from [snrgarb/discord-rpc-research](https://github.com/snrgarb/discord-rpc-research).
  - *Outgoing DM call*: `SELECT_TEXT_CHANNEL` to open the DM, then Hyprland sends Discord's
    "start call" shortcut (Ctrl + ') to the Discord window and restores focus.
- **Keyboard layout is Norwegian**: Discord matches shortcuts by physical position, so Ctrl + '
  must be sent as keysym `ae` (`"call_shortcut": "CTRL, ae"`). Sending `apostrophe` opens
  Discord's keyboard-combos screen instead.
- **Hyprland 0.57+ (Lua config)**: `hyprctl dispatch` takes Lua, e.g.
  `hl.dsp.focus({ window = "address:0x…" })`,
  `hl.dsp.send_shortcut({ mods = "CTRL", key = "ae", window = "address:0x…" })`.
- Can't decline from the phone; group DM calls untested.

## Debugging

- `journalctl --user -u vvx-bridge -f`: one plain line per step ("Discord call from …: ringing
  the phone", "hung up: leaving Discord voice", …), plus baresip's own output.
- Packet capture: `sudo timeout 120 tcpdump -i eno1 -nn -Z $USER -w vvx.pcap`.
- Phone's own log: web UI → Diagnostics, or
  `curl -b "Authorization=Basic $(printf "Polycom:$VVX_ADMIN_PASS" | base64)" -H 'Referer: http://192.168.50.136/home.htm' 'http://192.168.50.136/Diagnostics/log?value=app'`.
- `rtp_timeout 2` in baresip.conf ends a call if the phone stops sending audio: a safety net
  from when the phone (in Lync mode) didn't send BYE.
- The firewall rule `ufw allow in on eno1` was added during setup but turned out not to be needed.
