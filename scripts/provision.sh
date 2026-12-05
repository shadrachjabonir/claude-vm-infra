#!/usr/bin/env bash
# claude-vm provisioning. Runs as root from the GCE startup-script on every boot,
# so every step must be idempotent. Logs to /var/log/claude-vm-provision.log.
#
# Result: Claude Code installed, default model set to Haiku 5.5, `claude remote-control`
# running as the systemd service claude-rc.service (restarts on failure and after reboot).
set -euo pipefail
exec >>/var/log/claude-vm-provision.log 2>&1
echo "== provision start $(date -u +%FT%TZ)"

md() { curl -fsS -H 'Metadata-Flavor: Google' \
  "http://metadata.google.internal/computeMetadata/v1/instance/attributes/$1" 2>/dev/null || echo "$2"; }

VM_USER="$(md vm-user shadrachjabonir)"
CLAUDE_CODE_VERSION="$(md claude-code-version latest)"
CLAUDE_MODEL="$(md claude-model claude-haiku-5-5)"
RC_NAME="$(md rc-name "$(hostname)")"
HOME_DIR="$(getent passwd "$VM_USER" | cut -d: -f6)"
WORK_DIR="$HOME_DIR/work"

export DEBIAN_FRONTEND=noninteractive

# 1. Base packages (Node for Claude Code, tmux to host the remote-control session, jq for JSON edits).
# Node 22: Debian 12 ships Node 18, which the current Claude Code package does not support.
NODE_MAJOR_WANTED=22
node_major() { node -v 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/' || echo 0; }
if [ "$(node_major)" != "$NODE_MAJOR_WANTED" ]; then
  apt-get update -y
  apt-get install -y --no-install-recommends ca-certificates curl gnupg tmux jq git
  curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR_WANTED}.x" | bash -
  apt-get install -y --no-install-recommends nodejs
fi
if ! command -v tmux >/dev/null || ! command -v jq >/dev/null; then
  apt-get install -y --no-install-recommends tmux jq
fi

# 2. Claude Code. Pin claude-code-version in terraform.tfvars for reproducible images.
if ! command -v claude >/dev/null; then
  npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}"
fi

# 2b. Claude sign-in from Google Secret Manager (no login file in git).
#     Needs the VM's service account to have secretmanager.secretAccessor on the secret.
#     If the secret is missing, provisioning continues and `claude` asks for /login once.
SECRET_NAME="$(md claude-secret-name claude-vm-credentials)"
SECRET_PROJECT="$(md project-id "")"
if [ -n "$SECRET_PROJECT" ]; then
  CREDS="$HOME_DIR/.claude/.credentials.json"
  TOKEN="$(curl -fsS -H 'Metadata-Flavor: Google' \
    http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token \
    | jq -r .access_token)" || TOKEN=""
  if [ -n "$TOKEN" ]; then
    install -d -o "$VM_USER" -g "$VM_USER" "$HOME_DIR/.claude"
    tmp_creds="$(mktemp)"
    if curl -fsS -H "Authorization: Bearer $TOKEN" \
      "https://secretmanager.googleapis.com/v1/projects/$SECRET_PROJECT/secrets/$SECRET_NAME/versions/latest:access" \
      | jq -r '.payload.data' | base64 -d > "$tmp_creds" 2>/dev/null && [ -s "$tmp_creds" ]; then
      install -o "$VM_USER" -g "$VM_USER" -m 600 "$tmp_creds" "$CREDS"
      echo "claude sign-in restored from Secret Manager ($SECRET_NAME)"
    else
      echo "no claude sign-in secret found ($SECRET_NAME); run claude once to /login"
    fi
    rm -f "$tmp_creds"
  fi
fi

# 3. Default model = Haiku 5.5, both for Claude Code settings and for the shell environment.
install -d -o "$VM_USER" -g "$VM_USER" "$HOME_DIR/.claude" "$WORK_DIR"
SETTINGS="$HOME_DIR/.claude/settings.json"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
tmp="$(mktemp)"
jq --arg m "$CLAUDE_MODEL" '.model = $m' "$SETTINGS" > "$tmp"
install -o "$VM_USER" -g "$VM_USER" -m 600 "$tmp" "$SETTINGS"
rm -f "$tmp"
cat > /etc/profile.d/claude-vm.sh <<EOF
export ANTHROPIC_MODEL="$CLAUDE_MODEL"
EOF

