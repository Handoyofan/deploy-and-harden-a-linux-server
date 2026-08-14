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
