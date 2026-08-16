<#
.SYNOPSIS
    Finds load balancers with no backend pools or no rules.

.DESCRIPTION
    Queries Azure Resource Graph for load balancers whose backend address
    pools or load-balancing rules are empty - a Standard LB in that state
    bills its hourly rate while balancing nothing.

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-IdleLoadBalancer.ps1 -Export
#>
[CmdletBinding()]
param(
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/idle-load-balancers.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$lbs = Invoke-CoResourceGraphQuery @rgParams

$findings = foreach ($lb in $lbs) {
    $saving = if ($lb.skuName -eq 'Standard') { Get-CoEstimatedMonthlyCost -Kind LoadBalancer } else { 0 }
    New-CoFinding -Category IdleLoadBalancer -ResourceId $lb.id -Name $lb.name `
        -ResourceGroup $lb.resourceGroup -SubscriptionId $lb.subscriptionId -Location $lb.location `
        -Reason "Load balancer has $($lb.backendPools) backend pool(s) and $($lb.rules) rule(s)" `
        -EstimatedMonthlySaving $saving `
        -RecommendedAction 'Delete, or wire up backends if a deployment is incomplete' `
        -Details @{ Sku = $lb.skuName; BackendPools = $lb.backendPools; Rules = $lb.rules }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No idle load balancers found.'
    exit 5
}

$findings

if ($Export) {
    $totalSaving = [math]::Round((@($findings) | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'idle-load-balancers' `
        -Format $Format -Title 'Idle Load Balancers' `
        -Metrics ([ordered]@{ 'Load balancers' = @($findings).Count; 'Est. monthly saving' = $totalSaving }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) idle load balancer(s)."
exit 0
