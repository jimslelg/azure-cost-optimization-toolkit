<#
.SYNOPSIS
    Finds storage accounts holding (almost) no data.

.DESCRIPTION
    Lists storage accounts via Azure Resource Graph, then checks each
    account's average UsedCapacity metric. Accounts below the size threshold
    (default 1 MB) and older than the age threshold are flagged - empty
    accounts cost little but sprawl into audit surface, name squatting, and
    orphaned diagnostics targets.

.PARAMETER MaxUsedBytes
    UsedCapacity threshold in bytes below which an account counts as empty.

.PARAMETER MinAgeDays
    Ignore accounts younger than this (they may be about to receive data).

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Export
    Also write CSV/HTML reports to -OutputDirectory.

.PARAMETER OutputDirectory
    Directory for report files when -Export is set.

.PARAMETER Format
    Report formats when -Export is set.

.EXAMPLE
    ./Find-EmptyStorageAccount.ps1 -MinAgeDays 60 -Export
#>
[CmdletBinding()]
param(
    [Parameter()][long]$MaxUsedBytes = 1MB,
    [Parameter()][ValidateRange(0, 3650)][int]$MinAgeDays = 30,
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

$query = Get-Content -Path (Join-Path $PSScriptRoot '../../queries/resource-graph/storage-accounts.kql') -Raw
$rgParams = @{ Query = $query }
if ($SubscriptionId) { $rgParams['SubscriptionId'] = $SubscriptionId }
$accounts = Invoke-CoResourceGraphQuery @rgParams

$cutoff = (Get-Date).ToUniversalTime().AddDays(-$MinAgeDays)
$candidates = @($accounts | Where-Object { $_.creationTime -lt $cutoff })
Write-CoLog -Message "Checking used capacity for $($candidates.Count) storage account(s) older than $MinAgeDays day(s)."

$errors = 0
$findings = foreach ($account in $candidates) {
    try {
        $usedBytes = Get-CoMetricAverage -ResourceId $account.id -MetricName 'UsedCapacity' -LookbackDays 3 -Interval 'PT1H'
    }
    catch {
        Write-CoLog -Level Warn -Message "Metrics unavailable for $($account.name): $($_.Exception.Message)"
        $errors++
        continue
    }

    if ($null -ne $usedBytes -and $usedBytes -le $MaxUsedBytes) {
        $ageDays = [int]((Get-Date).ToUniversalTime() - $account.creationTime).TotalDays
        New-CoFinding -Category EmptyStorageAccount -ResourceId $account.id -Name $account.name `
            -ResourceGroup $account.resourceGroup -SubscriptionId $account.subscriptionId -Location $account.location `
            -Reason "Used capacity $([math]::Round($usedBytes / 1KB, 1)) KB; account is $ageDays days old" `
            -EstimatedMonthlySaving (Get-CoEstimatedMonthlyCost -Kind StorageAccountBase) `
            -RecommendedAction 'Confirm nothing references the account (diagnostics, SAS), then delete' `
            -Details @{ Sku = $account.skuName; Kind = $account.kind; UsedBytes = [long]$usedBytes }
    }
}

if (-not $findings -or @($findings).Count -eq 0) {
    Write-CoLog -Message 'No empty storage accounts found.'
    if ($errors -gt 0) { exit 3 } else { exit 5 }
}

$findings

if ($Export) {
    Export-CoReport -Data @($findings) -OutputDirectory $OutputDirectory -BaseName 'empty-storage-accounts' `
        -Format $Format -Title 'Empty Storage Accounts' `
        -Metrics ([ordered]@{ 'Accounts' = @($findings).Count }) | Out-Null
}

Write-CoLog -Message "Found $(@($findings).Count) empty storage account(s); $errors metric lookup failure(s)."
if ($errors -gt 0) { exit 3 } else { exit 0 }
