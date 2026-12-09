#!/usr/bin/env bash
# Simulates a firewall that blocks the Datadog package repositories on one host,
# by pointing them to 127.0.0.1 in /etc/hosts. The running Agent keeps sending
# data (intake endpoints are not blocked); only installs and upgrades fail.
# Usage: netblock.sh block|unblock|status <host>
set -euo pipefail
action="${1:?block|unblock|status}"; host="${2:?host}"
marker="# dd-demo-netblock"
domains="apt.datadoghq.com yum.datadoghq.com keys.datadoghq.com install.datadoghq.com"
case "$action" in
  block)
    ssh "root@${host}@orb" "grep -q '$marker' /etc/hosts || echo '127.0.0.1 $domains $marker' >> /etc/hosts"
    echo "== $host: Datadog package repos BLOCKED" ;;
  unblock)
    ssh "root@${host}@orb" "sed -i '/$marker/d' /etc/hosts"
    echo "== $host: Datadog package repos reachable" ;;
  status)
    ssh "root@${host}@orb" "grep -q '$marker' /etc/hosts && echo BLOCKED || echo open" ;;
  *) echo "unknown action $action"; exit 2 ;;
esac