# 3b. Pre-trust the work folder so `claude remote-control` does not stop at the folder-trust prompt
#     (it waits for y/N forever otherwise, and the session never registers).
CLAUDE_JSON="$HOME_DIR/.claude.json"
[ -f "$CLAUDE_JSON" ] || echo '{}' > "$CLAUDE_JSON"
tmp="$(mktemp)"
jq --arg d "$WORK_DIR" '.projects[$d].hasTrustDialogAccepted = true | .hasCompletedOnboarding = true' "$CLAUDE_JSON" > "$tmp"
install -o "$VM_USER" -g "$VM_USER" -m 600 "$tmp" "$CLAUDE_JSON"
rm -f "$tmp"

# 4. Wrapper: keep `claude remote-control` alive inside a detached tmux session.
#    The wrapper exits (so systemd restarts it) as soon as that session ends.
cat > /usr/local/bin/claude-rc-run <<'EOF'
#!/usr/bin/env bash
set -u
SESSION=claude-rc
cd "$HOME/work"
tmux kill-session -t "$SESSION" 2>/dev/null || true
tmux new-session -d -s "$SESSION" -c "$HOME/work" "exec claude remote-control --name ${RC_NAME:-claude-vm}"
while tmux has-session -t "$SESSION" 2>/dev/null; do sleep 15; done
echo "claude-rc: tmux session ended, exiting for systemd restart" >&2
exit 1
EOF
chmod 755 /usr/local/bin/claude-rc-run

# 5. systemd service: always on, starts at boot, restarts forever.
cat > /etc/systemd/system/claude-rc.service <<EOF
[Unit]
Description=Claude Remote Control ($RC_NAME)
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
Type=simple
User=$VM_USER
Environment=HOME=$HOME_DIR
Environment=RC_NAME=$RC_NAME
Environment=ANTHROPIC_MODEL=$CLAUDE_MODEL
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/usr/local/bin/claude-rc-run
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# 6. Watchdog: every 5 minutes, start claude-rc again if it is not active.
cat > /usr/local/bin/claude-rc-watchdog <<'EOF'
#!/usr/bin/env bash
if ! systemctl is-active --quiet claude-rc.service; then
  logger -t claude-rc-watchdog "claude-rc not active, restarting"
  systemctl restart claude-rc.service
fi
EOF
chmod 755 /usr/local/bin/claude-rc-watchdog

cat > /etc/systemd/system/claude-rc-watchdog.service <<'EOF'
[Unit]
Description=Check claude-rc and restart it if needed

[Service]
Type=oneshot
ExecStart=/usr/local/bin/claude-rc-watchdog
EOF

cat > /etc/systemd/system/claude-rc-watchdog.timer <<'EOF'
[Unit]
Description=Run claude-rc watchdog every 5 minutes

[Timer]
OnBootSec=3min
OnUnitActiveSec=5min
Unit=claude-rc-watchdog.service

[Install]
WantedBy=timers.target
EOF

# 6b. SSH host keys. A template or image cleaned of host keys boots with sshd refusing to start
#     ("no hostkeys available"). Generate any that are missing, then restart sshd. Idempotent.
ssh-keygen -A >/dev/null 2>&1 || true
systemctl restart ssh >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1 || true

# 7. Keep logs from filling the small disk.
install -d /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/claude-vm.conf <<'EOF'
[Journal]
SystemMaxUse=200M
EOF

systemctl daemon-reload
systemctl restart systemd-journald
# Restart, not just enable --now: an already-running claude-rc may have started before the
# sign-in was restored above, so it must restart to pick the sign-in up.
systemctl enable claude-rc.service claude-rc-watchdog.timer
systemctl restart claude-rc.service
systemctl start claude-rc-watchdog.timer

echo "== provision done $(date -u +%FT%TZ)"
