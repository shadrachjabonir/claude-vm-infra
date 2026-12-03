#!/usr/bin/env bash
# Run on the VM as root right before it is turned into a reusable image.
# Removes machine-specific state so every VM made from the image gets fresh host keys and IDs.
# Login credentials are removed by default; set KEEP_LOGIN=1 to keep them in the image.
set -euo pipefail

systemctl stop claude-rc.service claude-rc-watchdog.timer 2>/dev/null || true
pkill -u "${VM_USER:-shadrachjabonir}" tmux 2>/dev/null || true

rm -f /etc/ssh/ssh_host_*
truncate -s 0 /etc/machine-id
rm -f /var/lib/dbus/machine-id
apt-get clean
rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*
journalctl --vacuum-size=1M >/dev/null 2>&1 || true
rm -f /var/log/claude-vm-provision.log

for home in /home/*; do
  [ -d "$home" ] || continue
  rm -f "$home/.bash_history"
  if [ "${KEEP_LOGIN:-0}" != "1" ]; then
    rm -f "$home/.claude/.credentials.json"
    rm -rf "$home/.config/gcloud"
  fi
done

echo "image-clean: done (KEEP_LOGIN=${KEEP_LOGIN:-0})"
