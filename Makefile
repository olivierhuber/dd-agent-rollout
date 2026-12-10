# Northwind demo: Datadog Agent rollout across Dev, Test and Prod.
# The GitHub workflow calls these targets, and they are also the offline
# fallback: "make deploy ENV=dev" does exactly what the pipeline does.
#
# Required in the environment for deploy/verify/dd-config:
#   DD_API_KEY, DD_APP_KEY, DD_SITE (default datadoghq.eu)

SHELL := /bin/bash
.DEFAULT_GOAL := help

ENV ?= dev
ENVS := dev test prod
DD_SITE ?= datadoghq.eu
export DD_SITE

# Demo versions: the lab starts on START, the live demo rolls out TARGET.
DEMO_START_VERSION  ?= 7.84.2
DEMO_TARGET_VERSION ?= 7.85.2
# Host whose network is "blocked" during the prod failure demo.
FAIL_HOST ?= dd-prod-rocky

VENV := .venv
PY := $(VENV)/bin/python
# macOS ships Python 3.9, too old for ansible-core: prefer Homebrew's Python.
PYTHON ?= $(shell command -v python3.12 || command -v python3.13 || command -v python3)
export ANSIBLE_CONFIG := $(CURDIR)/ansible/ansible.cfg
export ANSIBLE_COLLECTIONS_PATH := $(CURDIR)/.collections
export PATH := $(CURDIR)/$(VENV)/bin:$(HOME)/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:$(PATH)
# Ansible forks crash on macOS without this (Objective-C fork safety).
export OBJC_DISABLE_INITIALIZE_FORK_SAFETY := YES

AGENT_VERSION = $(shell sed -nE 's/^rollout_agent_version:[[:space:]]*"?([0-9][0-9.]*)"?.*/\1/p' config/agent.yml)
HELM_CHART_VERSION ?=
HELM_VERSION_FLAG = $(if $(HELM_CHART_VERSION),--version $(HELM_CHART_VERSION),)
KCTX = kind-dd-$(ENV)

ifeq ($(ENV),prod)
  SERIAL_VARS = {"rollout_serial":[1,"25%","100%"],"rollout_max_fail_percentage":0}
else
  SERIAL_VARS = {"rollout_serial":["100%"],"rollout_max_fail_percentage":0}
endif

.PHONY: help
help: ## List targets
	@grep -hE '^[a-zA-Z0-9_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  %-20s %s\n",$$1,$$2}'

# ---------------------------------------------------------------- tooling
.PHONY: venv
venv: $(VENV)/.ready .collections/.ready ## Python venv + Ansible collection (idempotent)

$(VENV)/.ready: requirements.txt
	$(PYTHON) -m venv $(VENV)
	$(VENV)/bin/pip install --quiet --upgrade pip
	$(VENV)/bin/pip install --quiet -r requirements.txt
	touch $@

.collections/.ready: ansible/requirements.yml $(VENV)/.ready
	$(VENV)/bin/ansible-galaxy collection install -r ansible/requirements.yml -p .collections
	touch $@

.PHONY: check-tools
check-tools: ## Check every CLI the lab needs is installed
	@for t in orb docker kind kubectl helm terraform jq gh kubeconform python3; do \
	  command -v $$t >/dev/null && printf "  ok   %s\n" $$t || { printf "  MISSING %s\n" $$t; missing=1; }; \
	done; test -z "$$missing"

.PHONY: check-env
check-env:
	@test -n "$$DD_API_KEY" || { echo "DD_API_KEY is not set"; exit 1; }
	@test -n "$$DD_APP_KEY" || { echo "DD_APP_KEY is not set"; exit 1; }
	@echo "DD_SITE=$(DD_SITE)"

# ---------------------------------------------------------------- lab
.PHONY: lab-up
lab-up: ## Create the 6 OrbStack machines and 3 kind clusters (idempotent)
	./lab/lab-up.sh

.PHONY: lab-down
lab-down: ## Delete the machines and clusters (asks for confirmation)
	./lab/lab-down.sh

.PHONY: lab-status
lab-status: ## Show machines, clusters and SSH reachability
	@orb list
	@kind get clusters
	@for e in $(ENVS); do for h in dd-$$e-ubu dd-$$e-rocky; do \
	  printf "  %-14s " $$h; ssh -o ConnectTimeout=5 root@$$h@orb 'hostname >/dev/null && echo ssh-ok' 2>/dev/null || echo UNREACHABLE; \
	done; done

.PHONY: preload-images
preload-images: ## Pull both Agent versions once and load them into every kind cluster
	./lab/preload-images.sh $(DEMO_START_VERSION) $(DEMO_TARGET_VERSION)

.PHONY: precache-packages
precache-packages: ## Download the target Agent package on every VM except FAIL_HOST
	./lab/precache-packages.sh $(DEMO_TARGET_VERSION) $(FAIL_HOST)

# ---------------------------------------------------------------- deploy
.PHONY: deploy
deploy: deploy-vms deploy-k8s ## Deploy the Agent to VMs then Kubernetes for ENV

