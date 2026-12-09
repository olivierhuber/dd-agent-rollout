#!/usr/bin/env python3
"""Render the Helm values that come from config/agent.yml for one environment.

Usage: render_k8s_values.py <env> [--config config/agent.yml] [--site datadoghq.eu]

Prints YAML on stdout. Keeps the Agent version and tags in one place so that
VMs (Ansible) and Kubernetes (Helm) can never drift apart.
"""
import argparse
import json
import os
import sys

import yaml


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("env", choices=["dev", "test", "prod"])
    parser.add_argument("--config", default="config/agent.yml")
    parser.add_argument("--site", default=os.environ.get("DD_SITE") or "datadoghq.eu")
    args = parser.parse_args()

    with open(args.config, encoding="utf-8") as fh:
        cfg = yaml.safe_load(fh) or {}

    version = str(cfg.get("rollout_agent_version", "")).strip()
    if not version:
        print("rollout_agent_version is missing from " + args.config, file=sys.stderr)
        return 1
    tags = [f"env:{args.env}", "team:platform", "managed_by:helm"] + list(cfg.get("rollout_extra_tags") or [])

    values = {
        "datadog": {"site": args.site, "tags": tags},
        "agents": {"image": {"tag": version}},
        "clusterAgent": {"image": {"tag": version}},
    }
    # JSON is valid YAML and avoids any quoting surprises with version strings.
    json.dump(values, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
