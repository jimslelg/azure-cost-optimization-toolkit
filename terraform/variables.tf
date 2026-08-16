variable "resource_group_name" {
  description = "Resource group for the FinOps automation resources."
  type        = string
  default     = "rg-costopt-automation"
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "canadacentral"
}

variable "automation_account_name" {
  description = "Name of the Automation Account."
  type        = string
  default     = "aa-costopt"
}

variable "schedule_timezone" {
  description = "IANA timezone for schedules."
  type        = string
  default     = "America/Toronto"
}

variable "snapshot_age_days" {
  description = "Snapshot age threshold passed to the runbooks."
  type        = number
  default     = 90
}

variable "enable_destructive_cleanup" {
  description = <<-EOT
    Grants the Automation identity Contributor so Invoke-ScheduledCleanup can
    delete approved resources when run manually with ReportOnly:$false.
    Keep false until the report-only output has been reviewed for a few cycles.
  EOT
  type        = bool
  default     = false
}

variable "tags" {
  description = "Extra tags merged onto every resource."
  type        = map(string)
  default     = {}
}
