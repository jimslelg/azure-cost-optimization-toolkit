<#
.SYNOPSIS
    Cost report broken down by a tag key, surfacing untagged spend.

.DESCRIPTION
    Queries Azure Cost Management grouped by a tag key (cost-center, owner,
    project, ...). Spend with no value for the tag is bucketed as '(untagged)'
    and reported as a percentage - the core FinOps allocation metric: untagged
    spend is unaccountable spend.

.PARAMETER TagKey
    The tag key to group costs by (e.g. 'cost-center').

.PARAMETER SubscriptionId
    Subscription to report on. Defaults to the current Az context.

.PARAMETER From
    Start date (inclusive). Defaults to the first day of the previous month.

.PARAMETER To
    End date (inclusive). Defaults to the last day of the previous month.

.PARAMETER OutputDirectory
    Directory for report files. Created if missing.

.PARAMETER Format
    Any of Csv, Html, Xlsx.

.EXAMPLE
    ./Get-TagCostReport.ps1 -TagKey cost-center -Format Csv, Html
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$TagKey,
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

try {
    $rows = Invoke-CoCostQuery -Scope "/subscriptions/$SubscriptionId" -From $From -To $To `
        -Grouping @(@{ type = 'TagKey'; name = $TagKey })
}
catch {
    Write-CoLog -Level Error -Message "Cost query failed: $($_.Exception.Message)"
    exit 1
}

if (-not $rows -or $rows.Count -eq 0) {
    Write-CoLog -Level Warn -Message 'No cost rows returned for the period.'
    exit 5
}

# Tag grouping returns TagKey/TagValue columns; empty value = untagged spend.
$total = [math]::Round(($rows | Measure-Object -Property Cost -Sum).Sum, 2)
$currency = $rows[0].Currency

$byValue = $rows | Group-Object { if ([string]::IsNullOrWhiteSpace($_.TagValue)) { '(untagged)' } else { $_.TagValue } } |
    ForEach-Object {
        $cost = ($_.Group | Measure-Object -Property Cost -Sum).Sum
        [pscustomobject]@{
            TagValue     = $_.Name
            Cost         = [math]::Round($cost, 2)
            Currency     = $currency
            ShareOfTotal = if ($total -gt 0) { '{0:P1}' -f ($cost / $total) } else { 'n/a' }
        }
    } | Sort-Object Cost -Descending

$untagged = $byValue | Where-Object TagValue -eq '(untagged)'
$untaggedPct = if ($total -gt 0 -and $untagged) { '{0:P1}' -f ($untagged.Cost / $total) } else { '0.0%' }

$metrics = [ordered]@{
    'Total'          = ('{0:N2} {1}' -f $total, $currency)
    'Tag'            = $TagKey
    'Distinct values' = ($byValue | Where-Object TagValue -ne '(untagged)').Count
    'Untagged spend' = $untaggedPct
    'Period'         = '{0:yyyy-MM-dd} to {1:yyyy-MM-dd}' -f $From, $To
}

Export-CoReport -Data $byValue -OutputDirectory $OutputDirectory -BaseName "tag-cost-report-$TagKey" `
    -Format $Format -Title "Cost by Tag '$TagKey' ($SubscriptionId)" -Metrics $metrics | Out-Null

Write-CoLog -Message ("Total {0:N2} {1}; untagged share {2}." -f $total, $currency, $untaggedPct)
exit 0
