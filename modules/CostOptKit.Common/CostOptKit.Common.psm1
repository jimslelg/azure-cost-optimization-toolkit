#Requires -Version 7.0
<#
    CostOptKit.Common - shared services for the azure-cost-optimization-toolkit.

    Exit-code contract used by every script in this repository:
        0 = success, 1 = general error, 2 = authentication error,
        3 = completed with partial failures, 4 = bad configuration,
        5 = no matching resources/data.
#>

$script:PriceDefaults = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'data/pricing-defaults.psd1')

function Write-CoLog {
    <#
    .SYNOPSIS
        Timestamped log line on the information/warning/error stream.
    .DESCRIPTION
        Single logging surface for all toolkit scripts so output is uniform
        and pipeline logs stay grep-able (LEVEL then message).
    .EXAMPLE
        Write-CoLog -Level Warn -Message 'Skipping locked resource group.'
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [ValidateSet('Info', 'Warn', 'Error')]
        [string]$Level = 'Info',

        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $line = '{0:u} [{1}] {2}' -f (Get-Date).ToUniversalTime(), $Level.ToUpper(), $Message
    switch ($Level) {
        'Info'  { Write-Information -MessageData $line -InformationAction Continue }
        'Warn'  { Write-Warning -Message $line }
        'Error' { Write-Error -Message $line -ErrorAction Continue }
    }
}

function Assert-CoAzContext {
    <#
    .SYNOPSIS
        Verifies an Az session exists and returns the current context.
    .DESCRIPTION
        Throws a terminating error tagged 'CoAuthError' when Az.Accounts is
        missing or no account is connected. Callers catch this and exit 2 per
        the toolkit exit-code contract.
    .EXAMPLE
        $context = Assert-CoAzContext
    #>
    [CmdletBinding()]
    param()

    if (-not (Get-Command -Name Get-AzContext -ErrorAction SilentlyContinue)) {
        throw [System.InvalidOperationException]::new(
            'CoAuthError: Az.Accounts is not available. Install-Module Az.Accounts, then Connect-AzAccount.')
    }

    $context = Get-AzContext
    if (-not $context -or -not $context.Account) {
        throw [System.InvalidOperationException]::new(
            'CoAuthError: no Azure context. Run Connect-AzAccount (or use a managed identity) first.')
    }
    return $context
}

function Invoke-CoResourceGraphQuery {
    <#
    .SYNOPSIS
        Runs an Azure Resource Graph query with automatic paging.
    .DESCRIPTION
        Wraps Search-AzGraph and follows skip tokens until the result set is
        exhausted, so callers never truncate silently at the 1000-row page
        limit. Optionally scopes to specific subscriptions.
    .EXAMPLE
        Invoke-CoResourceGraphQuery -Query "Resources | where type =~ 'microsoft.network/publicipaddresses'"
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Query,

        [Parameter()]
        [string[]]$SubscriptionId,

        [Parameter()]
        [ValidateRange(1, 1000)]
        [int]$PageSize = 1000
    )

    if (-not (Get-Command -Name Search-AzGraph -ErrorAction SilentlyContinue)) {
        throw [System.InvalidOperationException]::new(
            'CoAuthError: Az.ResourceGraph is not available. Install-Module Az.ResourceGraph.')
    }

    $results = [System.Collections.Generic.List[object]]::new()
    $skipToken = $null

    do {
        $params = @{ Query = $Query; First = $PageSize }
        if ($SubscriptionId) { $params['Subscription'] = $SubscriptionId }
        if ($skipToken) { $params['SkipToken'] = $skipToken }

        $page = Search-AzGraph @params
        if ($page) { $results.AddRange(@($page)) }
        # PSResourceGraphResponse exposes SkipToken as a property; guard against
        # member enumeration returning one value per row.
        $skipToken = @($page.SkipToken | Where-Object { $_ } | Select-Object -Unique) | Select-Object -First 1
    } while ($skipToken)

    return $results
}

