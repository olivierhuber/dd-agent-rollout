#!/usr/bin/env bash
# Rewrites config/agent.yml.
# Usage: set-version.sh <version> reset|demo
#   reset: version, no extra tags (demo starting state)
#   demo:  version + "owner:northwind-platform" tag (the live change)
set -euo pipefail
version="${1:?version}"; mode="${2:?reset|demo}"
file="$(dirname "$0")/../config/agent.yml"
if [[ "$mode" == "demo" ]]; then tags='["owner:northwind-platform"]'; else tags='[]'; fi
sed -i.bak -E "s/^rollout_agent_version:.*/rollout_agent_version: \"${version}\"/; s/^rollout_extra_tags:.*/rollout_extra_tags: ${tags}/" "$file"
rm -f "${file}.bak"
grep -E '^(rollout_agent_version|rollout_extra_tags):' "$file"
