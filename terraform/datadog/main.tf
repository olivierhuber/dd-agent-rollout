terraform {
  required_version = ">= 1.5"
  required_providers {
    datadog = {
      source  = "DataDog/datadog"
      version = "~> 3.0"
    }
  }
}

provider "datadog" {
  api_key = var.dd_api_key
  app_key = var.dd_app_key
  api_url = "https://api.${var.dd_site}/"
}

locals {
  envs = toset(["dev", "test", "prod"])
  tag_list = [
    "project:northwind-agent-rollout",
    "managed_by:terraform",
  ]
}

# One "Agent not reporting" monitor per environment.
resource "datadog_monitor" "agent_down" {
  for_each = local.envs

  name    = "[Northwind demo] Datadog Agent not reporting on {{host.name}} (${each.key})"
  type    = "service check"
  query   = "\"datadog.agent.up\".over(\"env:${each.key}\").by(\"host\").last(2).count_by_status()"
  message = <<-EOT
    The Datadog Agent on {{host.name}} in ${each.key} stopped reporting.
    Check the rollout pipeline run and the host's network path to Datadog.
  EOT

  monitor_thresholds {
    critical = 1
    ok       = 1
  }
  notify_no_data    = true
  no_data_timeframe = 10
  renotify_interval = 0
  tags              = concat(local.tag_list, ["env:${each.key}"])
}

# Fires when more than one Agent version runs in production for 5 minutes:
# the signature of a rollout wave that stopped half-way.
resource "datadog_monitor" "prod_version_drift" {
  name    = "[Northwind demo] Agent version drift in prod"
  type    = "query alert"
  query   = "max(last_5m):count_nonzero(avg:datadog.agent.running{env:prod} by {version}) > 1"
  message = <<-EOT
    More than one Datadog Agent version is running in prod.
    A rollout wave is incomplete: check the pipeline, then fix forward or revert.
  EOT

  monitor_thresholds {
    critical = 1
  }
  require_full_window = false
  tags                = concat(local.tag_list, ["env:prod"])
}

resource "datadog_dashboard_json" "coverage" {
  dashboard = jsonencode({
    title       = "[Northwind demo] Agent rollout coverage"
    description = "Hosts reporting per environment and Agent version. Expected version: ${var.expected_version}. Managed by Terraform."
    layout_type = "ordered"
    template_variables = [
      { name = "env", prefix = "env", available_values = ["dev", "test", "prod"], default = "*" }
    ]
    widgets = [
      {
        definition = {
          type  = "toplist"
          title = "Agents per environment and version"
          requests = [
            { q = "sum:datadog.agent.running{$env} by {env,version}" }
          ]
        }
      },
      {
        definition = {
          type  = "timeseries"
          title = "Agents reporting, by version"
          requests = [
            { q = "sum:datadog.agent.running{$env} by {version}", display_type = "bars" }
          ]
        }
      },
      {
        definition = {
          type  = "toplist"
          title = "Hosts and their Agent version"
          requests = [
            { q = "avg:datadog.agent.running{$env} by {host,version}" }
          ]
        }
      }
    ]
  })
}
