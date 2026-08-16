<#
.SYNOPSIS
    Azure Automation runbook: guarded cleanup of confirmed waste.

.DESCRIPTION
    Self-contained runbook that deletes the lowest-risk waste classes -
    unattached disks, old snapshots, and unused public IPs - under two
    guardrails:

      1. -ReportOnly defaults to $true: the default schedule only reports
         what would be deleted.
      2. Even with -ReportOnly:$false, a resource is only deleted when it
         carries the opt-in tag costopt-approved-delete = true, applied by a
         human after reviewing the waste-scan report. Untagged waste is
         listed as pending approval, never touched.

    Authenticates with the Automation Account's managed identity. Requires
    Az.Accounts, Az.ResourceGraph, and Az.Resources in the Automation Account.

.PARAMETER ReportOnly
    When $true (default), report only. Set $false to delete approved resources.

.PARAMETER SnapshotAgeDays
    Snapshots older than this are candidates.

.EXAMPLE
    Invoke-ScheduledCleanup

.EXAMPLE
    Invoke-ScheduledCleanup -ReportOnly:$false

.NOTES
    Errors throw (Automation marks the job Failed) rather than using exit codes.
#>
[CmdletBinding()]
param(
    [Parameter()][bool]$ReportOnly = $true,
    [Parameter()][ValidateRange(1, 3650)][int]$SnapshotAgeDays = 90
)

$ErrorActionPreference = 'Stop'
$approvalTag = 'costopt-approved-delete'

Write-Output "Connecting with managed identity (ReportOnly=$ReportOnly)..."
Connect-AzAccount -Identity | Out-Null

$queries = [ordered]@{
    UnattachedDisk = @"
Resources
| where type =~ 'microsoft.compute/disks'
| where properties.diskState =~ 'Unattached' and isempty(managedBy)
| project id, name, resourceGroup, approved = tostring(tags['$approvalTag'])
"@
    OldSnapshot = @"
Resources
| where type =~ 'microsoft.compute/snapshots'
| where todatetime(properties.timeCreated) < ago(${SnapshotAgeDays}d)
| project id, name, resourceGroup, approved = tostring(tags['$approvalTag'])
"@
    UnusedPublicIp = @"
Resources
| where type =~ 'microsoft.network/publicipaddresses'
| where isnull(properties.ipConfiguration) and isnull(properties.natGateway)
| project id, name, resourceGroup, approved = tostring(tags['$approvalTag'])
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

$deleted = 0
$pending = 0
$failed = 0

foreach ($category in $queries.Keys) {
    $rows = Search-AllPages -Query $queries[$category]
    foreach ($row in $rows) {
        $isApproved = $row.approved -eq 'true'

        if (-not $isApproved) {
            $pending++
            Write-Output "PENDING-APPROVAL [$category] $($row.resourceGroup)/$($row.name) (tag '$approvalTag'='true' to allow deletion)"
            continue
        }

        if ($ReportOnly) {
            Write-Output "WOULD-DELETE [$category] $($row.resourceGroup)/$($row.name)"
            $deleted++
            continue
        }

        try {
            Remove-AzResource -ResourceId $row.id -Force | Out-Null
            Write-Output "DELETED [$category] $($row.resourceGroup)/$($row.name)"
            $deleted++
        }
        catch {
            Write-Warning "FAILED [$category] $($row.resourceGroup)/$($row.name): $($_.Exception.Message)"
            $failed++
        }
    }
}

$verb = if ($ReportOnly) { 'would be deleted' } else { 'deleted' }
Write-Output "Cleanup complete: $deleted resource(s) $verb, $pending pending approval, $failed failed."

if ($failed -gt 0) {
    throw "$failed deletion(s) failed - see warnings above."
}
