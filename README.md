# Deploy and Harden a Linux Server

**Author:** handoyofams@gmail.com
**Email:** handoyofams@gmail.com

Provision, connect, secure, serve, and monitor an Ubuntu Server 24.04 LTS instance on AWS EC2 — the core sysadmin workflow, end to end, with every command and script needed to reproduce it.

---

## Table of Contents

- [Project Overview](#project-overview)
- [Architecture and Security Layers](#architecture-and-security-layers)
- [Step 1 — Launching an EC2 Instance and Connecting via SSH](#step-1--launching-an-ec2-instance-and-connecting-via-ssh)
- [Step 2 — Deploying Nginx and Proving Public Accessibility](#step-2--deploying-nginx-and-proving-public-accessibility)
- [Step 3 — Hardening SSH and Blocking Unauthorized Access](#step-3--hardening-ssh-and-blocking-unauthorized-access)
- [Step 4 — Configuring UFW Firewall for Defense-in-Depth](#step-4--configuring-ufw-firewall-for-defense-in-depth)
- [Step 5 — Automating System Health Monitoring with a Systemd Timer](#step-5--automating-system-health-monitoring-with-a-systemd-timer)
- [Step 6 — Installing Fail2Ban for Automated Intrusion Prevention](#step-6--installing-fail2ban-for-automated-intrusion-prevention)
- [Reflections and Takeaways](#reflections-and-takeaways)
- [Repository Contents](#repository-contents)

---

## Project Overview

### Goals and motivation

My goal is to deploy and harden a Linux server on AWS EC2 while following a practical core sysadmin workflow: provision, connect, secure, serve, and monitor. Through this project, I aim to strengthen my Linux system administration, AWS, and server security skills by applying each step in a real-world environment. This hands-on experience will help me understand how to properly configure, secure, maintain, and monitor a cloud-based Linux server.

### Environment

| Item | Value |
| --- | --- |
| Cloud provider | AWS EC2 |
| Operating system | Ubuntu Server 24.04 LTS (`6.17.0-1017-aws`, x86_64) |
| Instance size | `t2.micro` / `t3.micro` (free tier eligible) |
| Key type | ED25519 SSH key pair |
| Web server | Nginx |
| Host firewall | UFW (Uncomplicated Firewall) |
| Automation | Bash + systemd service and timer |
| Intrusion prevention | Fail2Ban |
| Local workstation | macOS terminal |

### Skills demonstrated

- Provisioning and lifecycle management of cloud compute instances
- Public key cryptography and SSH key hygiene (`chmod 400`, ED25519)
- Linux service management with `systemctl`
- Web server deployment and public exposure verification
- SSH daemon hardening (`/etc/ssh/sshd_config`)
- Network access control at two layers: AWS Security Groups and host-level UFW
- Bash scripting for operational monitoring
- Scheduled automation using systemd timers instead of cron
- Log inspection and verification with `journalctl`
- Automated intrusion prevention with Fail2Ban

---

## Architecture and Security Layers

Traffic reaching the server passes through several independent controls. Each one is layered so that the failure or misconfiguration of a single control does not expose the host. This is the principle of **defense-in-depth**.

```
                       Internet
                          |
                          v
        +---------------------------------------+
        |  Layer 1: AWS Security Group          |   Cloud-level packet filter.
        |  Allow: TCP 22 (SSH), TCP 80 (HTTP)   |   Applied outside the OS.
        +---------------------------------------+
                          |
                          v
        +---------------------------------------+
        |  Layer 2: UFW host firewall           |   OS-level packet filter.
        |  Default deny incoming / allow out    |   Survives SG misconfiguration.
        +---------------------------------------+
                          |
                          v
        +---------------------------------------+
        |  Layer 3: SSH daemon hardening        |   Key-only auth, no root login,
        |  No root, no passwords, 3 tries max   |   limited retries and grace time.
        +---------------------------------------+
                          |
                          v
        +---------------------------------------+
        |  Layer 4: Fail2Ban                    |   Behavioural blocking. Bans
        |  Bans repeat offenders automatically  |   IPs that keep failing auth.
        +---------------------------------------+
                          |
                          v
        +---------------------------------------+
        |  Layer 5: Health monitoring           |   Systemd timer runs a Bash
        |  Bash script + systemd timer          |   health check every 10 minutes.
        +---------------------------------------+
                          |
                          v
                  Ubuntu 24.04 LTS
                  Nginx on port 80
```

---

## Step 1 — Launching an EC2 Instance and Connecting via SSH

### What this step achieves

This step establishes the foundation of the Linux server environment. It provisions an Ubuntu Server 24.04 LTS instance on AWS EC2, creates a secure ED25519 SSH key pair for authentication, and verifies remote access by connecting to the server from my Mac terminal via SSH. This confirms that the EC2 instance is running correctly and that I have secure administrative access to begin the subsequent hardening and configuration steps.

### Detailed explanation

An EC2 instance is a virtual machine running in an AWS data centre. When it is launched, AWS attaches it to a Virtual Private Cloud (VPC) subnet, assigns it a public IPv4 address, and injects the public half of the chosen SSH key pair into `/home/ubuntu/.ssh/authorized_keys` on first boot. Nothing else is required to authenticate — the server never sees a password, and there is no password to steal or brute-force.

The key pair is **ED25519** rather than RSA. ED25519 uses elliptic-curve cryptography, giving roughly the security of a 3072-bit RSA key in a key that is a fraction of the size, with faster signing and verification and no dependence on a good random number generator at signing time. The private half stays on my Mac and is never transmitted anywhere.

Two details matter here:

1. **The instance must be in a subnet with a route to an Internet Gateway** and be assigned a public IP, otherwise the SSH connection will simply time out with no error message.
2. **The Security Group must allow inbound TCP 22.** During launch, AWS creates a default group that allows SSH from `0.0.0.0/0`. Restricting this to my own IP address is the safer configuration.

### Steps and commands

**1. Launch the instance in the AWS Console**

| Setting | Value |
| --- | --- |
| Name | `sysadmin-server` |
| AMI | Ubuntu Server 24.04 LTS (64-bit x86) |
| Instance type | `t2.micro` (free tier) |
| Key pair | Create new → name `sysadmin-key`, type **ED25519**, format **.pem** |
| Network settings | Allow SSH traffic — restricted to **My IP** |
| Storage | 8 GiB gp3 (default) |

The `.pem` file downloads once and once only. If it is lost, the instance cannot be accessed and must be replaced.

**2. Protect the private key on the local machine**

```bash
# Move the key somewhere predictable
mv ~/Downloads/sysadmin-key.pem ~/Downloads/sysadmin-key.pem

# Lock the permissions down to owner-read-only
chmod 400 ~/Downloads/sysadmin-key.pem

# Confirm the result: -r-------- means read-only for the owner, nothing for anyone else
ls -l ~/Downloads/sysadmin-key.pem
```

**3. Connect to the server over SSH**

```bash
# Replace <PUBLIC-IP> with the instance's public IPv4 address from the EC2 Console
ssh -i ~/Downloads/sysadmin-key.pem ubuntu@<PUBLIC-IP>
```

On the first connection SSH prints the server's host key fingerprint and asks whether to continue. Answering `yes` stores the fingerprint in `~/.ssh/known_hosts`, so any future change to that key — which could indicate a man-in-the-middle — produces a loud warning.

**4. Verify the session and update the system**

```bash
# Confirm which user and which host you are on
whoami                  # -> ubuntu
hostname                # -> ip-XXX-XX-XX-XXX
uname -a                # kernel and architecture
lsb_release -a          # confirms Ubuntu 24.04 LTS

# Apply all pending security updates before anything else is installed
sudo apt update && sudo apt upgrade -y
```

![Successful SSH connection to the Ubuntu 24.04 LTS EC2 instance](images/2.png)

The login banner confirms the connection: Ubuntu 24.04.4 LTS on kernel `6.17.0-1017-aws`, with the system load, disk usage, memory usage, and process count reported at login.

### Key pair security

I ran "chmod 400" on the file because SSH requires the chmod 400 command sets the file to read-only for root and no access for anyone else. SSH refuses to use a key file if other users on the system can read it. This is a security requirement, not optional.

**Why SSH enforces this:** the private key is the sole credential for the server. If the file is group- or world-readable, any other account on the workstation — or any process running as another user — can copy it and impersonate me indefinitely. Rather than trust the operator to notice, OpenSSH refuses to load a key whose permissions are too open and aborts with `UNPROTECTED PRIVATE KEY FILE!`.

The octal `400` breaks down as follows:

| Digit | Applies to | Value | Meaning |
| --- | --- | --- | --- |
| `4` | Owner | `r--` | read only |
| `0` | Group | `---` | no access |
| `0` | Others | `---` | no access |

---

## Step 2 — Deploying Nginx and Proving Public Accessibility

### What this step achieves

This step transforms the Ubuntu EC2 instance into a functional web server. By installing and verifying Nginx, configuring the EC2 security group to allow HTTP traffic, and accessing the server through its public IP address, I confirm that the web server is properly configured and accessible from the internet. This demonstrates the complete path from server configuration → network access → live web service.

### Detailed explanation

Installing Nginx is only one third of the job. A working public web service requires three separate things to be true at the same time:

1. **The process is running and bound to port 80** — verified with `systemctl` and `ss`.
2. **The operating system permits the traffic** — at this point UFW is not yet enabled, so the host is not blocking anything. It will be in Step 4, and port 80 must be explicitly re-allowed there.
3. **The AWS Security Group permits the traffic** — the Security Group is evaluated *before* packets ever reach the instance, so a missing rule here produces a silent timeout in the browser rather than a connection-refused error.

That distinction is a useful diagnostic: **connection refused** means the packet reached the host but nothing was listening; **connection timed out** usually means a firewall or Security Group dropped it silently.

Ubuntu's Nginx package installs a systemd unit that is enabled by default, so the service starts automatically on boot with no further action.

### Steps and commands

**1. Install Nginx**

```bash
sudo apt update
sudo apt install nginx -y
```

**2. Verify the service is running and listening**

```bash
# Service state — expect "active (running)"
sudo systemctl status nginx

# Confirm it starts automatically after a reboot
sudo systemctl is-enabled nginx

# Confirm something is actually bound to TCP port 80
sudo ss -tlnp | grep :80

# Prove the server answers locally, before involving the network at all
curl -I http://localhost
```

**3. Allow HTTP in the AWS Security Group**

In the EC2 Console: **Instances → select instance → Security tab → Security groups → Edit inbound rules → Add rule**

| Type | Protocol | Port range | Source |
| --- | --- | --- | --- |
| HTTP | TCP | 80 | `0.0.0.0/0` (Anywhere-IPv4) |

**4. Prove it from the public internet**

```bash
# Ask the instance what AWS believes its public address is
curl -s http://169.254.169.254/latest/meta-data/public-ipv4; echo

# Then open http://<PUBLIC-IP> in a browser on the local machine
```

![The default Nginx welcome page served over the instance's public IP address](images/3.png)

Reaching the "Welcome to nginx!" page from a browser outside AWS proves the complete chain end to end: the process is up, the OS is forwarding the traffic, the Security Group is permitting it, and the public IP routes correctly.

---

## Step 3 — Hardening SSH and Blocking Unauthorized Access

### What this step achieves

This step hardens the SSH service by disabling insecure or unnecessary default settings. By backing up and modifying the SSH configuration, restarting the SSH service, and verifying that my existing SSH access still works, I can confirm that the changes were applied safely. Testing a root login also verifies that direct root access is blocked, reducing the risk of unauthorized administrative access and following basic Linux server security best practices.

### Detailed explanation

Port 22 on a public IP address is scanned continuously by automated bots. Within minutes of an instance going live, its auth log fills with login attempts against `root`, `admin`, `test`, and other common account names. Hardening the SSH daemon removes the attack surface those bots depend on.

The critical operational rule for this step: **never close the existing session until the new configuration has been tested from a second terminal.** A syntax error in `sshd_config` prevents the daemon from restarting; if the only session is already closed at that point, the instance is unreachable and must be terminated and rebuilt. Keeping the original session open provides a working escape hatch, and `sshd -t` validates the file *before* the service is restarted.

Editing the file is done as root because `/etc/ssh/sshd_config` is owned by root and readable only by root — it can contain sensitive directives.

### Steps and commands

**1. Back up the original configuration**

```bash
sudo cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak
ls -l /etc/ssh/sshd_config*
```

**2. Edit the configuration**

```bash
sudo nano /etc/ssh/sshd_config
```

Set the following five directives. Any of them may already exist commented out with a `#` — uncomment and change the value rather than adding a duplicate line, since the **first** matching directive in the file wins.

```conf
# Block direct login as root, even with a valid key
PermitRootLogin no

# Require key-based authentication; passwords are rejected outright
PasswordAuthentication no

# Drop the connection after 3 failed attempts in one session
MaxAuthTries 3

# Give the client 30 seconds to authenticate before disconnecting
LoginGraceTime 30

# Disable graphical display forwarding, unnecessary on a headless server
X11Forwarding no
```

**3. Validate the syntax before restarting anything**

```bash
# Prints nothing at all if the file is valid; prints the offending line if not
sudo sshd -t
```

Do not proceed until this command returns silently.

**4. Apply the configuration and confirm the service is healthy**

```bash
sudo systemctl restart ssh
sudo systemctl status ssh
```

**5. Verify from a second terminal — keep the first one open**

```bash
# This must still succeed
ssh -i ~/Downloads/sysadmin-key.pem ubuntu@<PUBLIC-IP>

# This must now fail with "Permission denied (publickey)"
ssh -i ~/Downloads/sysadmin-key.pem root@<PUBLIC-IP>
```

![Root SSH login rejected with Permission denied (publickey) after hardening](images/4.png)

The rejected root login is the proof that `PermitRootLogin no` took effect. The server drops the attempt at the authentication stage, so no shell is ever allocated for the root account.

**6. Confirm the settings the daemon is actually running with**

```bash
# Prints the daemon's effective configuration, not just the file contents
sudo sshd -T | grep -Ei 'permitrootlogin|passwordauthentication|maxauthtries|logingracetime|x11forwarding'
```

**7. Watch the attempts arriving in the log**

```bash
sudo journalctl -u ssh --no-pager -n 50
sudo grep 'Failed password\|Invalid user' /var/log/auth.log | tail -20
```

### SSH hardening settings explained

The following is five SSH settings that I changed which:

1) **`PermitRootLogin no`** blocks anyone from SSH-ing in as the root user, even with a valid key.

   Root is the one account name guaranteed to exist on every Linux host, which makes it the default target for every automated scanner. Blocking it forces an attacker to guess a valid *username* as well as hold a valid key. Administrative work still happens through `sudo`, which has the added benefit of attributing every privileged command to a named human in the audit log.

2) **`PasswordAuthentication no`** forces key-based authentication only. No one can brute-force a password.

   This eliminates the entire class of password attacks — brute force, dictionary attacks, and credential stuffing from breached password lists. A 256-bit ED25519 key is not guessable by any practical means, whereas a human-chosen password often is.

3) **`MaxAuthTries 3`** disconnects a client after 3 failed login attempts per session.

   Without this cap, a single TCP connection can be reused to try many credentials, which is cheap for the attacker and noisy for the server. Forcing a reconnection after three failures increases the cost per attempt and makes the failures far more visible in the logs.

4) **`LoginGraceTime 30`** gives the client 30 seconds to authenticate before the server drops the connection.

   Unauthenticated connections consume server memory and a slot in the connection table. A long grace period allows an attacker to open many half-finished connections and exhaust those resources — a slow denial-of-service. Thirty seconds is generous for a legitimate client and hostile to that technique.

5) **`X11Forwarding no`** disables graphical display forwarding, which is an unnecessary attack surface on a headless server.

   A server with no graphical environment has no legitimate use for X11 tunnelling. Every feature left enabled is code that could contain a vulnerability, so disabling unused functionality reduces the surface available to exploit.

---

## Step 4 — Configuring UFW Firewall for Defense-in-Depth

### What this step achieves

This step adds a network-level security layer to the server by configuring UFW to deny all incoming traffic by default and allowing only the services that are required, such as SSH and HTTP. Verifying that the firewall is active and that Nginx remains accessible confirms that the security rules are working correctly without disrupting legitimate services. This follows the principle of least privilege, reducing the server's exposed attack surface.

### Detailed explanation

The AWS Security Group already filters traffic — so why add a second firewall? Because the two controls fail independently:

- The Security Group is managed in the AWS Console. Anyone with the right IAM permissions can widen it, possibly by accident, and the change takes effect immediately with no visibility from inside the server.
- UFW is managed on the host itself. It continues to enforce its rules regardless of what happens in the AWS control plane, and it also filters traffic that never crosses the Security Group boundary — for example, traffic from other instances inside the same VPC.

UFW is a friendly front end to `iptables`/`nftables`. The underlying rule syntax is powerful but easy to get wrong; UFW reduces the common cases to a small, readable set of commands while writing correct rules underneath.

`default deny incoming` combined with `default allow outgoing` is the standard server posture: nothing may initiate a connection *to* the server unless a rule explicitly permits it, but the server may still reach out for package updates, DNS, and NTP.

### Steps and commands

**1. Set the default policies**

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
```

**2. Allow SSH — before doing anything else**

```bash
# The OpenSSH application profile covers TCP 22
sudo ufw allow OpenSSH

# Confirm the rule is staged before the firewall is switched on
sudo ufw show added
```

**3. Allow HTTP so Nginx stays reachable**

```bash
sudo ufw allow 80/tcp

# Alternative using Nginx's own application profile:
#   sudo ufw app list
#   sudo ufw allow 'Nginx HTTP'
```

**4. Enable the firewall**

```bash
sudo ufw enable
```

UFW warns that enabling may disrupt existing SSH connections. Because SSH was explicitly allowed in step 2, this is safe — answer `y`.

**5. Verify the active rule set**

```bash
sudo ufw status verbose
```

![UFW active with default deny incoming and explicit allow rules for OpenSSH and port 80](images/5.png)

The output confirms every intended property at once: status **active**, logging **on (low)**, defaults **deny (incoming) / allow (outgoing)**, and exactly four ALLOW IN rules — 22/tcp and 80/tcp, each in its IPv4 and IPv6 form.

**6. Confirm nothing broke**

```bash
# Web server still reachable from the outside
curl -I http://<PUBLIC-IP>

# SSH still works — test from a second terminal before closing the first
ssh -i ~/Downloads/sysadmin-key.pem ubuntu@<PUBLIC-IP>

# Inspect what UFW is blocking
sudo ufw status numbered
sudo grep 'UFW BLOCK' /var/log/ufw.log | tail -20
```

### Why SSH must be allowed before enabling UFW

If I enable UFW without allowing SSH first, then I will permanently lock out. The order of operations here is critical. You must allow SSH traffic before enabling the firewall. If you enable a deny-all firewall without an SSH exception, you permanently lock yourself out of the instance, as a result I will need to terminate this instance in the AWS Console and launch a new one.

**Why the lockout is unrecoverable:** the only administrative path into the instance is SSH itself. Once `ufw enable` applies a deny-all policy, the very next packet from my workstation is dropped by the host kernel — including the packet that would carry the command to undo it. There is no out-of-band console for a standard EC2 Linux instance in the way a physical server has IPMI, so the only remaining options are detaching the root EBS volume and mounting it on a second instance to edit the rules offline, or terminating the instance and starting over.

The safe habit is simple: **allow first, enable second, and verify from a second terminal while the original session is still open.**

---

## Step 5 — Automating System Health Monitoring with a Systemd Timer

### What this step achieves

This step introduces basic server monitoring and automation. By creating a Bash script that reports the system's hostname, CPU load, memory usage, disk usage, and active services, I can quickly assess the server's health and resource utilization. Configuring a systemd timer to run the script automatically every 10 minutes removes the need for manual checks. Verifying the output in the system journal confirms that the monitoring process is running reliably and generating regular system health reports.

### Detailed explanation

A systemd timer is used here rather than cron. Both can run a job on a schedule, but the timer has concrete advantages on a modern Linux system:

| Capability | cron | systemd timer |
| --- | --- | --- |
| Output capture | Emails or discards it | Written to the journal automatically |
| Missed runs while powered off | Silently skipped | `Persistent=true` catches up on boot |
| Status inspection | Read the crontab and guess | `systemctl status` / `systemctl list-timers` |
| Dependency ordering | None | Full systemd dependency graph |
| Resource limits | None | CPU, memory, and I/O limits available |

The design splits into two units. The **service** unit (`health-check.service`) defines *what* to run and is `Type=oneshot`, meaning systemd expects the process to start, do its work, and exit — it is not a long-running daemon. The **timer** unit (`health-check.timer`) defines *when* to run it. Because the script writes to stdout and systemd captures stdout into the journal, no logging code is needed inside the script at all.

`set -euo pipefail` at the top of the script makes it fail loudly rather than silently: exit on any error, treat unset variables as errors, and propagate failures through pipelines.

### Steps and commands

**1. Create the health check script**

```bash
sudo nano /usr/local/bin/health-check.sh
```

```bash
#!/bin/bash
set -euo pipefail

echo "=============================="
echo "SYSTEM HEALTH CHECK"
echo "=============================="

# Identify which server produced this report
echo "Hostname: $(hostname)"
echo "Date: $(date)"
echo "Uptime: $(uptime -p)"

# CPU load over the last 1, 5, and 15 minutes.
# Higher numbers mean the CPU is busier.
echo "--- CPU Load ---"
echo "Load Averages: $(cat /proc/loadavg | awk '{print $1, $2, $3}')"

# Human-readable memory and swap usage
echo "--- Memory Usage ---"
free -h | grep -E 'Mem|Swap'

# How full the root filesystem is
echo "--- Disk Usage ---"
df -h / | awk 'NR==2 {print "Used: " $3 " / " $2 " (" $5 " full)"}'

# Count of active units, so unexpected stops are visible
echo "--- Active Services ---"
echo "Active units: $(systemctl list-units --type=service --state=running --no-legend | wc -l)"

echo "=============================="
```

**2. Make the script executable and test it by hand**

```bash
sudo chmod +x /usr/local/bin/health-check.sh
sudo /usr/local/bin/health-check.sh
```

**3. Create the systemd service unit**

```bash
sudo nano /etc/systemd/system/health-check.service
```

```ini
[Unit]
Description=System Health Check

[Service]
Type=oneshot
ExecStart=/usr/local/bin/health-check.sh
```

**4. Create the systemd timer unit**

```bash
sudo nano /etc/systemd/system/health-check.timer
```

```ini
[Unit]
Description=Run System Health Check every 10 minutes

[Timer]
# First run 1 minute after boot
OnBootSec=1min
# Then every 10 minutes after each completed run
OnUnitActiveSec=10min
Unit=health-check.service
# Catch up on runs missed while the machine was off
Persistent=true

[Install]
WantedBy=timers.target
```

**5. Load, enable, and start the timer**

```bash
# Re-read unit files after creating or editing them
sudo systemctl daemon-reload

# Enable at boot and start immediately
sudo systemctl enable --now health-check.timer

# Confirm the timer is armed and see the next scheduled run
sudo systemctl status health-check.timer
systemctl list-timers --all | grep health-check
```

**6. Trigger one run manually and read the output from the journal**

```bash
# Run the service once, without waiting 10 minutes
sudo systemctl start health-check.service

# Read the captured output
sudo journalctl -u health-check.service --no-pager -n 20

# Follow it live as new runs land
sudo journalctl -u health-check.service -f
```

![Health check output captured in the systemd journal, showing hostname, CPU load, memory, disk, and active service counts](images/1.png)

The journal shows a complete run: the service starting, each line of the report, and `Deactivated successfully` when the oneshot process exits — 0.77 load average, 483 Mi of 911 Mi memory in use, 2.5 G of 6.8 G disk (37% full), and 179 active units.

### Metrics collected and why automation matters

System metrics useful for health check script report which identify which server generated report, check the CPU such as Higher numbers mean the CPU is busier, script reports check CPU, shows human-readable memory and swap usage, reports how full the root filesystem is, and active counts all active services so you can spot unexpected stops. You also need visibility into what is happening on it. Manually SSHing in to check CPU, memory, and disk every time is not sustainable.

**What each metric reveals:**

| Metric | Command | What it tells you |
| --- | --- | --- |
| Hostname | `hostname` | Which server produced the report — essential once more than one host is reporting |
| Uptime | `uptime -p` | An unexpectedly low value means the host rebooted or crashed |
| Load average | `/proc/loadavg` | Sustained load above the vCPU count means processes are queuing for CPU |
| Memory / swap | `free -h` | Active swap usage on a server usually means memory pressure and degraded performance |
| Disk usage | `df -h /` | A full root filesystem breaks logging, package installs, and often the whole system |
| Active services | `systemctl list-units` | A drop in the count means something crashed and did not restart |

**Why automation matters:** manual checks only happen when someone remembers, and problems tend to develop between those moments. A disk fills gradually over days — a report every ten minutes captures that trend and makes the trajectory obvious well before the filesystem is full. Automated collection also produces a historical record in the journal, so after an incident the state of the machine in the minutes leading up to it can be reconstructed instead of guessed at.

---

## Step 6 — Installing Fail2Ban for Automated Intrusion Prevention

### What this step achieves

UFW and SSH hardening are static defences: they enforce the same rules for every packet, from every source, forever. Fail2Ban adds a **dynamic** layer. It reads the authentication logs continuously, recognises the pattern of repeated failed logins from a single IP address, and inserts a temporary firewall rule to ban that address — no human involvement required.

### Detailed explanation

Fail2Ban is built from three concepts:

- **Filters** are regular expressions that recognise a failure line in a log file. The `sshd` filter ships with Fail2Ban and already matches OpenSSH's failure messages.
- **Jails** bind a filter to a log path, a threshold, and an action — "if this filter matches N times within `findtime`, take this action for `bantime`."
- **Actions** are what happens on a match. With the `ufw` banaction, Fail2Ban inserts a UFW deny rule for the offending address and removes it again when the ban expires.

On Ubuntu 24.04, `sshd` logs to the systemd journal rather than to a plain text file, so the jail must be configured with `backend = systemd`. Without it the jail starts but never matches anything.

Configuration is written to `/etc/fail2ban/jail.local`, not `jail.conf`. The `.conf` file is replaced on package upgrade; `.local` overrides it and is preserved.

### Steps and commands

**1. Install Fail2Ban**

```bash
sudo apt update
sudo apt install fail2ban -y
```

**2. Create a local jail configuration**

```bash
sudo nano /etc/fail2ban/jail.local
```

```ini
[DEFAULT]
# Ban a matching address for 1 hour
bantime  = 1h
# Count failures inside a rolling 10 minute window
findtime = 10m
# Ban after 5 failures within findtime
maxretry = 5
# Apply bans through UFW so all rules live in one place
banaction = ufw
# Never ban the loopback interface
ignoreip = 127.0.0.1/8 ::1

[sshd]
enabled  = true
port     = ssh
# Ubuntu 24.04 logs sshd to the journal, not to a file
backend  = systemd
maxretry = 3
bantime  = 2h
```

**3. Start the service and confirm the jail is live**

```bash
sudo systemctl enable --now fail2ban
sudo systemctl status fail2ban

# List active jails
sudo fail2ban-client status

# Detail for the sshd jail: failures seen, addresses currently banned
sudo fail2ban-client status sshd
```

**4. Watch it work, and manage bans manually if needed**

```bash
# Fail2Ban's own log of detections and bans
sudo tail -f /var/log/fail2ban.log

# Bans appear as UFW rules
sudo ufw status numbered

# Unban an address (for example after locking yourself out during testing)
sudo fail2ban-client set sshd unbanip <IP-ADDRESS>

# Ban an address manually
sudo fail2ban-client set sshd banip <IP-ADDRESS>
```

### UFW integration and security auditability

Setting `banaction = ufw` means Fail2Ban does not maintain a separate, invisible set of `iptables` rules. Every ban it issues appears in `sudo ufw status numbered` alongside the rules written by hand in Step 4. That single source of truth matters for two reasons.

**Operationally**, one command shows the complete inbound policy — the static allow rules and every active ban. When a legitimate user reports being unable to connect, `ufw status` immediately reveals whether they were banned for repeated failures, with no need to correlate across separate tools.

**For auditability**, the evidence chain is complete and reconstructable end to end:

1. `journalctl -u ssh` records the individual failed authentication attempts, with timestamps and source addresses.
2. `/var/log/fail2ban.log` records the decision — which address crossed the threshold, when, and for how long it was banned.
3. `ufw status numbered` shows the enforcement currently in effect.
4. `/var/log/ufw.log` records the packets subsequently dropped from that address.

An auditor can follow a single hostile IP address from its first failed login through to the packets being dropped, using standard log locations and no proprietary tooling. Detection, decision, and enforcement are each recorded separately, which is exactly what an incident review needs.

Together with the earlier layers this completes the model: the Security Group and UFW define who *may* connect, SSH hardening defines how they must prove identity, and Fail2Ban removes those who repeatedly fail to.

---

## Reflections and Takeaways

### Tools and concepts learned

In this project, I used key tools including Amazon EC2, SSH, the Nginx web server, the UFW firewall, and Systemd timers alongside Bash scripting.

Through these tools, I learned critical security and sysadmin concepts such as host hardening (securing SSH by changing ports and disabling direct root login), defense-in-depth (combining network Security Groups with host-level firewalls), file permissions (protecting private keys with chmod 400), and automated system monitoring.

### Time and challenges

This project took me approximately 2 hours, The most challenging part was hardening ssh and setup UFW firewall as you will need to be aware what you doing, otherwise your system will fail.

The recurring lesson in both was the value of a verification step that runs *before* the change is committed — `sshd -t` before restarting the daemon, and `ufw show added` before enabling the firewall — combined with keeping a second terminal open as an escape hatch. Both steps are unforgiving of mistakes because both can remove the only means of fixing them.

### Personal reflection

It was a fun project. Will continue do more.

### Possible next steps

- Move SSH to a non-standard port to cut background scan noise
- Add TLS with Let's Encrypt and `certbot`, and redirect port 80 to 443
- Restrict the SSH Security Group rule to a single trusted IP address
- Enable `unattended-upgrades` for automatic security patching
- Ship health check output to CloudWatch Logs instead of only the local journal
- Add alerting when a metric crosses a threshold, rather than only recording it

---

## Repository Contents

```
.
├── README.md
├── images/
│   ├── 1.png    # Health check output in the systemd journal
│   ├── 2.png    # SSH login to the Ubuntu 24.04 EC2 instance
│   ├── 3.png    # Nginx welcome page served over the public IP
│   ├── 4.png    # Root SSH login rejected after hardening
│   └── 5.png    # UFW status showing the active rule set
└── scripts/
    ├── health-check.sh          # System health check script
    ├── health-check.service     # Systemd oneshot service unit
    ├── health-check.timer       # Systemd timer, runs every 10 minutes
    ├── sshd_hardening.conf      # SSH directives applied in Step 3
    ├── jail.local               # Fail2Ban jail configuration
    └── setup.sh                 # Runs Steps 2-6 end to end
```

### Quick reproduction

```bash
git clone https://github.com/Handoyofan/deploy-and-harden-a-linux-server.git
cd deploy-and-harden-a-linux-server

# Copy the scripts to the server, then run the full setup
scp -i ~/Downloads/sysadmin-key.pem -r scripts ubuntu@<PUBLIC-IP>:~/
ssh -i ~/Downloads/sysadmin-key.pem ubuntu@<PUBLIC-IP>
sudo bash ~/scripts/setup.sh
```

> **Note:** `setup.sh` hardens SSH and enables the firewall. Run it only on a disposable test instance, and keep a second SSH session open while it runs.
