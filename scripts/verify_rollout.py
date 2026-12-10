#!/usr/bin/env python3
"""Promotion gate: ask Datadog whether every host of an environment reports the
expected Agent version.

Usage:
  verify_rollout.py --env dev --version 7.85.2 \
      --inventory ansible/inventories/dev/hosts.ini --k8s-context kind-dd-dev

Needs DD_API_KEY and DD_APP_KEY (and optionally DD_SITE) in the environment.
Exit code 0 = gate passed, 1 = gate failed (timeout), 2 = usage/config error.

How it decides:
  * Expected hosts = every VM in the inventory + every node of the kind cluster.
  * It queries the metric datadog.agent.running{env:<env>} by {host,version}
    over the last few minutes and keeps, per host, the version of the most
    recent data point.
  * The gate passes when every inventory VM reports the expected version and the
    number of hosts on the expected version is >= the expected host count.
  * If the metric carries no "version" tag in your org, it falls back to the
    Hosts API (meta.agent_version).
"""
import argparse
import configparser
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

WINDOW_SECONDS = 300


def api_get(site: str, path: str, params: dict) -> dict:
    url = f"https://api.{site}{path}?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={
        "DD-API-KEY": os.environ["DD_API_KEY"],
        "DD-APPLICATION-KEY": os.environ["DD_APP_KEY"],
        "Accept": "application/json",
    })
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))


def inventory_hosts(path: str) -> list:
    hosts = []
    with open(path, encoding="utf-8") as fh:
        section = None
        for raw in fh:
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            if line.startswith("[") and line.endswith("]"):
                section = line[1:-1]
                continue
            if section and not section.endswith(":vars"):
                hosts.append(line.split()[0])
    return hosts


def k8s_node_count(context: str) -> int:
    if not context:
        return 0
    out = subprocess.run(["kubectl", "--context", context, "get", "nodes", "-o", "name"],
                         capture_output=True, text=True, check=True)
    return len([n for n in out.stdout.splitlines() if n.strip()])


def versions_from_metric(site: str, env: str) -> tuple:
    now = int(time.time())
    data = api_get(site, "/api/v1/query", {
        "from": now - WINDOW_SECONDS, "to": now,
        "query": f"avg:datadog.agent.running{{env:{env}}} by {{host,version}}",
    })
    latest = {}  # host -> (timestamp, version)
    saw_version_tag = False
    for serie in data.get("series", []):
        tags = dict(t.split(":", 1) for t in serie.get("tag_set", []) if ":" in t)
        host, version = tags.get("host"), tags.get("version")
        if version:
            saw_version_tag = True
        points = [p for p in serie.get("pointlist", []) if p and p[1] is not None]
        if not host or not points:
            continue
        ts = points[-1][0]
        if host not in latest or ts > latest[host][0]:
            latest[host] = (ts, version)
    return {h: v for h, (_, v) in latest.items()}, saw_version_tag


def versions_from_hosts_api(site: str, env: str) -> dict:
    data = api_get(site, "/api/v1/hosts", {
        "filter": f"env:{env}", "from": int(time.time()) - WINDOW_SECONDS,
        "include_hosts_metadata": "true", "count": 1000,
    })
    result = {}
    for host in data.get("host_list", []):
        name = host.get("host_name") or host.get("name")
        version = (host.get("meta") or {}).get("agent_version")
        if name:
            result[name] = version
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--env", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--inventory", required=True)
    parser.add_argument("--k8s-context", default="")
    parser.add_argument("--timeout", type=int, default=420)
    parser.add_argument("--interval", type=int, default=15)
    args = parser.parse_args()

    for var in ("DD_API_KEY", "DD_APP_KEY"):
        if not os.environ.get(var):
            print(f"[verify] {var} is not set", file=sys.stderr)
            return 2
    site = os.environ.get("DD_SITE") or "datadoghq.eu"

    vms = inventory_hosts(args.inventory)
    nodes = k8s_node_count(args.k8s_context)
    expected = len(vms) + nodes
    print(f"[verify] env={args.env} expected_version={args.version} "
          f"expected_hosts={expected} ({len(vms)} VMs + {nodes} k8s nodes) site={site}")

    deadline = time.time() + args.timeout
    use_hosts_api = False
    while True:
        try:
            if use_hosts_api:
                seen = versions_from_hosts_api(site, args.env)
            else:
                seen, has_version = versions_from_metric(site, args.env)
                if seen and not has_version:
                    print("[verify] metric has no version tag; switching to the Hosts API")
                    use_hosts_api = True
                    seen = versions_from_hosts_api(site, args.env)
        except (urllib.error.URLError, TimeoutError) as exc:
            print(f"[verify] API error: {exc}; retrying")
            seen = {}

        on_target = sorted(h for h, v in seen.items() if v == args.version)
        missing_vms = sorted(h for h in vms if seen.get(h) != args.version)
        others = sorted(f"{h}={v}" for h, v in seen.items() if v != args.version)
        print(f"[verify] {len(on_target)}/{expected} on {args.version}"
              + (f" | waiting for: {', '.join(missing_vms)}" if missing_vms else "")
              + (f" | other versions: {', '.join(others)}" if others else ""))

        if not missing_vms and len(on_target) >= expected:
            print("[verify] GATE PASSED: Datadog confirms every host runs the expected version")
            return 0
        if time.time() >= deadline:
            print("[verify] GATE FAILED: not every host reported the expected version in time",
                  file=sys.stderr)
            return 1
        time.sleep(args.interval)


if __name__ == "__main__":
    sys.exit(main())
