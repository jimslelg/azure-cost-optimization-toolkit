<#
    Unit tests for Invoke-CoCostQuery: REST paging, row mapping, and
    throttling behaviour, all against a mocked Invoke-AzRestMethod so no Az
    modules or credentials are required.
#>

BeforeAll {
    $modulePath = Resolve-Path (Join-Path $PSScriptRoot '../../modules/CostOptKit.Common')
    Import-Module $modulePath -Force

    if (-not (Get-Command -Name Invoke-AzRestMethod -ErrorAction SilentlyContinue)) {
        function global:Invoke-AzRestMethod { param($Method, $Path, $Payload) }
    }

    function script:NewCostPage {
        param([object[]]$Rows, [string]$NextLink)
        $payload = @{
            properties = @{
                columns  = @(
                    @{ name = 'Cost'; type = 'Number' }
                    @{ name = 'ServiceName'; type = 'String' }
                    @{ name = 'Currency'; type = 'String' }
                )
                rows     = $Rows
                nextLink = $NextLink
            }
        }
        [pscustomobject]@{
            StatusCode = 200
            Content    = ($payload | ConvertTo-Json -Depth 8)
        }
    }
}

AfterAll {
    Remove-Item -Path function:global:Invoke-AzRestMethod -ErrorAction SilentlyContinue
}

Describe 'Invoke-CoCostQuery' {
    It 'maps columns/rows into objects and follows nextLink paging' {
        Mock -ModuleName CostOptKit.Common Invoke-AzRestMethod {
            if ($Path -notmatch 'skiptoken') {
                NewCostPage -Rows @(, @(10.5, 'Virtual Machines', 'CAD')) `
                    -NextLink 'https://management.azure.com/subscriptions/x/query?api-version=2023-11-01&skiptoken=abc'
            }
            else {
                NewCostPage -Rows @(, @(2.25, 'Storage', 'CAD')) -NextLink $null
            }
        }

        $rows = Invoke-CoCostQuery -Scope '/subscriptions/x' -From (Get-Date '2026-07-01') -To (Get-Date '2026-07-31')

        $rows.Count | Should -Be 2
        $rows[0].Cost | Should -Be 10.5
        $rows[0].ServiceName | Should -Be 'Virtual Machines'
        $rows[1].Currency | Should -Be 'CAD'
        Should -Invoke Invoke-AzRestMethod -ModuleName CostOptKit.Common -Times 2 -Exactly
    }

    It 'sends the custom time period and grouping in the request body' {
        Mock -ModuleName CostOptKit.Common Invoke-AzRestMethod {
            NewCostPage -Rows @() -NextLink $null
        }

        Invoke-CoCostQuery -Scope '/subscriptions/x' -From (Get-Date '2026-07-01') -To (Get-Date '2026-07-31') `
            -Grouping @(@{ type = 'TagKey'; name = 'cost-center' }) | Out-Null

        Should -Invoke Invoke-AzRestMethod -ModuleName CostOptKit.Common -Times 1 -Exactly -ParameterFilter {
            # note: ConvertFrom-Json turns ISO timestamps into [datetime], so
            # assert on the raw payload string for the time period
            $body = $Payload | ConvertFrom-Json
            $body.timeframe -eq 'Custom' -and
            $body.dataset.grouping[0].name -eq 'cost-center' -and
            $Payload -match '2026-07-01T00:00:00'
        }
    }

    It 'throws after exhausting retries on sustained 429 throttling' {
        Mock -ModuleName CostOptKit.Common Invoke-AzRestMethod {
            [pscustomobject]@{ StatusCode = 429; Content = 'slow down' }
        }
        Mock -ModuleName CostOptKit.Common Start-Sleep {}

        { Invoke-CoCostQuery -Scope '/subscriptions/x' -From (Get-Date '2026-07-01') -To (Get-Date '2026-07-02') -MaxRetries 2 3> $null } |
            Should -Throw '*throttled*'
        Should -Invoke Invoke-AzRestMethod -ModuleName CostOptKit.Common -Times 3 -Exactly
    }

    It 'surfaces non-success HTTP responses as errors' {
        Mock -ModuleName CostOptKit.Common Invoke-AzRestMethod {
            [pscustomobject]@{ StatusCode = 403; Content = 'forbidden' }
        }

        { Invoke-CoCostQuery -Scope '/subscriptions/x' -From (Get-Date '2026-07-01') -To (Get-Date '2026-07-02') } |
            Should -Throw '*HTTP 403*'
    }
}
