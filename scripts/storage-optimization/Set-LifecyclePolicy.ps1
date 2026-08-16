<#
.SYNOPSIS
    Applies a blob lifecycle management policy to storage accounts.

.DESCRIPTION
    Deploys a lifecycle policy JSON (default: policies/blob-lifecycle-default.json
    - cool at 30 d, archive at 90 d, delete at 365 d, expire versions/snapshots
    at 90 d) to one or more storage accounts via the ARM management-policies
    API. Lifecycle policies are the durable fix for blob sprawl; the cleanup
    scripts handle the existing backlog. Existing policies are overwritten -
    review with -WhatIf first.

.PARAMETER StorageAccountId
    Full resource ID(s) of the storage account(s) to apply the policy to.

.PARAMETER PolicyPath
    Path to the lifecycle policy JSON ('rules' document).

.PARAMETER Export
    Also write a CSV report of accounts updated.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.EXAMPLE
    ./Set-LifecyclePolicy.ps1 -StorageAccountId $id -WhatIf

.EXAMPLE
    ./Set-LifecyclePolicy.ps1 -StorageAccountId $ids -PolicyPath ./policies/blob-lifecycle-default.json -Confirm:$false
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)][string[]]$StorageAccountId,
    [Parameter()][string]$PolicyPath = (Join-Path $PSScriptRoot '../../policies/blob-lifecycle-default.json'),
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

if (-not (Test-Path $PolicyPath)) {
    Write-CoLog -Level Error -Message "Policy file not found: $PolicyPath"
    exit 4
}
try {
    $rules = Get-Content -Path $PolicyPath -Raw | ConvertFrom-Json
    if (-not $rules.rules -or @($rules.rules).Count -eq 0) { throw 'policy document has no rules' }
}
catch {
    Write-CoLog -Level Error -Message "Invalid policy JSON: $($_.Exception.Message)"
    exit 4
}

$payload = @{ properties = @{ policy = $rules } } | ConvertTo-Json -Depth 12
$applied = [System.Collections.Generic.List[object]]::new()
$failures = 0

foreach ($accountId in $StorageAccountId) {
    $accountName = ($accountId -split '/')[-1]
    if (-not $PSCmdlet.ShouldProcess($accountName, "Apply lifecycle policy from $(Split-Path $PolicyPath -Leaf) (overwrites existing)")) {
        continue
    }

    $path = "$accountId/managementPolicies/default?api-version=2023-05-01"
    try {
        $response = Invoke-AzRestMethod -Method PUT -Path $path -Payload $payload
        if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 300) {
            throw "HTTP $($response.StatusCode): $($response.Content)"
        }
        Write-CoLog -Message "Applied lifecycle policy to $accountName"
        $applied.Add([pscustomobject]@{
            StorageAccount = $accountName
            Rules          = @($rules.rules).Count
            Policy         = (Split-Path $PolicyPath -Leaf)
        })
    }
    catch {
        Write-CoLog -Level Warn -Message "Failed on ${accountName}: $($_.Exception.Message)"
        $failures++
    }
}

if ($applied.Count -eq 0 -and $failures -eq 0) {
    Write-CoLog -Message 'Nothing applied (all skipped by -WhatIf/confirmation).'
    exit 0
}

if ($Export -and $applied.Count -gt 0) {
    Export-CoReport -Data @($applied) -OutputDirectory $OutputDirectory -BaseName 'lifecycle-policy-apply' `
        -Format Csv -Title 'Lifecycle Policy Deployment' `
        -Metrics ([ordered]@{ 'Accounts' = $applied.Count; 'Failures' = $failures }) | Out-Null
}

Write-CoLog -Message "Applied to $($applied.Count) account(s); $failures failure(s)."
if ($failures -gt 0) { exit 3 } else { exit 0 }
