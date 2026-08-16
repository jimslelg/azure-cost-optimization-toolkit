# azure-cost-optimization-toolkit

An enterprise FinOps toolkit that identifies Azure resource waste and automates
cost optimization using PowerShell 7, Azure CLI, Azure Resource Graph, Cost
Management, and Azure Automation. Reporting, waste analysis, storage cleanup,
and scheduled remediation - all observe-first, all following the toolkit's
shared exit-code and safety contracts.

> Status: under active development - see [docs/ROADMAP.md](docs/ROADMAP.md).

## Repository layout

```
modules/CostOptKit.Common/   Shared module: logging, auth guard, Resource Graph
                             paging, finding objects, cost estimation, and the
                             CSV / Excel / HTML report framework
scripts/                     Cost reporting, resource analysis, storage optimization
runbooks/                    Self-contained Azure Automation runbooks (observe-first)
azure-cli/                   Bash / az CLI companions
terraform/                   Automation Account, schedules, RBAC
pipelines/ .github/          Azure DevOps pipeline and GitHub Actions CI
tests/                       Pester: conformance suite + unit tests
docs/                        Architecture, FinOps practices, script reference
```

## Conventions

- **Exit codes:** 0 ok, 1 general, 2 auth, 3 partial failures, 4 bad config,
  5 no matches.
- **Safety:** destructive scripts declare `SupportsShouldProcess` (`-WhatIf`
  first, always); runbooks take `-ReportOnly` defaulting to `$true`.
- **Savings figures are estimates** (retail-list defaults, overridable) used to
  rank findings; authoritative spend comes from Cost Management reports.
- Every script passes the auto-discovering conformance suite and the repo-wide
  PSScriptAnalyzer gate - no test registration needed.

## License

MIT - see [LICENSE](LICENSE).
