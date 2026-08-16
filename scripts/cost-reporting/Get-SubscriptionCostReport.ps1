<#
.SYNOPSIS
    Subscription cost report broken down by service.

.DESCRIPTION
    Queries Azure Cost Management for actual costs over a date range (default:
    the last full calendar month), groups spend by service, computes each
    service's share of the total, and exports CSV/HTML/XLSX via the toolkit
    report framework.

.PARAMETER SubscriptionId
    Subscription to report on. Defaults to the current Az context.

.PARAMETER From
    Start date (inclusive). Defaults to the first day of the previous month.

.PARAMETER To
    End date (inclusive). Defaults to the last day of the previous month.

.PARAMETER OutputDirectory
    Directory for report files. Created if missing.

.PARAMETER Format
    Any of Csv, Html, Xlsx. Xlsx requires the ImportExcel module.

.EXAMPLE
    ./Get-SubscriptionCostReport.ps1 -Format Csv, Html

.EXAMPLE
    ./Get-SubscriptionCostReport.ps1 -SubscriptionId $sub -From 2026-07-01 -To 2026-07-31
#>
[CmdletBinding()]
param(
    [Parameter()][string]$SubscriptionId,
    [Parameter()][datetime]$From,
    [Parameter()][datetime]$To,
    [Parameter()][string]$OutputDirectory = './output',
    [Parameter()][ValidateSet('Csv', 'Html', 'Xlsx')][string[]]$Format = @('Csv', 'Html')
)

Import-Module (Join-Path $PSScriptRoot '../../modules/CostOptKit.Common') -Force

try {
    $context = Assert-CoAzContext
}
catch {
    Write-CoLog -Level Error -Message $_.Exception.Message
    exit 2
}

if (-not $SubscriptionId) { $SubscriptionId = $context.Subscription.Id }
if (-not $From) { $From = (Get-Date -Day 1).Date.AddMonths(-1) }
if (-not $To) { $To = (Get-Date -Day 1).Date.AddDays(-1) }
if ($From -gt $To) {
    Write-CoLog -Level Error -Message "-From ($From) must not be after -To ($To)."
    exit 4
}

Write-CoLog -Message "Querying costs for subscription $SubscriptionId from $($From.ToString('yyyy-MM-dd')) to $($To.ToString('yyyy-MM-dd'))."

try {
    $rows = Invoke-CoCostQuery -Scope "/subscriptions/$SubscriptionId" -From $From -To $To `
        -Grouping @(@{ type = 'Dimension'; name = 'ServiceName' })
}
catch {
    Write-CoLog -Level Error -Message "Cost query failed: $($_.Exception.Message)"
    exit 1
}

if (-not $rows -or $rows.Count -eq 0) {
    Write-CoLog -Level Warn -Message 'No cost rows returned for the period.'
    exit 5
}

$total = [math]::Round(($rows | Measure-Object -Property Cost -Sum).Sum, 2)
$currency = $rows[0].Currency

$report = $rows | Sort-Object Cost -Descending | ForEach-Object {
    [pscustomobject]@{
        Service      = $_.ServiceName
        Cost         = [math]::Round($_.Cost, 2)
        Currency     = $_.Currency
        ShareOfTotal = if ($total -gt 0) { '{0:P1}' -f ($_.Cost / $total) } else { 'n/a' }
    }
}

$metrics = [ordered]@{
    'Total'       = ('{0:N2} {1}' -f $total, $currency)
    'Services'    = $report.Count
    'Top service' = $report[0].Service
    'Period'      = '{0:yyyy-MM-dd} to {1:yyyy-MM-dd}' -f $From, $To
}

Export-CoReport -Data $report -OutputDirectory $OutputDirectory -BaseName 'subscription-cost-report' `
    -Format $Format -Title "Subscription Cost by Service ($SubscriptionId)" -Metrics $metrics | Out-Null

Write-CoLog -Message ("Total spend {0:N2} {1} across {2} services." -f $total, $currency, $report.Count)
exit 0
