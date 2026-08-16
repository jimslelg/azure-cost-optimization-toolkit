<#
.SYNOPSIS
    Deletes blobs older than an age threshold from a container.

.DESCRIPTION
    Ad-hoc cleanup for containers that accumulate build artifacts, exports, or
    logs without a lifecycle policy. Deletes blobs whose LastModified is older
    than -AgeDays, optionally filtered by -Prefix, with a -MaxBlobs safety cap
    per run. Prefer Set-LifecyclePolicy for ongoing hygiene - this script is
    for one-off backlogs. Supports -WhatIf/-Confirm; requires Az.Storage.

.PARAMETER StorageAccountName
    Storage account holding the container.

.PARAMETER ResourceGroupName
    Resource group of the storage account.

.PARAMETER ContainerName
    Container to clean.

.PARAMETER AgeDays
    Delete blobs last modified more than this many days ago.

.PARAMETER Prefix
    Optional blob name prefix filter (e.g. 'ci-artifacts/').

.PARAMETER MaxBlobs
    Safety cap on deletions per run.

.PARAMETER Export
    Also write a CSV report of what was (or would be) deleted.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.EXAMPLE
    ./Remove-StaleBlob.ps1 -ResourceGroupName rg-ci -StorageAccountName stci01 -ContainerName artifacts -AgeDays 90 -WhatIf

.EXAMPLE
    ./Remove-StaleBlob.ps1 -ResourceGroupName rg-ci -StorageAccountName stci01 -ContainerName logs -AgeDays 30 -Prefix 'pipeline/' -Confirm:$false
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)][string]$StorageAccountName,
    [Parameter(Mandatory = $true)][string]$ResourceGroupName,
    [Parameter(Mandatory = $true)][string]$ContainerName,
    [Parameter(Mandatory = $true)][ValidateRange(1, 3650)][int]$AgeDays,
    [Parameter()][string]$Prefix,
    [Parameter()][ValidateRange(1, 100000)][int]$MaxBlobs = 5000,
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

foreach ($cmd in 'Get-AzStorageAccount', 'Get-AzStorageBlob', 'Remove-AzStorageBlob') {
    if (-not (Get-Command -Name $cmd -ErrorAction SilentlyContinue)) {
        Write-CoLog -Level Error -Message "Required cmdlet $cmd missing - Install-Module Az.Storage."
        exit 4
    }
}

try {
    $account = Get-AzStorageAccount -ResourceGroupName $ResourceGroupName -Name $StorageAccountName
    $blobParams = @{ Context = $account.Context; Container = $ContainerName }
    if ($Prefix) { $blobParams['Prefix'] = $Prefix }
    $blobs = Get-AzStorageBlob @blobParams
}
catch {
    Write-CoLog -Level Error -Message "Cannot enumerate blobs: $($_.Exception.Message)"
    exit 1
}

$cutoff = (Get-Date).ToUniversalTime().AddDays(-$AgeDays)
$stale = @($blobs | Where-Object { $_.LastModified.UtcDateTime -lt $cutoff } |
    Sort-Object LastModified | Select-Object -First $MaxBlobs)

if ($stale.Count -eq 0) {
    Write-CoLog -Message "No blobs older than $AgeDays days in $ContainerName."
    exit 5
}

$totalBytes = ($stale | Measure-Object -Property Length -Sum).Sum
Write-CoLog -Message ("{0} stale blob(s), {1:N2} GB reclaimable." -f $stale.Count, ($totalBytes / 1GB))

$deleted = [System.Collections.Generic.List[object]]::new()
$failures = 0

foreach ($blob in $stale) {
    if ($PSCmdlet.ShouldProcess("$ContainerName/$($blob.Name)", "Delete blob (last modified $($blob.LastModified.UtcDateTime.ToString('yyyy-MM-dd')))")) {
        try {
            Remove-AzStorageBlob -Context $account.Context -Container $ContainerName -Blob $blob.Name -Force
        }
        catch {
            Write-CoLog -Level Warn -Message "Failed to delete $($blob.Name): $($_.Exception.Message)"
            $failures++
            continue
        }
    }
    $deleted.Add([pscustomobject]@{
        Blob         = $blob.Name
        SizeBytes    = $blob.Length
        LastModified = $blob.LastModified.UtcDateTime.ToString('u')
    })
}

if ($Export -and $deleted.Count -gt 0) {
    Export-CoReport -Data @($deleted) -OutputDirectory $OutputDirectory -BaseName 'stale-blob-cleanup' `
        -Format Csv -Title "Stale Blob Cleanup ($StorageAccountName/$ContainerName)" `
        -Metrics ([ordered]@{ 'Blobs' = $deleted.Count; 'GB reclaimed' = [math]::Round($totalBytes / 1GB, 2) }) | Out-Null
}

Write-CoLog -Message "Processed $($deleted.Count) blob(s); $failures failure(s)."
if ($failures -gt 0) { exit 3 } else { exit 0 }
