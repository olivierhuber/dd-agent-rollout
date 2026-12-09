#!/usr/bin/env bash
# Deletes every machine and cluster created by lab-up.sh.
set -euo pipefail
read -r -p "Delete the 6 dd-* OrbStack machines and the 3 dd-* kind clusters? [y/N] " ok
[[ "$ok" == "y" || "$ok" == "Y" ]] || { echo "aborted"; exit 1; }
for env in dev test prod; do
  for suffix in ubu rocky; do orb delete -f "dd-${env}-${suffix}" 2>/dev/null || true; done
  kind delete cluster --name "dd-${env}" || true
done
echo "== lab deleted"