.PHONY: deploy-vms
deploy-vms: venv check-env ## Ansible: deploy the Agent to the VMs of ENV
	@echo "==> [$(ENV)] VMs: Agent $(AGENT_VERSION), serial $(SERIAL_VARS)"
	$(VENV)/bin/ansible-playbook -i ansible/inventories/$(ENV)/hosts.ini ansible/site.yml -e '$(SERIAL_VARS)'

.PHONY: deploy-k8s
deploy-k8s: venv check-env ## Helm: deploy the Agent DaemonSet + Cluster Agent to kind-dd-ENV
	@echo "==> [$(ENV)] Kubernetes: Agent $(AGENT_VERSION) on $(KCTX)"
	@mkdir -p .build
	$(PY) scripts/render_k8s_values.py $(ENV) > .build/values-$(ENV).generated.yaml
	kubectl --context $(KCTX) create namespace datadog --dry-run=client -o yaml | kubectl --context $(KCTX) apply -f -
	kubectl --context $(KCTX) -n datadog create secret generic datadog-secret \
	  --from-literal api-key="$$DD_API_KEY" --dry-run=client -o yaml | kubectl --context $(KCTX) apply -f -
	helm repo add datadog https://helm.datadoghq.com --force-update >/dev/null
	helm upgrade --install datadog datadog/datadog $(HELM_VERSION_FLAG) \
	  --kube-context $(KCTX) -n datadog \
	  -f helm/values-common.yaml -f helm/values-$(ENV).yaml -f .build/values-$(ENV).generated.yaml \
	  --wait --timeout 6m

.PHONY: verify
verify: venv check-env ## Gate: Datadog API confirms every host of ENV runs the pinned version
	$(PY) scripts/verify_rollout.py --env $(ENV) --version $(AGENT_VERSION) \
	  --inventory ansible/inventories/$(ENV)/hosts.ini --k8s-context $(KCTX)

.PHONY: rollback-k8s
rollback-k8s: ## Emergency: helm rollback to the previous release in ENV
	helm rollback datadog --kube-context $(KCTX) -n datadog --wait

# ---------------------------------------------------------------- Datadog config as code
.PHONY: dd-config
dd-config: check-env ## Terraform: monitors + coverage dashboard in Datadog
	terraform -chdir=terraform/datadog init -input=false
	TF_VAR_dd_api_key="$$DD_API_KEY" TF_VAR_dd_app_key="$$DD_APP_KEY" TF_VAR_dd_site="$(DD_SITE)" \
	  TF_VAR_expected_version="$(AGENT_VERSION)" \
	  terraform -chdir=terraform/datadog apply -input=false -auto-approve

.PHONY: dd-config-destroy
dd-config-destroy: check-env ## Terraform: delete the demo monitors and dashboard
	TF_VAR_dd_api_key="$$DD_API_KEY" TF_VAR_dd_app_key="$$DD_APP_KEY" TF_VAR_dd_site="$(DD_SITE)" \
	  terraform -chdir=terraform/datadog destroy -input=false -auto-approve

# ---------------------------------------------------------------- demo helpers
.PHONY: block
block: ## Simulate a firewall blocking the Datadog package repos on FAIL_HOST
	./lab/netblock.sh block $(FAIL_HOST)

.PHONY: unblock
unblock: ## Remove the simulated block on FAIL_HOST (the "network team opened the flow")
	./lab/netblock.sh unblock $(FAIL_HOST)

.PHONY: demo-reset
demo-reset: ## Put every env back on DEMO_START_VERSION (no tag), unblocked
	./lab/netblock.sh unblock $(FAIL_HOST)
	./lab/set-version.sh $(DEMO_START_VERSION) reset
	@for e in $(ENVS); do $(MAKE) --no-print-directory deploy ENV=$$e || exit 1; done
	@echo "Lab is on $(DEMO_START_VERSION). Commit+push config/agent.yml if git shows a change."

.PHONY: demo-change
demo-change: ## Apply the demo change locally: TARGET version + owner tag
	./lab/set-version.sh $(DEMO_TARGET_VERSION) demo
	@git --no-pager diff -- config/agent.yml || true

# ---------------------------------------------------------------- quality gate
.PHONY: lint
lint: venv ## Same checks as the PR quality gate
	$(VENV)/bin/yamllint -s .
	cd ansible && ../$(VENV)/bin/ansible-lint site.yml
	@mkdir -p .build
	@for e in $(ENVS); do \
	  $(PY) scripts/render_k8s_values.py $$e > .build/values-$$e.generated.yaml && \
	  helm repo add datadog https://helm.datadoghq.com --force-update >/dev/null && \
	  helm template datadog datadog/datadog $(HELM_VERSION_FLAG) -n datadog \
	    -f helm/values-common.yaml -f helm/values-$$e.yaml -f .build/values-$$e.generated.yaml \
	  | kubeconform -strict -ignore-missing-schemas -summary || exit 1; done
	terraform -chdir=terraform/datadog init -backend=false -input=false >/dev/null
	terraform -chdir=terraform/datadog validate
	$(PY) -m py_compile scripts/*.py
