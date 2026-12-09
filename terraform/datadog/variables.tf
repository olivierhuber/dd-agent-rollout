variable "dd_api_key" {
  description = "Datadog API key (passed by the Makefile from DD_API_KEY)."
  type        = string
  sensitive   = true
}

variable "dd_app_key" {
  description = "Datadog application key (passed by the Makefile from DD_APP_KEY)."
  type        = string
  sensitive   = true
}

variable "dd_site" {
  description = "Datadog site of your org, for example datadoghq.eu or datadoghq.com."
  type        = string
  default     = "datadoghq.eu"
}

variable "expected_version" {
  description = "Agent version shown in the dashboard description."
  type        = string
  default     = ""
}
