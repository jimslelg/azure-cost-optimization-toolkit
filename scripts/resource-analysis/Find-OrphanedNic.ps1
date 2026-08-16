<#
.SYNOPSIS
    Finds network interfaces attached to nothing.

.DESCRIPTION
    Queries Azure Resource Graph for NICs with no VM, private endpoint, or
    hosted workload. Orphaned NICs are free but block subnet cleanup, hold
    stale private IPs, and mark incomplete decommissions - flagged for
    hygiene rather than direct savings.

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-OrphanedNic.ps1 -Export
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/orphaned-nics.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$nics = Invoke-CoResourceGraphQuery @rgParams

$findings = foreach ($nic in $nics) {
    New-CoFinding -Category OrphanedNic -ResourceId $nic.id -Name $nic.name `
        -ResourceGroup $nic.resourceGroup -SubscriptionId $nic.subscriptionId -Location $nic.location `
        -Reason 'NIC has no VM, private endpoint, or hosted workload' `
        -EstimatedMonthlySaving 0 `
        -RecommendedAction 'Delete to release the private IP and unblock subnet cleanup'
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No orphaned NICs found.'
    exit 5
}

$findings

if ($Export) {
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'orphaned-nics' `
        -Format $Format -Title 'Orphaned Network Interfaces' `
        -Metrics ([ordered]@{ 'NICs' = @($findings).Count }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) orphaned NIC(s)."
exit 0