function New-CoFinding {
    <#
    .SYNOPSIS
        Creates the standard waste-finding object used across the toolkit.
    .DESCRIPTION
        Every analysis script emits this one shape so findings from different
        scanners aggregate cleanly into Invoke-WasteScan, exports, and the
        FinOps dashboard.
    .EXAMPLE
        New-CoFinding -Category UnattachedDisk -ResourceId $disk.id -Name $disk.name `
            -ResourceGroup $disk.resourceGroup -SubscriptionId $sub -Location $disk.location `
            -Reason 'Disk state Unattached for 30+ days' -EstimatedMonthlySaving 9.60
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Category,
        [Parameter(Mandatory = $true)][string]$ResourceId,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter()][string]$ResourceGroup = '',
        [Parameter()][string]$SubscriptionId = '',
        [Parameter()][string]$Location = '',
        [Parameter(Mandatory = $true)][string]$Reason,
        [Parameter()][double]$EstimatedMonthlySaving = 0,
        [Parameter()][string]$RecommendedAction = 'Review and delete if confirmed unused',
        [Parameter()][hashtable]$Details = @{}
    )

    [pscustomobject]@{
        PSTypeName             = 'CostOptKit.Finding'
        Category               = $Category
        Name                   = $Name
        ResourceGroup          = $ResourceGroup
        SubscriptionId         = $SubscriptionId
        Location               = $Location
        Reason                 = $Reason
        EstimatedMonthlySaving = [math]::Round($EstimatedMonthlySaving, 2)
        RecommendedAction      = $RecommendedAction
        ResourceId             = $ResourceId
        Details                = ($Details.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join '; '
        DetectedAtUtc          = (Get-Date).ToUniversalTime().ToString('u')
    }
}

function Get-CoEstimatedMonthlyCost {
    <#
    .SYNOPSIS
        Rough monthly USD cost for a resource, for prioritizing findings.
    .DESCRIPTION
        Uses the conservative retail-list defaults in data/pricing-defaults.psd1
        (override with -PriceTable). These estimates rank findings by impact;
        authoritative spend always comes from Cost Management reports.
    .EXAMPLE
        Get-CoEstimatedMonthlyCost -Kind ManagedDisk -Sku Premium_LRS -SizeGB 128
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('ManagedDisk', 'Snapshot', 'PublicIp', 'LoadBalancer', 'StorageAccountBase', 'IdleVm', 'AppServicePlan')]
        [string]$Kind,

        [Parameter()][string]$Sku = 'Default',
        [Parameter()][double]$SizeGB = 0,
        [Parameter()][hashtable]$PriceTable
    )

    $prices = if ($PriceTable) { $PriceTable } else { $script:PriceDefaults }

    $estimate = switch ($Kind) {
        'ManagedDisk' {
            $perGb = $prices.ManagedDiskPerGB[$Sku]
            if (-not $perGb) { $perGb = $prices.ManagedDiskPerGB['Default'] }
            $SizeGB * $perGb
        }
        'Snapshot'           { $SizeGB * $prices.SnapshotPerGB }
        'IdleVm' {
            $cores = $prices.VmCoreMap[$Sku]
            if (-not $cores) { $cores = $prices.VmCoreMap['Default'] }
            $cores * $prices.VmPerCoreMonthly
        }
        'AppServicePlan' {
            $tierLetter = if ($Sku) { $Sku.Substring(0, 1).ToUpper() } else { 'Default' }
            $monthly = $prices.AppServicePlanMonthly[$tierLetter]
            if (-not $monthly) { $monthly = $prices.AppServicePlanMonthly['Default'] }
            $monthly
        }
        'PublicIp'           { $prices.PublicIpStandard }
        'LoadBalancer'       { $prices.LoadBalancerStandard }
        'StorageAccountBase' { $prices.StorageAccountBase }
    }

    return [math]::Round($estimate, 2)
}

