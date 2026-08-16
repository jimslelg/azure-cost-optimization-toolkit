<#
.SYNOPSIS
    Deletes empty tables from a storage account.

.DESCRIPTION
    Enumerates tables through the Table data-plane REST API (Entra bearer
    token via Get-AzAccessToken - no account keys, no AzTable module), checks
    each for entities with a $top=1 probe, and deletes tables that contain no
    rows. Empty tables are typically debris from removed applications and
    diagnostics (WAD*). Supports -WhatIf/-Confirm.

.PARAMETER StorageAccountName
    Storage account to clean.

.PARAMETER TableNamePattern
    Wildcard filter for table names (default: all).

.PARAMETER Export
    Also write a CSV report of what was (or would be) deleted.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.EXAMPLE
    ./Clear-EmptyStorageTable.ps1 -StorageAccountName stdiag01 -WhatIf

.EXAMPLE
    ./Clear-EmptyStorageTable.ps1 -StorageAccountName stdiag01 -TableNamePattern 'WAD*' -Confirm:$false
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)][string]$StorageAccountName,
    [Parameter()][string]$TableNamePattern = '*',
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

$baseUri = "https://$StorageAccountName.table.core.windows.net"
try {
    $token = (Get-AzAccessToken -ResourceUrl 'https://storage.azure.com/').Token
    if ($token -is [securestring]) {
        $token = [System.Net.NetworkCredential]::new('', $token).Password
    }
}
catch {
    Write-CoLog -Level Error -Message "Cannot acquire storage token: $($_.Exception.Message)"
    exit 2
}

$headers = @{
    Authorization  = "Bearer $token"
    Accept         = 'application/json;odata=nometadata'
    'x-ms-version' = '2020-12-06'
}

try {
    $tables = @((Invoke-RestMethod -Uri "$baseUri/Tables" -Headers $headers -Method Get).value.TableName)
}
catch {
    Write-CoLog -Level Error -Message "Cannot list tables on ${StorageAccountName}: $($_.Exception.Message)"
    exit 1
}

$tables = @($tables | Where-Object { $_ -like $TableNamePattern })
Write-CoLog -Message "Probing $($tables.Count) table(s) on $StorageAccountName."

$deleted = [System.Collections.Generic.List[object]]::new()
$failures = 0

foreach ($table in $tables) {
    try {
        $probe = Invoke-RestMethod -Uri "$baseUri/$table()?`$top=1" -Headers $headers -Method Get
    }
    catch {
        Write-CoLog -Level Warn -Message "Cannot probe table ${table}: $($_.Exception.Message)"
        $failures++
        continue
    }

    if (@($probe.value).Count -gt 0) { continue }

    if ($PSCmdlet.ShouldProcess("$StorageAccountName/$table", 'Delete empty table')) {
        try {
            Invoke-RestMethod -Uri "$baseUri/Tables('$table')" -Headers $headers -Method Delete | Out-Null
            Write-CoLog -Message "Deleted empty table $table"
        }
        catch {
            Write-CoLog -Level Warn -Message "Failed to delete ${table}: $($_.Exception.Message)"
            $failures++
            continue
        }
    }
    $deleted.Add([pscustomobject]@{ Table = $table; StorageAccount = $StorageAccountName })
}

if ($deleted.Count -eq 0) {
    Write-CoLog -Message 'No empty tables found.'
    if ($failures -gt 0) { exit 3 } else { exit 5 }
}

if ($Export) {
    Export-CoReport -Data @($deleted) -OutputDirectory $OutputDirectory -BaseName 'empty-table-cleanup' `
        -Format Csv -Title "Empty Table Cleanup ($StorageAccountName)" `
        -Metrics ([ordered]@{ 'Tables' = $deleted.Count }) | Out-Null
}

Write-CoLog -Message "Processed $($deleted.Count) empty table(s); $failures failure(s)."
if ($failures -gt 0) { exit 3 } else { exit 0 }
