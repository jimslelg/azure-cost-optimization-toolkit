# Architecture

## How the pieces fit

```mermaid
flowchart LR
    subgraph Shared
        MOD[CostOptKit.Common<br/>logging, auth, Graph paging,<br/>findings, pricing, exports]
        Q[queries/resource-graph/<br/>reviewable KQL]
        P[policies/<br/>lifecycle JSON]
    end

    subgraph Analysis
        FIND[9 Find-* scripts]
        SCAN[Invoke-WasteScan]
    end

    subgraph Reporting
        COST[3 cost reports]
        DASH[New-FinOpsDashboard]
    end

    subgraph Remediation
        CLEAN[storage-optimization<br/>ShouldProcess scripts]
        RB[Automation runbooks<br/>ReportOnly-first]
    end

    Q --> FIND
    MOD --> FIND & COST & DASH & CLEAN & SCAN
    FIND --> SCAN
    SCAN -->|waste-scan-latest.csv| DASH
    SCAN -->|review + approval tag| RB
    P --> CLEAN
```

## The data contracts

Two artifacts glue the toolkit together:

1. **The finding object** (`New-CoFinding`): every finder emits the same
   shape - Category, resource identity, Reason, EstimatedMonthlySaving,
   RecommendedAction, Details. That is why nine finders aggregate into one
   scan, one CSV, one dashboard section without adapters.
2. **`waste-scan-latest.csv`**: the stable hand-off file written by
   Invoke-WasteScan and consumed by New-FinOpsDashboard and human reviewers.
   The cleanup runbook does NOT read this file - it re-queries live state,
   because a CSV can be stale by deletion time.

## Safety model

Remediation is three doors deep:

| Layer | Guard |
|---|---|
| Ad-hoc scripts | `SupportsShouldProcess`, `ConfirmImpact = High` - `-WhatIf` costs nothing |
| Runbooks | `-ReportOnly` defaults `$true`; the schedule only ever runs report-only |
| Destructive runbook runs | Only deletes resources a human tagged `costopt-approved-delete = true` after reviewing a report; RBAC for deletion (`Contributor`) is gated behind `enable_destructive_cleanup` in Terraform, default off |

## Dependency policy

- `CostOptKit.Common` declares **no** RequiredModules: CI imports it and runs
  the full unit suite with no Az installed (Az calls are guarded and mocked).
- Cost Management and Azure Monitor are consumed via REST through
  `Invoke-AzRestMethod` - no Az.CostManagement or Az.Monitor dependency.
- Excel export needs ImportExcel; when absent the framework warns and ships
  CSV/HTML. Az.Storage is only required by the two blob-touching scripts.
- Runbooks are self-contained single files (Automation deploys them as-is)
  and duplicate the price constants deliberately - a module dependency in
  Automation costs more ops than the duplication.

## Exit-code contract

`0` success | `1` general error | `2` auth | `3` partial failures |
`4` bad configuration | `5` no matches. Aggregators treat 0/3/5 as
continue-worthy; pipelines treat 3 as warning-level.
