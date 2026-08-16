<#
.SYNOPSIS
    Finds disk snapshots older than an age threshold.

.DESCRIPTION
    Queries Azure Resource Graph for snapshots older than -AgeDays (default
    90) and estimates monthly cost from snapshot size. Old snapshots usually
    outlive the incident or migration that created them; anything past the
    retention policy should be deleted or moved to an archive strategy.

.PARAMETER AgeDays
    Minimum age in days for a snapshot to be reported.

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-OldSnapshot.ps1 -AgeDays 180 -Export
#>
[CmdletBinding()]
param(
    [Parameter()][ValidateRange(1, 3650)][int]$AgeDays = 90,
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

$query = (Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/old-snapshots.kql') -Raw) `
    -replace '\{\{AgeDays\}\}', $AgeDays
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$snapshots = Invoke-CoResourceGraphQuery @rgParams

$findings = foreach ($snap in $snapshots) {
    $ageActual = [int]((Get-Date).ToUniversalTime() - $snap.timeCreated).TotalDays
    New-CoFinding -Category OldSnapshot -ResourceId $snap.id -Name $snap.name `
        -ResourceGroup $snap.resourceGroup -SubscriptionId $snap.subscriptionId -Location $snap.location `
        -Reason "Snapshot is $ageActual days old (threshold $AgeDays)" `
        -EstimatedMonthlySaving (Get-CoEstimatedMonthlyCost -Kind Snapshot -SizeGB $snap.sizeGb) `
        -RecommendedAction 'Delete if the source disk/image strategy no longer needs it' `
        -Details @{ SizeGB = $snap.sizeGb; AgeDays = $ageActual; Source = $snap.sourceResourceId }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message "No snapshots older than $AgeDays days."
    exit 5
}

$findings

if ($Export) {
    $totalSaving = [math]::Round((@($findings) | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'old-snapshots' `
        -Format $Format -Title "Snapshots Older Than $AgeDays Days" `
        -Metrics ([ordered]@{ 'Snapshots' = @($findings).Count; 'Est. monthly saving' = $totalSaving }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) old snapshot(s)."
exit 0
