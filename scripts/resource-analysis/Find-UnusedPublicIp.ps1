<#
.SYNOPSIS
    Finds public IP addresses associated with nothing.

.DESCRIPTION
    Queries Azure Resource Graph for public IPs that have no IP configuration
    and no NAT gateway association. Standard-SKU IPs bill whether or not they
    are attached; unused ones are pure waste and a governance smell (they
    often mark deleted workloads).

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-UnusedPublicIp.ps1 -Export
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/unused-public-ips.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$ips = Invoke-CoResourceGraphQuery @rgParams

$findings = foreach ($ip in $ips) {
    New-CoFinding -Category UnusedPublicIp -ResourceId $ip.id -Name $ip.name `
        -ResourceGroup $ip.resourceGroup -SubscriptionId $ip.subscriptionId -Location $ip.location `
        -Reason 'Public IP has no IP configuration or NAT gateway association' `
        -EstimatedMonthlySaving (Get-CoEstimatedMonthlyCost -Kind PublicIp) `
        -RecommendedAction 'Delete, or document why it is reserved (DNS, allow-lists)' `
        -Details @{ Sku = $ip.skuName; Allocation = $ip.allocationMethod }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No unused public IPs found.'
    exit 5
}

$findings

if ($Export) {
    $totalSaving = [math]::Round((@($findings) | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'unused-public-ips' `
        -Format $Format -Title 'Unused Public IP Addresses' `
        -Metrics ([ordered]@{ 'Public IPs' = @($findings).Count; 'Est. monthly saving' = $totalSaving }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) unused public IP(s)."
exit 0
