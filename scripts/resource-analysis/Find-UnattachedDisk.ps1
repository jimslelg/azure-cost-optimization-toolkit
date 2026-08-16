<#
.SYNOPSIS
    Finds managed disks not attached to any VM.

.DESCRIPTION
    Queries Azure Resource Graph for disks in the Unattached state, estimates
    the monthly cost of each from its SKU and size, and emits standard finding
    objects. Unattached disks are the most common Azure waste: they survive VM
    deletion by default and bill until removed.

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-UnattachedDisk.ps1 -Export

.EXAMPLE
    $findings = ./Find-UnattachedDisk.ps1 -SubscriptionId $sub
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/unattached-disks.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$disks = Invoke-CoResourceGraphQuery @rgParams

$findings = foreach ($disk in $disks) {
    $saving = Get-CoEstimatedMonthlyCost -Kind ManagedDisk -Sku $disk.skuName -SizeGB $disk.sizeGb
    New-CoFinding -Category UnattachedDisk -ResourceId $disk.id -Name $disk.name `
        -ResourceGroup $disk.resourceGroup -SubscriptionId $disk.subscriptionId -Location $disk.location `
        -Reason "Disk state is Unattached (created $($disk.timeCreated.ToString('yyyy-MM-dd')))" `
        -EstimatedMonthlySaving $saving `
        -RecommendedAction 'Snapshot if the data matters, then delete the disk' `
        -Details @{ Sku = $disk.skuName; SizeGB = $disk.sizeGb }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No unattached disks found.'
    exit 5
}

$findings

if ($Export) {
    $totalSaving = [math]::Round((@($findings) | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'unattached-disks' `
        -Format $Format -Title 'Unattached Managed Disks' `
        -Metrics ([ordered]@{ 'Disks' = @($findings).Count; 'Est. monthly saving' = $totalSaving }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) unattached disk(s)."
exit 0
