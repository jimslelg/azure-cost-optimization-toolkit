# azure-cost-optimization-toolkit

An enterprise FinOps toolkit that finds Azure resource waste, reports where
the money goes, and automates cleanup with human-gated guardrails. PowerShell
7 + Azure CLI + Azure Resource Graph + Cost Management, delivered through
Azure Automation and CI on both GitHub Actions and Azure DevOps.

## What it does

- **Cost reporting** - subscription, resource-group, and tag-allocation
  reports from Cost Management actuals, plus a monthly one-page HTML FinOps
  dashboard (totals, month-over-month, untagged spend, waste backlog).
- **Waste analysis** - nine finders (idle VMs, unattached disks, old
  snapshots, unused public IPs, empty storage accounts, orphaned NICs, idle
  load balancers, empty App Service plans, idle SQL databases) that emit one
  standard finding shape with ranked savings estimates, aggregated by
  `Invoke-WasteScan` into a combined CSV + HTML report.
- **Storage optimization** - boot-diagnostics cleanup, age-based blob
  cleanup, empty-table cleanup, and blob lifecycle policy deployment (the
  durable fix).
- **Automation** - Azure Automation runbooks on weekly schedules (Terraform
  delivered): scans are read-only; cleanup is report-only by default and only
  ever deletes resources a human tagged `costopt-approved-delete = true`.

## Quick start

```powershell
Connect-AzAccount

# What is the subscription spending?
./scripts/cost-reporting/Get-SubscriptionCostReport.ps1 -Format Csv, Html

# What is it wasting?
./scripts/resource-analysis/Invoke-WasteScan.ps1

# Monthly stakeholder page (feeds on the scan output)
./scripts/cost-reporting/New-FinOpsDashboard.ps1 -WasteReportPath ./output/waste-scan-latest.csv

# Clean something up - dry run first, always
./scripts/storage-optimization/Remove-StaleBlob.ps1 -ResourceGroupName rg-ci `
    -StorageAccountName stci01 -ContainerName artifacts -AgeDays 90 -WhatIf
```

Requires PowerShell 7, Az.Accounts, Az.ResourceGraph (Az.Storage for the two
blob scripts; ImportExcel optionally enables `-Format Xlsx`).

## Repository layout

```
modules/CostOptKit.Common/   Shared services + report framework (unit-tested without Az)
scripts/cost-reporting/      Cost reports + FinOps dashboard
scripts/resource-analysis/   Nine finders + Invoke-WasteScan
scripts/storage-optimization/  Cleanup scripts (all -WhatIf capable) + lifecycle policy
queries/resource-graph/      The KQL behind the finders, reviewable on its own
policies/                    Lifecycle policy JSON
runbooks/                    Self-contained Azure Automation runbooks
terraform/                   Automation Account, schedules, gated RBAC
azure-cli/                   Bash companions (orphan sweep, budget alerts)
pipelines/ .github/          Azure DevOps + GitHub Actions CI, monthly report pipeline
tests/                       Auto-discovering conformance suite + unit tests
docs/                        Architecture, FinOps practices, script reference, roadmap
```

## Safety model

Three layers before anything is deleted: `-WhatIf`/`-Confirm` on every
destructive script, `-ReportOnly` defaulting to true on runbooks (schedules
only ever run report-only), and an explicit per-resource approval tag for
destructive runbook runs - with the deletion RBAC itself gated off in
Terraform until enabled. Savings figures are conservative retail-list
estimates for ranking, never billing truth.

## Documentation

| Doc | Contents |
|---|---|
| [Architecture](docs/architecture.md) | Component diagram, data contracts, safety model, dependency policy |
| [FinOps practices](docs/finops-practices.md) | Inform / Optimize / Operate mapping, WAF alignment |
| [Script reference](docs/script-reference.md) | Every script, its purpose and key parameters |
| [Roadmap](docs/ROADMAP.md) | v1 scope, hardening, v2 candidates |

## License

MIT - see [LICENSE](LICENSE).
