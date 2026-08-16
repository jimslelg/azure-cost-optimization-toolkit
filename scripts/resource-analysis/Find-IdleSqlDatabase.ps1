<#
.SYNOPSIS
    Finds SQL databases with sustained near-zero CPU.

.DESCRIPTION
    Lists user databases via Azure Resource Graph, then checks each database's
    average cpu_percent over the lookback window. Databases below the
    threshold are candidates for scaling down a tier, moving to serverless
    (auto-pause), or decommissioning. Savings are not estimated - SQL pricing
    varies too much by tier to guess responsibly; the finding carries the SKU
    so reviewers can price the change.

.PARAMETER CpuThresholdPercent
    Average CPU percentage below which a database counts as idle.

.PARAMETER LookbackDays
    Metric window in days.

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-IdleSqlDatabase.ps1 -CpuThresholdPercent 2 -LookbackDays 14 -Export
#>
[CmdletBinding()]
param(
    [Parameter()][ValidateRange(0.1, 100)][double]$CpuThresholdPercent = 2,
    [Parameter()][ValidateRange(1, 90)][int]$LookbackDays = 14,
    [Parameter()][string[]]$SubscriptionId,
    [Parameter()][switch]$Export,
    [Parameter()][string]$OutputDirectory = './output',
    [Parameter()][ValidateSet('Csv', 'Html', 'Xlsx')][string[]]$Format = @('Csv', 'Html')
)

Import-Module (Join-Path $PSScriptRoot '../../modules/CostOptKit.Common') -Force

try {
    Assert-CoAzContext | Out-Null
}
catch {
    Write-CoLog -Level Error -Message $_.Exception.Message
    exit 2
}

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/sql-databases.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$databases = Invoke-CoResourceGraphQuery @rgParams

Write-CoLog -Message "Checking CPU averages for $(@($databases).Count) SQL database(s) over $LookbackDays day(s)."

$errors = 0
$findings = foreach ($db in $databases) {
    try {
        $avgCpu = Get-CoMetricAverage -ResourceId $db.id -MetricName 'cpu_percent' -LookbackDays $LookbackDays
    }
    catch {
        Write-CoLog -Level Warn -Message "Metrics unavailable for $($db.name): $($_.Exception.Message)"
        $errors++
        continue
    }

    if ($null -ne $avgCpu -and $avgCpu -lt $CpuThresholdPercent) {
        New-CoFinding -Category IdleSqlDatabase -ResourceId $db.id -Name $db.name `
            -ResourceGroup $db.resourceGroup -SubscriptionId $db.subscriptionId -Location $db.location `
            -Reason "Average CPU $avgCpu% over $LookbackDays days (threshold $CpuThresholdPercent%)" `
            -EstimatedMonthlySaving 0 `
            -RecommendedAction 'Scale down a tier, switch to serverless auto-pause, or decommission' `
            -Details @{ Sku = $db.skuName; Tier = $db.tier; AvgCpuPct = $avgCpu }
    }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No idle SQL databases found.'
    if ($errors -gt 0) { exit 3 } else { exit 5 }
}

$findings

if ($Export) {
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'idle-sql-databases' `
        -Format $Format -Title "Idle SQL Databases (avg CPU < $CpuThresholdPercent% over $LookbackDays d)" `
        -Metrics ([ordered]@{ 'Databases' = @($findings).Count }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) idle SQL database(s); $errors metric lookup failure(s)."
if ($errors -gt 0) { exit 3 } else { exit 0 }
