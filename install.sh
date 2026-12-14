#!/usr/bin/env bash
# Install vvx-discord-bridge from this repo onto this machine.
#   ./install.sh            scripts, baresip config, bridge.json, user service
#   ./install.sh --network  also the eno1 network config (needs sudo)
set -euo pipefail
cd "$(dirname "$0")"

CONF="$HOME/.config/vvx-bridge"
mkdir -p "$HOME/.local/bin" "$CONF" "$HOME/.config/systemd/user"

install -m755 bin/vvx-bridge bin/discord-leave-voice "$HOME/.local/bin/"
install -m644 config/baresip.conf "$CONF/config"
install -m644 phone/vvx-hotline.cfg "$CONF/"
# Contacts are personal and stay local: only start from the example if there is none yet.
if [[ ! -e $CONF/bridge.json ]]; then
	install -m644 config/bridge.example.json "$CONF/bridge.json"
	echo "Created $CONF/bridge.json from the example: fill in your contacts."
fi
install -m644 systemd/vvx-bridge.service "$HOME/.config/systemd/user/"

if [[ ${1:-} == --network ]]; then
	mac=${VVX_PHONE_MAC:-}
	if [[ ! $mac =~ ^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$ ]]; then
		echo "Set VVX_PHONE_MAC to the phone's MAC address (aa:bb:cc:dd:ee:ff) for --network." >&2
		exit 1
	fi
	tmp=$(mktemp)
	sed "s/@PHONE_MAC@/${mac,,}/" network/10-polycom.network > "$tmp"
	sudo install -m644 "$tmp" /etc/systemd/network/10-polycom.network
	rm -f "$tmp"
	sudo networkctl reload
fi

[[ -e $CONF/discord.json ]] || echo "Next: create $CONF/discord.json (see README), then run discord-leave-voice --setup"
systemctl --user daemon-reload
systemctl --user enable vvx-bridge
systemctl --user restart vvx-bridge
echo "Installed; vvx-bridge restarted."
