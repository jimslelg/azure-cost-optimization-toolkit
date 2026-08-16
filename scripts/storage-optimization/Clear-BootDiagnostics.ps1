<#
.SYNOPSIS
    Removes boot-diagnostics containers left behind by deleted VMs.

.DESCRIPTION
    Boot diagnostics written to a storage account live in containers named
    'bootdiagnostics-*' and are NOT removed when the VM is deleted. This
    script inventories existing VM IDs via Resource Graph, scans the given
    storage account(s) for bootdiagnostics containers, and removes containers
    whose owning VM no longer exists. Supports -WhatIf/-Confirm; requires
    Az.Storage.

.PARAMETER StorageAccountName
    Storage account(s) to scan for boot-diagnostics containers.

.PARAMETER ResourceGroupName
    Resource group of the storage account(s).

.PARAMETER Export
    Also write a CSV/HTML report of what was (or would be) removed.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.EXAMPLE
    ./Clear-BootDiagnostics.ps1 -ResourceGroupName rg-diag -StorageAccountName stdiag01 -WhatIf

.EXAMPLE
    ./Clear-BootDiagnostics.ps1 -ResourceGroupName rg-diag -StorageAccountName stdiag01 -Confirm:$false
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)][string[]]$StorageAccountName,
    [Parameter(Mandatory = $true)][string]$ResourceGroupName,
    [Parameter()][switch]$Export,
    [Parameter()][string]$OutputDirectory = './output'
)

Import-Module (Join-Path $PSScriptRoot '../../modules/CostOptKit.Common') -Force

try {
    Assert-CoAzContext | Out-Null
}
catch {
    Write-CoLog -Level Error -Message $_.Exception.Message
    exit 2
}

foreach ($cmd in 'Get-AzStorageAccount', 'Get-AzStorageContainer', 'Remove-AzStorageContainer') {
    if (-not (Get-Command -Name $cmd -ErrorAction SilentlyContinue)) {
        Write-CoLog -Level Error -Message "Required cmdlet $cmd missing - Install-Module Az.Storage."
        exit 4
    }
}

# VM IDs are embedded (lowercased, hyphenless) in bootdiagnostics container names:
# bootdiagnostics-<vmname-truncated>-<vmid-guid>
$vms = Invoke-CoResourceGraphQuery -Query "Resources | where type =~ 'microsoft.compute/virtualmachines' | project vmId = tostring(properties.vmId)"
$liveVmIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($vm in $vms) { $liveVmIds.Add(($vm.vmId -replace '-', '')) | Out-Null }
Write-CoLog -Message "Inventoried $($liveVmIds.Count) existing VM(s)."

$removed = [System.Collections.Generic.List[object]]::new()
$failures = 0

foreach ($accountName in $StorageAccountName) {
    try {
        $account = Get-AzStorageAccount -ResourceGroupName $ResourceGroupName -Name $accountName
        $containers = Get-AzStorageContainer -Context $account.Context -Name 'bootdiagnostics-*'
    }
    catch {
        Write-CoLog -Level Warn -Message "Cannot enumerate ${accountName}: $($_.Exception.Message)"
        $failures++
        continue
    }

    foreach ($container in $containers) {
        # The trailing GUID (hyphenless) identifies the VM
        $vmIdPart = ($container.Name -split '-')[-1]
        $ownerExists = $liveVmIds.Contains($vmIdPart) -or
            ($liveVmIds | Where-Object { $container.Name -like "*$_*" } | Select-Object -First 1)

        if ($ownerExists) { continue }

        if ($PSCmdlet.ShouldProcess("$accountName/$($container.Name)", 'Remove orphaned boot-diagnostics container')) {
            try {
                Remove-AzStorageContainer -Context $account.Context -Name $container.Name -Force
                Write-CoLog -Message "Removed $accountName/$($container.Name)"
            }
            catch {
                Write-CoLog -Level Warn -Message "Failed to remove $($container.Name): $($_.Exception.Message)"
                $failures++
                continue
            }
        }

        $removed.Add([pscustomobject]@{
            StorageAccount = $accountName
            Container      = $container.Name
            LastModified   = $container.LastModified
        })
    }
}

if ($removed.Count -eq 0) {
    Write-CoLog -Message 'No orphaned boot-diagnostics containers found.'
    if ($failures -gt 0) { exit 3 } else { exit 5 }
}

if ($Export) {
    Export-CoReport -Data @($removed) -OutputDirectory $OutputDirectory -BaseName 'boot-diagnostics-cleanup' `
        -Format Csv, Html -Title 'Boot Diagnostics Cleanup' `
        -Metrics ([ordered]@{ 'Containers' = $removed.Count }) | Out-Null
}

Write-CoLog -Message "Processed $($removed.Count) orphaned container(s); $failures failure(s)."
if ($failures -gt 0) { exit 3 } else { exit 0 }
