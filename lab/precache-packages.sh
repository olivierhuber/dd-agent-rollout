#!/usr/bin/env bash
# Downloads (does not install) the target Agent package on every VM except the
# failure-demo host, so the live upgrade takes seconds instead of minutes.
# The failure host is skipped on purpose: it must need the network to upgrade.
# Usage: precache-packages.sh <version> <host-to-skip>
set -euo pipefail
version="${1:?version}"; skip="${2:-}"
for env in dev test prod; do
  for suffix in ubu rocky; do
    host="dd-${env}-${suffix}"
    [[ "$host" == "$skip" ]] && { echo "== $host skipped (failure demo host)"; continue; }
    echo "== $host: downloading datadog-agent ${version}"
    if [[ "$suffix" == "ubu" ]]; then
      ssh "root@${host}@orb" "apt-get update -qq && apt-get install -y -qq --download-only --allow-downgrades 'datadog-agent=1:${version}-1'"
    else
      ssh "root@${host}@orb" "dnf install -y -q --downloadonly 'datadog-agent-${version}-1' || dnf install -y -q --downloadonly 'datadog-agent-1:${version}-1'"
    fi
  done
done
echo "== packages cached"