function Invoke-CoCostQuery {
    <#
    .SYNOPSIS
        Runs an Azure Cost Management query and returns row objects.
    .DESCRIPTION
        Wraps the Cost Management Query REST API via Invoke-AzRestMethod so no
        extra Az module is required. Handles nextLink paging and 429
        throttling (Cost Management rate-limits aggressively), and maps the
        columns/rows payload into PSCustomObjects.
    .EXAMPLE
        Invoke-CoCostQuery -Scope "/subscriptions/$subId" -From $from -To $to `
            -Grouping @(@{ type = 'Dimension'; name = 'ServiceName' })
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Scope,
        [Parameter(Mandatory = $true)][datetime]$From,
        [Parameter(Mandatory = $true)][datetime]$To,

        [Parameter()]
        [ValidateSet('None', 'Daily', 'Monthly')]
        [string]$Granularity = 'None',

        # Each entry: @{ type = 'Dimension'|'TagKey'; name = '<dimension or tag>' }
        [Parameter()][object[]]$Grouping = @(),

        [Parameter()][ValidateRange(0, 10)][int]$MaxRetries = 4
    )

    if (-not (Get-Command -Name Invoke-AzRestMethod -ErrorAction SilentlyContinue)) {
        throw [System.InvalidOperationException]::new(
            'CoAuthError: Az.Accounts is not available. Install-Module Az.Accounts, then Connect-AzAccount.')
    }

    $body = @{
        type       = 'ActualCost'
        timeframe  = 'Custom'
        timePeriod = @{
            from = $From.ToString('yyyy-MM-ddT00:00:00+00:00')
            to   = $To.ToString('yyyy-MM-ddT23:59:59+00:00')
        }
        dataset    = @{
            granularity = $Granularity
            aggregation = @{ totalCost = @{ name = 'Cost'; function = 'Sum' } }
        }
    }
    if ($Grouping.Count -gt 0) {
        $body.dataset['grouping'] = @($Grouping)
    }

    $path = "$Scope/providers/Microsoft.CostManagement/query?api-version=2023-11-01"
    $results = [System.Collections.Generic.List[object]]::new()

    while ($path) {
        $attempt = 0
        do {
            $response = Invoke-AzRestMethod -Method POST -Path $path -Payload ($body | ConvertTo-Json -Depth 8)
            if ($response.StatusCode -eq 429) {
                $attempt++
                if ($attempt -gt $MaxRetries) {
                    throw "Cost Management throttled the request $MaxRetries times - aborting."
                }
                $wait = 15 * $attempt
                Write-CoLog -Level Warn -Message "Cost Management throttled (429); retry $attempt/$MaxRetries in ${wait}s."
                Start-Sleep -Seconds $wait
            }
        } while ($response.StatusCode -eq 429)

        if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 300) {
            throw "Cost Management query failed with HTTP $($response.StatusCode): $($response.Content)"
        }

        $payload = $response.Content | ConvertFrom-Json
        $columns = @($payload.properties.columns.name)
        foreach ($row in $payload.properties.rows) {
            $obj = [ordered]@{}
            for ($i = 0; $i -lt $columns.Count; $i++) {
                $obj[$columns[$i]] = $row[$i]
            }
            $results.Add([pscustomobject]$obj)
        }

        # nextLink is absolute; Invoke-AzRestMethod -Path wants the relative part
        $next = $payload.properties.nextLink
        $path = if ($next) { ($next -replace '^https://[^/]+', '') } else { $null }
    }

    return $results
}

function Get-CoMetricAverage {
    <#
    .SYNOPSIS
        Average value of an Azure Monitor platform metric over a lookback window.
    .DESCRIPTION
        Calls the Azure Monitor metrics REST API via Invoke-AzRestMethod (no
        Az.Monitor dependency) and averages the returned time series. Returns
        $null when the resource has no data for the window - callers decide
        whether "no data" counts as idle.
    .EXAMPLE
        Get-CoMetricAverage -ResourceId $vm.id -MetricName 'Percentage CPU' -LookbackDays 14
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ResourceId,
        [Parameter(Mandatory = $true)][string]$MetricName,
        [Parameter()][ValidateRange(1, 90)][int]$LookbackDays = 14,
        [Parameter()][string]$Interval = 'PT1H'
    )

    if (-not (Get-Command -Name Invoke-AzRestMethod -ErrorAction SilentlyContinue)) {
        throw [System.InvalidOperationException]::new(
            'CoAuthError: Az.Accounts is not available. Install-Module Az.Accounts, then Connect-AzAccount.')
    }

    $to = (Get-Date).ToUniversalTime()
    $from = $to.AddDays(-$LookbackDays)
    $timespan = '{0:yyyy-MM-ddTHH:mm:ssZ}/{1:yyyy-MM-ddTHH:mm:ssZ}' -f $from, $to
    $encodedMetric = [uri]::EscapeDataString($MetricName)
    $path = "$ResourceId/providers/microsoft.insights/metrics?api-version=2023-10-01" +
        "&metricnames=$encodedMetric&timespan=$timespan&interval=$Interval&aggregation=average"

    $response = Invoke-AzRestMethod -Method GET -Path $path
    if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 300) {
        throw "Metrics query for '$MetricName' on $ResourceId failed with HTTP $($response.StatusCode): $($response.Content)"
    }

    $payload = $response.Content | ConvertFrom-Json
    $points = @($payload.value.timeseries.data | Where-Object { $null -ne $_.average })
    if ($points.Count -eq 0) { return $null }

    return [math]::Round((($points | Measure-Object -Property average -Average).Average), 2)
}

function New-CoHtmlReport {
    <#
    .SYNOPSIS
        Renders a self-contained, styled HTML report.
    .DESCRIPTION
        Takes summary metrics (rendered as stat cards) and data sections
        (rendered as tables) and returns one HTML string with inlined CSS -
        no external assets, safe to attach to email or publish as a pipeline
        artifact. All cell values are HTML-encoded.
    .EXAMPLE
        New-CoHtmlReport -Title 'Waste Scan' -Metrics ([ordered]@{ 'Findings' = 12 }) `
            -Sections @(@{ Heading = 'Disks'; Data = $disks })
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter()][System.Collections.IDictionary]$Metrics = ([ordered]@{}),
        [Parameter()][object[]]$Sections = @(),
        [Parameter()][string]$Subtitle = ''
    )

    $enc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }

    $cards = foreach ($key in $Metrics.Keys) {
        '<div class="card"><div class="card-value">{0}</div><div class="card-label">{1}</div></div>' -f
            (& $enc $Metrics[$key]), (& $enc $key)
    }

    $sectionHtml = foreach ($section in $Sections) {
        $rows = @($section.Data)
        $heading = '<h2>{0}</h2>' -f (& $enc $section.Heading)
        if ($rows.Count -eq 0) {
            "$heading<p class='empty'>No items.</p>"
            continue
        }

        $columns = $rows[0].PSObject.Properties.Name
        $headerCells = ($columns | ForEach-Object { '<th>{0}</th>' -f (& $enc $_) }) -join ''
        $bodyRows = foreach ($row in $rows) {
            $cells = ($columns | ForEach-Object { '<td>{0}</td>' -f (& $enc $row.$_) }) -join ''
            "<tr>$cells</tr>"
        }
        '{0}<div class="table-wrap"><table><thead><tr>{1}</tr></thead><tbody>{2}</tbody></table></div>' -f
            $heading, $headerCells, ($bodyRows -join '')
    }

    $generated = (Get-Date).ToUniversalTime().ToString('u')
    @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$(& $enc $Title)</title>
