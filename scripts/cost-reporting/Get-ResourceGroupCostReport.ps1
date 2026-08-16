<#
.SYNOPSIS
    Cost report broken down by resource group.

.DESCRIPTION
    Queries Azure Cost Management for actual costs over a date range (default:
    the last full calendar month) grouped by resource group - the fastest way
    to see which team or workload owns the bill. Exports CSV/HTML/XLSX via the
    toolkit report framework.

.PARAMETER SubscriptionId
    Subscription to report on. Defaults to the current Az context.

.PARAMETER From
    Start date (inclusive). Defaults to the first day of the previous month.

.PARAMETER To
    End date (inclusive). Defaults to the last day of the previous month.

.PARAMETER Top
    Keep only the N most expensive resource groups (0 = all).

.PARAMETER OutputDirectory
    Directory for report files. Created if missing.

.PARAMETER Format
    Any of Csv, Html, Xlsx.

.EXAMPLE
    ./Get-ResourceGroupCostReport.ps1 -Top 20 -Format Html
#>
[CmdletBinding()]
param(
    [Parameter()][string]$SubscriptionId,
    [Parameter()][datetime]$From,
    [Parameter()][datetime]$To,
    [Parameter()][ValidateRange(0, 1000)][int]$Top = 0,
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

try {
    $rows = Invoke-CoCostQuery -Scope "/subscriptions/$SubscriptionId" -From $From -To $To `
        -Grouping @(@{ type = 'Dimension'; name = 'ResourceGroupName' })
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
        ResourceGroup = if ([string]::IsNullOrWhiteSpace($_.ResourceGroupName)) { '(subscription-level)' } else { $_.ResourceGroupName }
        Cost          = [math]::Round($_.Cost, 2)
        Currency      = $_.Currency
        ShareOfTotal  = if ($total -gt 0) { '{0:P1}' -f ($_.Cost / $total) } else { 'n/a' }
    }
}
if ($Top -gt 0) { $report = $report | Select-Object -First $Top }

$metrics = [ordered]@{
    'Total'           = ('{0:N2} {1}' -f $total, $currency)
    'Resource groups' = $rows.Count
    'Most expensive'  = $report[0].ResourceGroup
    'Period'          = '{0:yyyy-MM-dd} to {1:yyyy-MM-dd}' -f $From, $To
}

Export-CoReport -Data $report -OutputDirectory $OutputDirectory -BaseName 'resource-group-cost-report' `
    -Format $Format -Title "Cost by Resource Group ($SubscriptionId)" -Metrics $metrics | Out-Null

Write-CoLog -Message ("Total spend {0:N2} {1} across {2} resource groups." -f $total, $currency, $rows.Count)
exit 0
