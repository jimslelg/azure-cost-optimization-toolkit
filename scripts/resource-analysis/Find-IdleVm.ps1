<#
.SYNOPSIS
    Finds running VMs with sustained low CPU.

.DESCRIPTION
    Lists running VMs via Azure Resource Graph, then checks each VM's average
    'Percentage CPU' over the lookback window through the Azure Monitor
    metrics API. VMs below the threshold are flagged with a per-core savings
    estimate. VMs with no metric data are reported separately (agentless
    platform metrics should always exist for a running VM - no data usually
    means the VM just started).

.PARAMETER CpuThresholdPercent
    Average CPU percentage below which a VM counts as idle.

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
    ./Find-IdleVm.ps1 -CpuThresholdPercent 5 -LookbackDays 14 -Export
#>
[CmdletBinding()]
param(
    [Parameter()][ValidateRange(1, 100)][double]$CpuThresholdPercent = 5,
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/running-vms.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$vms = Invoke-CoResourceGraphQuery @rgParams

Write-CoLog -Message "Checking CPU averages for $(@($vms).Count) running VM(s) over $LookbackDays day(s)."

$errors = 0
$findings = foreach ($vm in $vms) {
    try {
        $avgCpu = Get-CoMetricAverage -ResourceId $vm.id -MetricName 'Percentage CPU' -LookbackDays $LookbackDays
    }
    catch {
        Write-CoLog -Level Warn -Message "Metrics unavailable for $($vm.name): $($_.Exception.Message)"
        $errors++
        continue
    }

    if ($null -ne $avgCpu -and $avgCpu -lt $CpuThresholdPercent) {
        New-CoFinding -Category IdleVm -ResourceId $vm.id -Name $vm.name `
            -ResourceGroup $vm.resourceGroup -SubscriptionId $vm.subscriptionId -Location $vm.location `
            -Reason "Average CPU $avgCpu% over $LookbackDays days (threshold $CpuThresholdPercent%)" `
            -EstimatedMonthlySaving (Get-CoEstimatedMonthlyCost -Kind IdleVm -Sku $vm.vmSize) `
            -RecommendedAction 'Deallocate outside business hours, downsize, or decommission' `
            -Details @{ VmSize = $vm.vmSize; OsType = $vm.osType; AvgCpuPct = $avgCpu }
    }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No idle VMs found.'
    if ($errors -gt 0) { exit 3 } else { exit 5 }
}

$findings

if ($Export) {
    $totalSaving = [math]::Round((@($findings) | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'idle-vms' `
        -Format $Format -Title "Idle VMs (avg CPU < $CpuThresholdPercent% over $LookbackDays d)" `
        -Metrics ([ordered]@{ 'Idle VMs' = @($findings).Count; 'Est. monthly saving' = $totalSaving }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) idle VM(s); $errors metric lookup failure(s)."
if ($errors -gt 0) { exit 3 } else { exit 0 }
