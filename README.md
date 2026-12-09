# Northwind demo: Datadog Agent rollout, POC to Production

One Git repo, one pipeline, three environments, any stack.

A single change to `config/agent.yml` (Agent version + tags) goes through:

1. **Quality gate** on a GitHub-hosted runner: yamllint, ansible-lint, `helm template` + kubeconform, `terraform validate`.
2. **Dev**: Ansible deploys the Agent to 2 VMs (Ubuntu 24.04, Rocky Linux 9) and Helm deploys it to a kind cluster; `scripts/verify_rollout.py` asks the Datadog API whether every host reports the expected version.
3. **Test**: same, after a required reviewer approves the `test` environment.
4. **Prod**: same, after approval, in waves of 1 host, then 25%, then 100%, stopping at the first failure.

## Layout

| Path | What it is |
| --- | --- |
| `config/agent.yml` | The only file you change for a rollout (version, extra tags) |
| `ansible/` | Playbook, per-env inventories, shared vars (`datadog.dd.agent` role) |
| `helm/` | Common and per-env values for the `datadog/datadog` chart |
| `scripts/render_k8s_values.py` | Turns `config/agent.yml` into Helm values (same version on every stack) |
| `scripts/verify_rollout.py` | Promotion gate against the Datadog API |
| `terraform/datadog/` | Monitors and coverage dashboard, as code |
| `lab/` | OrbStack + kind lab helpers (create, preload, block/unblock, reset) |
| `.github/workflows/rollout.yml` | The pipeline |
| `Makefile` | Entry point for the pipeline and for running everything by hand |

## Quick start (macOS, Apple silicon, OrbStack)

```bash
cp .env.example .env    # fill DD_API_KEY, DD_APP_KEY, DD_SITE
set -a; source .env; set +a
make check-tools venv lab-up
make dd-config
for e in dev test prod; do make deploy ENV=$e && make verify ENV=$e; done
```

`make help` lists every target. The step-by-step guide (setup, demo preparation and the live run) is in the companion doc.

## Notes

- Secrets are never in the repo: the Makefile reads them from the environment; GitHub Actions passes repository secrets.
- `make block` simulates a firewall blocking the Datadog package repositories on one prod host (`/etc/hosts` entry), used to show the pipeline stopping a wave.
- Windows is shown in code only: `ansible/group_vars/windows.yml.example`.
