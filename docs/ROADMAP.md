# Roadmap

## v1 (complete)

- CostOptKit.Common shared module: logging, auth guard, Resource Graph
  paging, Cost Management + Monitor metrics REST clients, finding objects,
  overridable savings estimation, CSV/HTML/XLSX export framework
- Cost reporting: subscription / resource group / tag reports, monthly FinOps
  HTML dashboard with MoM and waste backlog
- Nine waste finders + Invoke-WasteScan aggregator + reviewable KQL library
- Storage optimization: boot-diagnostics, stale-blob, empty-table cleanup,
  lifecycle policy deployment
- Azure Automation runbooks (report-only default, tag-gated deletion) with
  Terraform delivery and weekly schedules
- CI on GitHub Actions and Azure DevOps; monthly report pipeline
- Auto-discovering conformance suite + unit tests (82 passing), PSSA gate

## v1.x - hardening

- [ ] Retail Prices API integration: replace static pricing defaults with
      cached live retail rates per region/SKU
- [ ] Findings history: append scan results to a Log Analytics custom table
      so the dashboard can trend waste over time (found vs. remediated)
- [ ] `Find-IdleVm` schedule awareness: skip VMs tagged with auto-shutdown
      schedules before flagging
- [ ] Reserved instance / savings plan coverage report from Cost Management
      reservation APIs
- [ ] Teams/Slack webhook notifier for scan summaries

## v2 - candidates

- [ ] Advisor integration: merge Azure Advisor cost recommendations into the
      finding stream with de-duplication
- [ ] Right-sizing engine: p95-based SKU recommendations for VMs and SQL,
      not just idle detection
- [ ] Auto-shutdown scheduling for dev/test VMs (tag-driven start/stop
      runbooks)
- [ ] Multi-tenant support: Lighthouse-delegated scans across customer
      tenants for MSP scenarios
- [ ] Excel dashboard workbook with pivot-ready sheets when ImportExcel is
      present
