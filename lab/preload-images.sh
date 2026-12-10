#!/usr/bin/env bash
# Pulls the Agent and Cluster Agent images for the given versions once on the Mac
# and loads them into every kind cluster, so the live demo does not download
# images over the venue Wi-Fi or a phone hotspot.
# Usage: preload-images.sh <version> [<version> ...]
set -euo pipefail
[[ $# -ge 1 ]] || { echo "usage: $0 <version>..."; exit 2; }
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
archive="$tmpdir/image.tar"
for v in "$@"; do
  for img in "gcr.io/datadoghq/agent:${v}" "gcr.io/datadoghq/cluster-agent:${v}"; do
    echo "== pulling $img"
    docker pull --platform linux/arm64 "$img"
    # Export only the arm64 variant: with Docker's containerd image store,
    # `kind load docker-image` exports the full multi-arch index and the
    # node-side `ctr import --all-platforms` fails on the missing platforms.
    docker save --platform linux/arm64 "$img" -o "$archive"
    for env in dev test prod; do
      echo "   -> kind load into dd-${env}"
      kind load image-archive "$archive" --name "dd-${env}"
    done
  done
done
echo "== images preloaded"
