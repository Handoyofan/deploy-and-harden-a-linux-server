#!/bin/bash
#
# setup.sh -- runs Steps 2 through 6 of "Deploy and Harden a Linux Server"
# end to end on a fresh Ubuntu Server 24.04 LTS EC2 instance.
#
# WARNING: this hardens SSH and enables a deny-all-incoming firewall.
# Run it only on a disposable test instance, and keep a SECOND SSH session
# open while it runs so you have a way back in if something goes wrong.
#
# Usage:  sudo bash setup.sh
#
# Note: Step 1 (launching the instance and creating the ED25519 key pair)
# happens in the AWS Console and cannot be scripted from the server itself.

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "This script must be run as root: sudo bash $0" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Updating package lists and applying security updates"
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get upgrade -y

# --------------------------------------------------------------------------
# Step 2 -- Deploy Nginx
# --------------------------------------------------------------------------
echo "==> Step 2: installing Nginx"
DEBIAN_FRONTEND=noninteractive apt-get install -y nginx
systemctl enable --now nginx
systemctl is-active --quiet nginx && echo "    Nginx is running"
ss -tlnp | grep -q ':80' && echo "    Something is listening on port 80"
curl -sI http://localhost | head -1

# Reminder: the AWS Security Group must also allow inbound TCP 80,
# which is configured in the EC2 Console, not here.

# --------------------------------------------------------------------------
# Step 3 -- Harden SSH
# --------------------------------------------------------------------------
echo "==> Step 3: hardening SSH"

# Back up the original config once, without clobbering an earlier backup
if [[ ! -f /etc/ssh/sshd_config.bak ]]; then
    cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak
    echo "    Backed up to /etc/ssh/sshd_config.bak"
fi

harden_directive() {
    local key="$1" value="$2" file=/etc/ssh/sshd_config
    if grep -qE "^\s*#?\s*${key}\b" "$file"; then
        # Replace the first occurrence, commented or not
        sed -i "0,/^\s*#\?\s*${key}\b.*/s//${key} ${value}/" "$file"
    else
        printf '%s %s\n' "$key" "$value" >> "$file"
    fi
    echo "    ${key} ${value}"
}

harden_directive PermitRootLogin        no
harden_directive PasswordAuthentication no
harden_directive MaxAuthTries           3
harden_directive LoginGraceTime         30
harden_directive X11Forwarding          no

# Ubuntu 24.04 ships cloud-init drop-ins that can re-enable password auth.
# They are loaded after sshd_config, so override them explicitly.
if [[ -d /etc/ssh/sshd_config.d ]]; then
    cat > /etc/ssh/sshd_config.d/99-hardening.conf <<'EOF'
PermitRootLogin no
PasswordAuthentication no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF
    echo "    Wrote /etc/ssh/sshd_config.d/99-hardening.conf"
fi

# Validate BEFORE restarting -- a syntax error here would lock you out
echo "==> Validating sshd configuration"
if ! sshd -t; then
    echo "    sshd config is INVALID. Restoring backup and aborting." >&2
    cp /etc/ssh/sshd_config.bak /etc/ssh/sshd_config
    rm -f /etc/ssh/sshd_config.d/99-hardening.conf
    exit 1
fi
echo "    Configuration is valid"

systemctl restart ssh
echo "    Effective settings now in force:"
sshd -T | grep -Ei 'permitrootlogin|passwordauthentication|maxauthtries|logingracetime|x11forwarding' \
    | sed 's/^/      /'

# --------------------------------------------------------------------------
# Step 4 -- UFW firewall
# --------------------------------------------------------------------------
echo "==> Step 4: configuring UFW"
ufw default deny incoming
ufw default allow outgoing

# ALLOW SSH FIRST. Enabling a deny-all firewall without this rule
# permanently locks you out of the instance.
ufw allow OpenSSH
ufw allow 80/tcp

ufw --force enable
ufw status verbose

# --------------------------------------------------------------------------
# Step 5 -- Health monitoring via systemd timer
# --------------------------------------------------------------------------
echo "==> Step 5: installing the health check timer"
install -m 755 "${SCRIPT_DIR}/health-check.sh"      /usr/local/bin/health-check.sh
install -m 644 "${SCRIPT_DIR}/health-check.service" /etc/systemd/system/health-check.service
install -m 644 "${SCRIPT_DIR}/health-check.timer"   /etc/systemd/system/health-check.timer

systemctl daemon-reload
systemctl enable --now health-check.timer

# Trigger one run now rather than waiting for the timer
systemctl start health-check.service
echo "    Most recent health check output:"
journalctl -u health-check.service --no-pager -n 20 | sed 's/^/      /'

# --------------------------------------------------------------------------
# Step 6 -- Fail2Ban
# --------------------------------------------------------------------------
echo "==> Step 6: installing Fail2Ban"
DEBIAN_FRONTEND=noninteractive apt-get install -y fail2ban
install -m 644 "${SCRIPT_DIR}/jail.local" /etc/fail2ban/jail.local
systemctl enable --now fail2ban
systemctl restart fail2ban
sleep 2
fail2ban-client status
fail2ban-client status sshd || true

# --------------------------------------------------------------------------
echo
echo "=============================================="
echo "Setup complete."
echo
echo "VERIFY BEFORE CLOSING YOUR EXISTING SESSION:"
echo "  1. From a NEW terminal:"
echo "       ssh -i ~/Downloads/sysadmin-key.pem ubuntu@<PUBLIC-IP>"
echo "  2. Root login should be refused:"
echo "       ssh -i ~/Downloads/sysadmin-key.pem root@<PUBLIC-IP>"
echo "  3. Nginx should still answer publicly:"
echo "       curl -I http://<PUBLIC-IP>"
echo "=============================================="
