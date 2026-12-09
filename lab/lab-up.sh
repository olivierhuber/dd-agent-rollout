#!/usr/bin/env bash
# Creates the demo lab on OrbStack. Safe to re-run: existing items are kept.
#   6 Linux machines: dd-<env>-ubu (Ubuntu 24.04) and dd-<env>-rocky (Rocky Linux 9)
#   3 kind clusters:  dd-dev, dd-test, dd-prod (one node each)
set -euo pipefail

ENVS=(dev test prod)

machine_exists() { orb list 2>/dev/null | awk '{print $1}' | grep -qx "$1"; }

for env in "${ENVS[@]}"; do
  for spec in "ubuntu:noble ubu" "rocky:9 rocky"; do
    read -r image suffix <<<"$spec"
    name="dd-${env}-${suffix}"
    if machine_exists "$name"; then
      echo "== machine $name exists"
    else
      echo "== creating machine $name ($image)"
      orb create "$image" "$name"
    fi
  done
done

echo "== bootstrapping machines (python3, curl, gnupg) over OrbStack SSH"
for env in "${ENVS[@]}"; do
  ssh -o StrictHostKeyChecking=no "root@dd-${env}-ubu@orb" \
    'command -v python3 >/dev/null && command -v gpg >/dev/null || (apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3 curl gnupg ca-certificates)'
  ssh -o StrictHostKeyChecking=no "root@dd-${env}-rocky@orb" \
    'command -v python3 >/dev/null || dnf install -y -q python3; command -v curl >/dev/null || dnf install -y -q curl'
done

for env in "${ENVS[@]}"; do
  if kind get clusters 2>/dev/null | grep -qx "dd-${env}"; then
    echo "== kind cluster dd-${env} exists"
  else
    echo "== creating kind cluster dd-${env}"
    kind create cluster --name "dd-${env}" --wait 120s
  fi
done

echo "== lab is up"
orb list
kind get clusters
