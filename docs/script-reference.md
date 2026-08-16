# Script Reference

Every script supports `-Verbose`, common parameters, and the toolkit exit-code
contract (0 ok, 1 general, 2 auth, 3 partial, 4 bad config, 5 no matches).
Finders emit finding objects to the pipeline; add `-Export` for CSV/HTML files.

## Cost reporting (`scripts/cost-reporting/`)

| Script | Purpose | Key parameters |
|---|---|---|
| `Get-SubscriptionCostReport` | Spend by service | `-From/-To` (default: last full month), `-Format` |
| `Get-ResourceGroupCostReport` | Spend by resource group | `-Top`, `-From/-To` |
| `Get-TagCostReport` | Allocation by tag + untagged % | `-TagKey` (required) |
| `New-FinOpsDashboard` | Monthly HTML dashboard | `-Month`, `-TagKey`, `-WasteReportPath` |

## Resource analysis (`scripts/resource-analysis/`)

| Script | Detects | Savings basis |
|---|---|---|
| `Find-IdleVm` | Running VMs, avg CPU < 5% / 14 d | per-core heuristic by size |
| `Find-UnattachedDisk` | Disks in Unattached state | SKU x size |
| `Find-OldSnapshot` | Snapshots older than `-AgeDays` (90) | size |
| `Find-UnusedPublicIp` | IPs with no association | flat monthly |
| `Find-EmptyStorageAccount` | UsedCapacity ~0, older than 30 d | base overhead |
| `Find-OrphanedNic` | NICs attached to nothing | hygiene (0) |
| `Find-IdleLoadBalancer` | No backend pools or rules | Standard LB rate |
| `Find-EmptyAppServicePlan` | Plans with zero sites | tier map |
| `Find-IdleSqlDatabase` | avg cpu_percent < 2% / 14 d | unpriced (SKU in finding) |
| `Invoke-WasteScan` | Runs all of the above | combined CSV + HTML |

## Storage optimization (`scripts/storage-optimization/`) - all `-WhatIf` capable

| Script | Action |
|---|---|
| `Clear-BootDiagnostics` | Removes bootdiagnostics containers of deleted VMs |
| `Remove-StaleBlob` | Age-based blob deletion with prefix + `-MaxBlobs` cap |
| `Clear-EmptyStorageTable` | Deletes zero-row tables (data-plane REST, Entra token) |
| `Set-LifecyclePolicy` | Applies `policies/blob-lifecycle-default.json` |

## Runbooks (`runbooks/`) - deploy via `terraform/`

| Runbook | Behaviour |
|---|---|
| `Invoke-ScheduledWasteScan` | Weekly read-only scan, findings to job output |
| `Invoke-ScheduledCleanup` | Report-only by default; deletes only `costopt-approved-delete=true` resources on manual `ReportOnly:$false` runs |

## Azure CLI (`azure-cli/`)

| Script | Purpose |
|---|---|
| `list-orphaned-resources.sh` | Bash sweep: disks, IPs, NICs |
| `create-budget.sh` | Monthly budget with 80/100/110% alerts |
