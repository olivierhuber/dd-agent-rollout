output "dashboard_url" {
  description = "Open this in the browser before the demo."
  value       = "https://app.${var.dd_site}${datadog_dashboard_json.coverage.url}"
}

output "monitor_ids" {
  value = merge(
    { for k, m in datadog_monitor.agent_down : "agent_down_${k}" => m.id },
    { prod_version_drift = datadog_monitor.prod_version_drift.id }
  )
}
