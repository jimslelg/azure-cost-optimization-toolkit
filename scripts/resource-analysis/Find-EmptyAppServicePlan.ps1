<#
.SYNOPSIS
    Finds App Service plans hosting zero sites.

.DESCRIPTION
    Queries Azure Resource Graph for serverfarms with numberOfSites == 0.
    An empty plan bills its full tier rate around the clock; they are usually
    left behind when the last app is deleted or moved.

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-EmptyAppServicePlan.ps1 -Export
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/empty-app-service-plans.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$plans = Invoke-CoResourceGraphQuery @rgParams

$findings = foreach ($plan in $plans) {
    # Free/consumption tiers cost nothing while empty - skip them
    if ($plan.tier -in @('Free', 'Dynamic')) { continue }
    New-CoFinding -Category EmptyAppServicePlan -ResourceId $plan.id -Name $plan.name `
        -ResourceGroup $plan.resourceGroup -SubscriptionId $plan.subscriptionId -Location $plan.location `
        -Reason "App Service plan ($($plan.skuName)) hosts zero sites" `
        -EstimatedMonthlySaving (Get-CoEstimatedMonthlyCost -Kind AppServicePlan -Sku $plan.skuName) `
        -RecommendedAction 'Delete the plan, or consolidate future apps onto an existing plan' `
        -Details @{ Sku = $plan.skuName; Tier = $plan.tier }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No billable empty App Service plans found.'
    exit 5
}

$findings

if ($Export) {
    $totalSaving = [math]::Round((@($findings) | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'empty-app-service-plans' `
        -Format $Format -Title 'Empty App Service Plans' `
        -Metrics ([ordered]@{ 'Plans' = @($findings).Count; 'Est. monthly saving' = $totalSaving }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) empty App Service plan(s)."
exit 0
