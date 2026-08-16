<#
.SYNOPSIS
    Builds the monthly FinOps HTML dashboard.

.DESCRIPTION
    One self-contained HTML page per month combining: total spend with
    month-over-month movement, top services, top resource groups, allocation
    by a cost tag (untagged share), and - when a waste-scan CSV from
    Invoke-WasteScan is supplied - the current waste backlog with estimated
    monthly savings. Intended to run on a schedule and be published as a
    pipeline artifact or emailed to stakeholders.

.PARAMETER SubscriptionId
    Subscription to report on. Defaults to the current Az context.

.PARAMETER Month
    Any date inside the month to report on. Defaults to the previous month.

.PARAMETER TagKey
    Allocation tag used for the tag section. Defaults to 'cost-center'.

.PARAMETER WasteReportPath
    Optional path to a findings CSV produced by Invoke-WasteScan.ps1.

.PARAMETER OutputDirectory
    Directory for the dashboard file. Created if missing.

.EXAMPLE
    ./New-FinOpsDashboard.ps1 -TagKey cost-center

.EXAMPLE
    ./New-FinOpsDashboard.ps1 -Month 2026-07-15 -WasteReportPath ./output/waste-scan-latest.csv
#>
[CmdletBinding()]
param(
    [Parameter()][string]$SubscriptionId,
    [Parameter()][datetime]$Month,
    [Parameter()][string]$TagKey = 'cost-center',
    [Parameter()][string]$WasteReportPath,
    [Parameter()][string]$OutputDirectory = './output'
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
if (-not $Month) { $Month = (Get-Date).AddMonths(-1) }
if ($WasteReportPath -and -not (Test-Path $WasteReportPath)) {
    Write-CoLog -Level Error -Message "Waste report not found: $WasteReportPath"
    exit 4
}

$monthStart = Get-Date -Year $Month.Year -Month $Month.Month -Day 1
$monthStart = $monthStart.Date
$monthEnd = $monthStart.AddMonths(1).AddDays(-1)
$prevStart = $monthStart.AddMonths(-1)
$prevEnd = $monthStart.AddDays(-1)
$scope = "/subscriptions/$SubscriptionId"
$monthLabel = $monthStart.ToString('yyyy-MM')

Write-CoLog -Message "Building FinOps dashboard for $monthLabel on subscription $SubscriptionId."

try {
    $byService = Invoke-CoCostQuery -Scope $scope -From $monthStart -To $monthEnd `
        -Grouping @(@{ type = 'Dimension'; name = 'ServiceName' })
    $byRg = Invoke-CoCostQuery -Scope $scope -From $monthStart -To $monthEnd `
        -Grouping @(@{ type = 'Dimension'; name = 'ResourceGroupName' })
    $byTag = Invoke-CoCostQuery -Scope $scope -From $monthStart -To $monthEnd `
        -Grouping @(@{ type = 'TagKey'; name = $TagKey })
    $previous = Invoke-CoCostQuery -Scope $scope -From $prevStart -To $prevEnd
}
catch {
    Write-CoLog -Level Error -Message "Cost query failed: $($_.Exception.Message)"
    exit 1
}

if (-not $byService -or $byService.Count -eq 0) {
    Write-CoLog -Level Warn -Message "No cost data for $monthLabel."
    exit 5
}

$total = [math]::Round(($byService | Measure-Object -Property Cost -Sum).Sum, 2)
$prevTotal = [math]::Round((($previous | Measure-Object -Property Cost -Sum).Sum), 2)
$currency = $byService[0].Currency
$momText = if ($prevTotal -gt 0) {
    $delta = ($total - $prevTotal) / $prevTotal
    ('{0}{1:P1} vs {2}' -f ($(if ($delta -ge 0) { '+' } else { '' })), $delta, $prevStart.ToString('yyyy-MM'))
} else { 'n/a (no prior month data)' }

$serviceRows = $byService | Sort-Object Cost -Descending | Select-Object -First 15 | ForEach-Object {
    [pscustomobject]@{
        Service = $_.ServiceName
        Cost    = [math]::Round($_.Cost, 2)
        Share   = if ($total -gt 0) { '{0:P1}' -f ($_.Cost / $total) } else { 'n/a' }
    }
}

$rgRows = $byRg | Sort-Object Cost -Descending | Select-Object -First 15 | ForEach-Object {
    [pscustomobject]@{
        ResourceGroup = if ([string]::IsNullOrWhiteSpace($_.ResourceGroupName)) { '(subscription-level)' } else { $_.ResourceGroupName }
        Cost          = [math]::Round($_.Cost, 2)
        Share         = if ($total -gt 0) { '{0:P1}' -f ($_.Cost / $total) } else { 'n/a' }
    }
}

$tagRows = $byTag | Group-Object { if ([string]::IsNullOrWhiteSpace($_.TagValue)) { '(untagged)' } else { $_.TagValue } } |
    ForEach-Object {
        $cost = ($_.Group | Measure-Object -Property Cost -Sum).Sum
        [pscustomobject]@{
            TagValue = $_.Name
            Cost     = [math]::Round($cost, 2)
            Share    = if ($total -gt 0) { '{0:P1}' -f ($cost / $total) } else { 'n/a' }
        }
    } | Sort-Object Cost -Descending
$untagged = $tagRows | Where-Object TagValue -eq '(untagged)'
$untaggedPct = if ($total -gt 0 -and $untagged) { '{0:P1}' -f ($untagged.Cost / $total) } else { '0.0%' }

$sections = [System.Collections.Generic.List[object]]::new()
$sections.Add(@{ Heading = 'Top services';        Data = $serviceRows })
$sections.Add(@{ Heading = 'Top resource groups'; Data = $rgRows })
$sections.Add(@{ Heading = "Allocation by tag '$TagKey'"; Data = $tagRows })

$metrics = [ordered]@{
    'Month total'    = ('{0:N2} {1}' -f $total, $currency)
    'Month over month' = $momText
    'Untagged spend' = $untaggedPct
}

if ($WasteReportPath) {
    $waste = @(Import-Csv -Path $WasteReportPath)
    $wasteSavings = [math]::Round(($waste | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    $metrics['Waste findings'] = $waste.Count
    $metrics['Est. monthly savings'] = ('{0:N2} {1}' -f $wasteSavings, $currency)
    $wasteRows = $waste | Sort-Object { [double]$_.EstimatedMonthlySaving } -Descending |
        Select-Object -First 25 Category, Name, ResourceGroup, Reason, EstimatedMonthlySaving
    $sections.Add(@{ Heading = 'Waste backlog (top 25 by estimated saving)'; Data = $wasteRows })
}

$html = New-CoHtmlReport -Title "FinOps Dashboard - $monthLabel" `
    -Subtitle "Subscription $SubscriptionId | actual cost, $($monthStart.ToString('yyyy-MM-dd')) to $($monthEnd.ToString('yyyy-MM-dd'))" `
    -Metrics $metrics -Sections $sections

if (-not (Test-Path $OutputDirectory)) { New-Item -Path $OutputDirectory -ItemType Directory -Force | Out-Null }
$outPath = Join-Path $OutputDirectory "finops-dashboard-$monthLabel.html"
Set-Content -Path $outPath -Value $html -Encoding utf8

Write-CoLog -Message ('Dashboard written to {0} (total {1:N2} {2}, MoM {3}).' -f $outPath, $total, $currency, $momText)
exit 0
