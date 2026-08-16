<#
.SYNOPSIS
    Runs every waste finder and produces one combined report.

.DESCRIPTION
    Executes all Find-* scripts in this folder, aggregates their finding
    objects, and exports a combined CSV (the hand-off format consumed by
    New-FinOpsDashboard and the cleanup runbooks) plus an HTML report with
    one section per category and total estimated monthly savings. Individual
    finder failures do not abort the scan; they are reported and reflected in
    the exit code (3 = partial).

.PARAMETER SubscriptionId
    Limit the scan to one or more subscriptions. Default: all visible.

.PARAMETER Skip
    Finder categories to skip (matches the script noun, e.g. 'IdleVm').

.PARAMETER OutputDirectory
    Directory for the combined report files.

.PARAMETER Format
    Report formats for the combined export.

.EXAMPLE
    ./Invoke-WasteScan.ps1 -OutputDirectory ./output

.EXAMPLE
    ./Invoke-WasteScan.ps1 -Skip IdleVm, IdleSqlDatabase -Format Csv
#>
[CmdletBinding()]
param(
    [Parameter()][string[]]$SubscriptionId,
    [Parameter()][string[]]$Skip = @(),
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

$finders = Get-ChildItem -Path $PSScriptRoot -Filter 'Find-*.ps1' |
    Where-Object { $_.BaseName.Substring(5) -notin $Skip } |
    Sort-Object Name

$allFindings = [System.Collections.Generic.List[object]]::new()
$failures = 0

foreach ($finder in $finders) {
    Write-CoLog -Message "Running $($finder.BaseName)..."
    $finderParams = @{}
    if ($SubscriptionId) { $finderParams['SubscriptionId'] = $SubscriptionId }

    try {
        $findings = & $finder.FullName @finderParams
        # 0 = findings, 5 = clean, 3 = partial metric failures (findings still valid)
        if ($LASTEXITCODE -notin @(0, 3, 5)) {
            Write-CoLog -Level Warn -Message "$($finder.BaseName) exited with code $LASTEXITCODE."
            $failures++
            continue
        }
        if ($LASTEXITCODE -eq 3) { $failures++ }
        if ($findings) { $allFindings.AddRange(@($findings)) }
    }
    catch {
        Write-CoLog -Level Warn -Message "$($finder.BaseName) failed: $($_.Exception.Message)"
        $failures++
    }
}

if ($allFindings.Count -eq 0) {
    Write-CoLog -Message 'Scan complete: no waste found.'
    if ($failures -gt 0) { exit 3 } else { exit 5 }
}

$totalSaving = [math]::Round(($allFindings | Measure-Object -Property EstimatedMonthlySaving -Sum).Sum, 2)
$byCategory = $allFindings | Group-Object Category | Sort-Object { ($_.Group | Measure-Object EstimatedMonthlySaving -Sum).Sum } -Descending

$metrics = [ordered]@{
    'Findings'             = $allFindings.Count
    'Categories'           = $byCategory.Count
    'Est. monthly savings' = ('{0:N2}' -f $totalSaving)
    'Finder failures'      = $failures
}

# Combined CSV: single flat file, the contract consumed by the dashboard and runbooks
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
if (-not (Test-Path $OutputDirectory)) { New-Item -Path $OutputDirectory -ItemType Directory -Force | Out-Null }

if ('Csv' -in $Format) {
    $csvPath = Join-Path $OutputDirectory "waste-scan-$stamp.csv"
    $allFindings | Export-Csv -Path $csvPath -NoTypeInformation
    Copy-Item -Path $csvPath -Destination (Join-Path $OutputDirectory 'waste-scan-latest.csv') -Force
    Write-CoLog -Message "Wrote $csvPath (and waste-scan-latest.csv)"
}

if ('Html' -in $Format) {
    $sections = foreach ($group in $byCategory) {
        @{
            Heading = "$($group.Name) ($($group.Count))"
            Data    = $group.Group | Sort-Object EstimatedMonthlySaving -Descending |
                Select-Object Name, ResourceGroup, Location, Reason, EstimatedMonthlySaving, RecommendedAction
        }
    }
    $html = New-CoHtmlReport -Title 'Azure Waste Scan' -Subtitle "Scanned $(Get-Date -Format 'yyyy-MM-dd') | $($finders.Count) finders" `
        -Metrics $metrics -Sections $sections
    $htmlPath = Join-Path $OutputDirectory "waste-scan-$stamp.html"
    Set-Content -Path $htmlPath -Value $html -Encoding utf8
    Write-CoLog -Message "Wrote $htmlPath"
}

if ('Xlsx' -in $Format) {
    Export-CoReport -Data @($allFindings) -OutputDirectory $OutputDirectory -BaseName 'waste-scan' `
        -Format Xlsx -Title 'Azure Waste Scan' -Metrics $metrics | Out-Null
}

Write-CoLog -Message ("Scan complete: {0} finding(s), estimated {1:N2}/month; {2} finder failure(s)." -f $allFindings.Count, $totalSaving, $failures)
if ($failures -gt 0) { exit 3 } else { exit 0 }
