<#
.SYNOPSIS
    Azure Automation runbook: scheduled waste scan across the subscription.

.DESCRIPTION
    Self-contained (no toolkit module - runbooks deploy as single files) scan
    for the Resource Graph detectable waste classes: unattached disks, old
    snapshots, unused public IPs, orphaned NICs, idle load balancers, and
    empty App Service plans. Authenticates with the Automation Account's
    system-assigned managed identity and writes a findings table plus a
    savings summary to the job output stream. Requires the Az.Accounts and
    Az.ResourceGraph modules in the Automation Account.

    This runbook only reads; the -ReportOnly parameter is part of the
    toolkit's runbook contract and is accepted (and ignored) here.

.PARAMETER ReportOnly
    Accepted for the runbook contract; this runbook never modifies resources.

.PARAMETER SnapshotAgeDays
    Snapshots older than this are reported.

.EXAMPLE
    Invoke-ScheduledWasteScan -SnapshotAgeDays 90

.NOTES
    Errors throw (Automation marks the job Failed) rather than using exit codes.
#>
[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'ReportOnly',
    Justification = 'Required by the toolkit runbook contract; this runbook is inherently read-only.')]
param(
    [Parameter()][bool]$ReportOnly = $true,
    [Parameter()][ValidateRange(1, 3650)][int]$SnapshotAgeDays = 90
)

$ErrorActionPreference = 'Stop'

# Conservative retail-list estimates for prioritization (kept in sync with
# modules/CostOptKit.Common/data/pricing-defaults.psd1)
$diskPerGb = @{ 'Standard_LRS' = 0.05; 'StandardSSD_LRS' = 0.075; 'Premium_LRS' = 0.135; 'UltraSSD_LRS' = 0.16 }
$snapshotPerGb = 0.05
$publicIpMonthly = 3.65
$loadBalancerMonthly = 18.25
$planMonthlyByTier = @{ 'B' = 13.0; 'S' = 73.0; 'P' = 124.0; 'I' = 300.0 }

Write-Output "Connecting with managed identity..."
Connect-AzAccount -Identity | Out-Null

$queries = [ordered]@{
    UnattachedDisk = @"
Resources
| where type =~ 'microsoft.compute/disks'
| where properties.diskState =~ 'Unattached' and isempty(managedBy)
| project id, name, resourceGroup, skuName = tostring(sku.name), sizeGb = toint(properties.diskSizeGB)
"@
    OldSnapshot = @"
Resources
| where type =~ 'microsoft.compute/snapshots'
| where todatetime(properties.timeCreated) < ago(${SnapshotAgeDays}d)
| project id, name, resourceGroup, sizeGb = toint(properties.diskSizeGB)
"@
    UnusedPublicIp = @"
Resources
| where type =~ 'microsoft.network/publicipaddresses'
| where isnull(properties.ipConfiguration) and isnull(properties.natGateway)
| project id, name, resourceGroup
"@
    OrphanedNic = @"
Resources
| where type =~ 'microsoft.network/networkinterfaces'
| where isnull(properties.virtualMachine) and isnull(properties.privateEndpoint)
| project id, name, resourceGroup
"@
    IdleLoadBalancer = @"
Resources
| where type =~ 'microsoft.network/loadbalancers'
| where array_length(properties.backendAddressPools) == 0 or array_length(properties.loadBalancingRules) == 0
| project id, name, resourceGroup, skuName = tostring(sku.name)
"@
    EmptyAppServicePlan = @"
Resources
| where type =~ 'microsoft.web/serverfarms'
| where toint(properties.numberOfSites) == 0 and tostring(sku.tier) !in ('Free', 'Dynamic')
| project id, name, resourceGroup, skuName = tostring(sku.name)
"@
}

function Search-AllPages {
    param([string]$Query)
    $all = @()
    $skipToken = $null
    do {
        $page = if ($skipToken) { Search-AzGraph -Query $Query -First 1000 -SkipToken $skipToken }
                else { Search-AzGraph -Query $Query -First 1000 }
        $all += @($page)
        $skipToken = @($page.SkipToken | Where-Object { $_ } | Select-Object -Unique) | Select-Object -First 1
    } while ($skipToken)
    return $all
}

$findings = @()
foreach ($category in $queries.Keys) {
    $rows = Search-AllPages -Query $queries[$category]
    foreach ($row in $rows) {
        $saving = switch ($category) {
            'UnattachedDisk' {
                $rate = $diskPerGb[$row.skuName]; if (-not $rate) { $rate = 0.075 }
                [math]::Round($row.sizeGb * $rate, 2)
            }
            'OldSnapshot'         { [math]::Round($row.sizeGb * $snapshotPerGb, 2) }
            'UnusedPublicIp'      { $publicIpMonthly }
            'IdleLoadBalancer'    { if ($row.skuName -eq 'Standard') { $loadBalancerMonthly } else { 0 } }
            'EmptyAppServicePlan' {
                $rate = $planMonthlyByTier[$row.skuName.Substring(0, 1).ToUpper()]
                if (-not $rate) { $rate = 55.0 }
                $rate
            }
            default { 0 }
        }
        $findings += [pscustomobject]@{
            Category               = $category
            Name                   = $row.name
            ResourceGroup          = $row.resourceGroup
            EstimatedMonthlySaving = $saving
            ResourceId             = $row.id
        }
    }
    Write-Output "$category : $(@($rows).Count) finding(s)"
}

if ($findings.Count -eq 0) {
    Write-Output 'Scan complete: no waste found.'
    return
}

$total = [math]::Round(($findings | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
Write-Output "Scan complete: $($findings.Count) finding(s), estimated $total/month reclaimable."
Write-Output ($findings | Sort-Object EstimatedMonthlySaving -Descending | Format-Table -AutoSize | Out-String)