<style>
  :root { color-scheme: light; }
  body { font-family: -apple-system, 'Segoe UI', Roboto, sans-serif; margin: 0; background: #f4f5f7; color: #1a1d21; }
  .page { max-width: 1100px; margin: 0 auto; padding: 32px 24px 64px; }
  h1 { font-size: 1.6rem; margin: 0 0 4px; }
  h2 { font-size: 1.1rem; margin: 32px 0 8px; }
  .subtitle { color: #5c6570; margin: 0 0 24px; }
  .cards { display: flex; flex-wrap: wrap; gap: 12px; margin: 16px 0 8px; }
  .card { background: #fff; border: 1px solid #e1e4e8; border-radius: 8px; padding: 14px 20px; min-width: 140px; }
  .card-value { font-size: 1.5rem; font-weight: 600; }
  .card-label { font-size: 0.8rem; color: #5c6570; margin-top: 2px; }
  .table-wrap { overflow-x: auto; background: #fff; border: 1px solid #e1e4e8; border-radius: 8px; }
  table { border-collapse: collapse; width: 100%; font-size: 0.85rem; }
  th { text-align: left; background: #f0f2f4; padding: 8px 12px; border-bottom: 1px solid #e1e4e8; white-space: nowrap; }
  td { padding: 7px 12px; border-bottom: 1px solid #eef0f2; }
  tbody tr:last-child td { border-bottom: none; }
  tbody tr:hover { background: #f8f9fa; }
  .empty { color: #5c6570; }
  footer { margin-top: 40px; font-size: 0.75rem; color: #8a939e; }
</style>
</head>
<body>
<div class="page">
<h1>$(& $enc $Title)</h1>
<p class="subtitle">$(& $enc $Subtitle)</p>
<div class="cards">$($cards -join '')</div>
$($sectionHtml -join "`n")
<footer>Generated $generated by azure-cost-optimization-toolkit. Savings figures are retail-list estimates for prioritization, not billing data.</footer>
</div>
</body>
</html>
"@
}

function Export-CoReport {
    <#
    .SYNOPSIS
        Writes a data set to CSV, HTML, and (optionally) Excel.
    .DESCRIPTION
        One export surface for every script. CSV always works; HTML uses
        New-CoHtmlReport; Excel requires the ImportExcel module and degrades
        to a warning when it is not installed, so the toolkit has no hard
        dependency on it. Returns the paths written.
    .EXAMPLE
        Export-CoReport -Data $findings -OutputDirectory ./output -BaseName waste-scan -Format Csv, Html
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Data,

        [Parameter(Mandatory = $true)][string]$OutputDirectory,
        [Parameter(Mandatory = $true)][string]$BaseName,

        [Parameter()]
        [ValidateSet('Csv', 'Html', 'Xlsx')]
        [string[]]$Format = @('Csv'),

        [Parameter()][string]$Title = '',
        [Parameter()][System.Collections.IDictionary]$Metrics = ([ordered]@{})
    )

    if (-not (Test-Path -Path $OutputDirectory)) {
        New-Item -Path $OutputDirectory -ItemType Directory -Force | Out-Null
    }
    if (-not $Title) { $Title = $BaseName }

    $written = [System.Collections.Generic.List[string]]::new()
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')

    foreach ($fmt in $Format) {
        $path = Join-Path $OutputDirectory "$BaseName-$stamp.$($fmt.ToLower())"
        switch ($fmt) {
            'Csv' {
                $Data | Export-Csv -Path $path -NoTypeInformation
                $written.Add($path)
            }
            'Html' {
                $html = New-CoHtmlReport -Title $Title -Metrics $Metrics -Sections @(
                    @{ Heading = 'Results'; Data = $Data }
                )
                Set-Content -Path $path -Value $html -Encoding utf8
                $written.Add($path)
            }
            'Xlsx' {
                if (Get-Command -Name Export-Excel -ErrorAction SilentlyContinue) {
                    $Data | Export-Excel -Path $path -AutoSize -FreezeTopRow -BoldTopRow -WorksheetName $BaseName
                    $written.Add($path)
                }
                else {
                    Write-CoLog -Level Warn -Message "ImportExcel not installed - skipping xlsx export for '$BaseName' (CSV/HTML unaffected). Install-Module ImportExcel to enable."
                }
            }
        }
    }

    foreach ($path in $written) {
        Write-CoLog -Message "Wrote $path"
    }
    return $written
}

Export-ModuleMember -Function @(
    'Write-CoLog'
    'Assert-CoAzContext'
    'Invoke-CoResourceGraphQuery'
    'New-CoFinding'
    'Get-CoEstimatedMonthlyCost'
    'Invoke-CoCostQuery'
    'Get-CoMetricAverage'
    'New-CoHtmlReport'
    'Export-CoReport'
)
