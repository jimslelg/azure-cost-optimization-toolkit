locals {
  common_tags = merge(var.tags, {
    project    = "azure-cost-optimization-toolkit"
    managed_by = "terraform"
  })
}

data "azurerm_client_config" "current" {}

resource "azurerm_resource_group" "finops" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.common_tags
}

resource "azurerm_automation_account" "finops" {
  name                = var.automation_account_name
  location            = azurerm_resource_group.finops.location
  resource_group_name = azurerm_resource_group.finops.name
  sku_name            = "Basic"

  identity {
    type = "SystemAssigned"
  }

  tags = local.common_tags
}

# ---------------------------------------------------------------------------
# Runbooks - published from the repository files, so the reviewed source is
# exactly what runs in Automation.
# ---------------------------------------------------------------------------

resource "azurerm_automation_runbook" "waste_scan" {
  name                    = "Invoke-ScheduledWasteScan"
  location                = azurerm_resource_group.finops.location
  resource_group_name     = azurerm_resource_group.finops.name
  automation_account_name = azurerm_automation_account.finops.name

  runbook_type = "PowerShell72"
  log_verbose  = false
  log_progress = false
  description  = "Weekly Resource Graph waste scan (read-only)."
  content      = file("${path.module}/../runbooks/Invoke-ScheduledWasteScan.ps1")

  tags = local.common_tags
}

resource "azurerm_automation_runbook" "cleanup" {
  name                    = "Invoke-ScheduledCleanup"
  location                = azurerm_resource_group.finops.location
  resource_group_name     = azurerm_resource_group.finops.name
  automation_account_name = azurerm_automation_account.finops.name

  runbook_type = "PowerShell72"
  log_verbose  = false
  log_progress = false
  description  = "Guarded cleanup: report-only by default, deletes only resources tagged costopt-approved-delete=true."
  content      = file("${path.module}/../runbooks/Invoke-ScheduledCleanup.ps1")

  tags = local.common_tags
}

# ---------------------------------------------------------------------------
# Schedules - weekly scan, weekly cleanup in report-only mode. Destructive
# mode is a manual run with ReportOnly:$false, never a schedule.
# ---------------------------------------------------------------------------

resource "azurerm_automation_schedule" "weekly" {
  name                    = "weekly-monday-0600"
  resource_group_name     = azurerm_resource_group.finops.name
  automation_account_name = azurerm_automation_account.finops.name
  frequency               = "Week"
  interval                = 1
  week_days               = ["Monday"]
  timezone                = var.schedule_timezone
  description             = "Weekly FinOps cadence."

  lifecycle {
    # start_time defaults to shortly after creation; don't churn it each plan
    ignore_changes = [start_time]
  }
}

resource "azurerm_automation_job_schedule" "waste_scan_weekly" {
  resource_group_name     = azurerm_resource_group.finops.name
  automation_account_name = azurerm_automation_account.finops.name
  runbook_name            = azurerm_automation_runbook.waste_scan.name
  schedule_name           = azurerm_automation_schedule.weekly.name

  parameters = {
    snapshotagedays = tostring(var.snapshot_age_days)
  }
}

resource "azurerm_automation_job_schedule" "cleanup_weekly_reportonly" {
  resource_group_name     = azurerm_resource_group.finops.name
  automation_account_name = azurerm_automation_account.finops.name
  runbook_name            = azurerm_automation_runbook.cleanup.name
  schedule_name           = azurerm_automation_schedule.weekly.name

  parameters = {
    reportonly      = "true"
    snapshotagedays = tostring(var.snapshot_age_days)
  }
}

# ---------------------------------------------------------------------------
# RBAC for the managed identity: Reader is enough for scanning; the cleanup
# runbook needs Contributor only when destructive runs are enabled.
# ---------------------------------------------------------------------------

resource "azurerm_role_assignment" "reader" {
  scope                = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"
  role_definition_name = "Reader"
  principal_id         = azurerm_automation_account.finops.identity[0].principal_id
}

resource "azurerm_role_assignment" "cleanup_contributor" {
  count = var.enable_destructive_cleanup ? 1 : 0

  scope                = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"
  role_definition_name = "Contributor"
  principal_id         = azurerm_automation_account.finops.identity[0].principal_id
}
