output "automation_account_id" {
  description = "Resource ID of the Automation Account."
  value       = azurerm_automation_account.finops.id
}

output "automation_identity_principal_id" {
  description = "Managed identity principal - useful for extra scoped role assignments."
  value       = azurerm_automation_account.finops.identity[0].principal_id
}

output "runbook_names" {
  description = "Published runbooks."
  value       = [azurerm_automation_runbook.waste_scan.name, azurerm_automation_runbook.cleanup.name]
}
