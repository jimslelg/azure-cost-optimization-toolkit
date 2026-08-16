# FinOps Practices

How this toolkit maps to the FinOps Framework phases and Azure
Well-Architected cost-optimization guidance.

## Inform (see the spend)

- `Get-SubscriptionCostReport` / `Get-ResourceGroupCostReport` answer "what
  are we spending and where" from Cost Management actuals - never from
  estimates.
- `Get-TagCostReport` measures **allocation coverage**: the `(untagged)`
  bucket is spend nobody owns. Driving that percentage down is a first-class
  FinOps KPI; a monthly target (e.g. under 5%) belongs in team goals.
- `New-FinOpsDashboard` is the monthly stakeholder artifact: totals,
  month-over-month movement, allocation, and the waste backlog in one page.
- `create-budget.sh` sets the guardrail: 80%/100% actual and 110% forecast
  alerts. Budgets do not cap spend - they buy reaction time.

## Optimize (find and rank the waste)

- The nine finders cover the highest-yield idle/orphan classes. Every finding
  carries an **estimated** monthly saving from deliberately conservative
  retail-list defaults (`pricing-defaults.psd1`, overridable) - good enough
  to rank the backlog, never presented as billing truth.
- Rank by `EstimatedMonthlySaving`, act top-down: one 1 TB premium disk beats
  fifty empty NICs.
- Storage has a structural fix: `Set-LifecyclePolicy` (tier at 30/90 days,
  delete at 365) prevents the backlog the cleanup scripts would otherwise
  keep re-mowing.

## Operate (make it a loop, not a project)

- Azure Automation runs the scan weekly and the cleanup runbook in
  report-only mode on the same cadence; the monthly pipeline publishes the
  dashboard.
- Deletion is human-gated by design: review the report, tag the resource
  `costopt-approved-delete = true`, and only then does a manual
  `ReportOnly:$false` run remove it. Automation proposes; people dispose.
- Treat recurring findings as process bugs: unattached disks every week means
  VM deletion runbooks/IaC should delete disks too; fix the source, not just
  the symptom.

## Well-Architected alignment

| WAF cost principle | Toolkit implementation |
|---|---|
| Develop cost-model / visibility | Cost reports, tag allocation, dashboard |
| Set budgets and alerts | create-budget.sh |
| Eliminate waste | Finders + guarded cleanup + lifecycle policies |
| Right-size | Idle VM / SQL findings carry SKU + utilization for the resize decision |
| Monitor continuously | Weekly Automation schedules, monthly report pipeline |
