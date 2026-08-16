<#
    Unit tests for CostOptKit.Common. These run WITHOUT Az modules installed:
    Az-dependent functions are exercised via stubs/mocks in module scope, and
    the export/report framework is tested against TestDrive.
#>

BeforeAll {
    $modulePath = Resolve-Path (Join-Path $PSScriptRoot '../../modules/CostOptKit.Common')
    Import-Module $modulePath -Force

    # CI has no Az; give Pester a command to hook when mocking module calls.
    if (-not (Get-Command -Name Search-AzGraph -ErrorAction SilentlyContinue)) {
        function global:Search-AzGraph { param($Query, $First, $Subscription, $SkipToken) }
    }
}

AfterAll {
    Remove-Item -Path function:global:Search-AzGraph -ErrorAction SilentlyContinue
}

Describe 'New-CoFinding' {
    It 'produces the standard finding shape with rounded savings' {
        $finding = New-CoFinding -Category IdleVm -ResourceId '/sub/x/vm1' -Name 'vm1' `
            -Reason 'CPU below 3% for 14 days' -EstimatedMonthlySaving 12.3456 `
            -Details @{ AvgCpu = 1.2; Days = 14 }

        $finding.PSTypeNames | Should -Contain 'CostOptKit.Finding'
        $finding.EstimatedMonthlySaving | Should -Be 12.35
        $finding.Details | Should -Be 'AvgCpu=1.2; Days=14'
        $finding.RecommendedAction | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-CoEstimatedMonthlyCost' {
    It 'prices a premium managed disk per GB' {
        Get-CoEstimatedMonthlyCost -Kind ManagedDisk -Sku Premium_LRS -SizeGB 100 | Should -Be 13.5
    }

    It 'falls back to the default disk rate for unknown SKUs' {
        Get-CoEstimatedMonthlyCost -Kind ManagedDisk -Sku 'SomethingNew_ZRS' -SizeGB 100 | Should -Be 7.5
    }

    It 'honours a caller-supplied price table' {
        $table = @{ SnapshotPerGB = 0.10 }
        Get-CoEstimatedMonthlyCost -Kind Snapshot -SizeGB 50 -PriceTable $table | Should -Be 5
    }

    It 'returns the flat public IP rate' {
        Get-CoEstimatedMonthlyCost -Kind PublicIp | Should -Be 3.65
    }
}

Describe 'New-CoHtmlReport' {
    It 'renders metrics, sections, and encodes hostile values' {
        $data = @([pscustomobject]@{ Name = '<script>alert(1)</script>'; Cost = 5 })
        $html = New-CoHtmlReport -Title 'T & T' -Metrics ([ordered]@{ 'Total' = 5 }) `
            -Sections @(@{ Heading = 'Items'; Data = $data })

        $html | Should -Match '&lt;script&gt;'
        $html | Should -Not -Match '<script>alert'
        $html | Should -Match 'T &amp; T'
        $html | Should -Match 'card-value'
    }

    It 'renders an empty-state message for sections with no rows' {
        $html = New-CoHtmlReport -Title 'Empty' -Sections @(@{ Heading = 'Nothing'; Data = @() })
        $html | Should -Match 'No items\.'
    }
}

Describe 'Export-CoReport' {
    BeforeEach {
        $script:rows = @(
            [pscustomobject]@{ Name = 'disk-a'; Saving = 9.6 }
            [pscustomobject]@{ Name = 'disk-b'; Saving = 4.8 }
        )
    }

    It 'writes csv and html files' {
        $paths = Export-CoReport -Data $script:rows -OutputDirectory $TestDrive `
            -BaseName 'unit-test' -Format Csv, Html -Title 'Unit'

        $paths.Count | Should -Be 2
        (Import-Csv ($paths | Where-Object { $_ -like '*.csv' })).Count | Should -Be 2
        Get-Content ($paths | Where-Object { $_ -like '*.html' }) -Raw | Should -Match 'disk-a'
    }

    It 'skips xlsx with a warning when ImportExcel is absent' -Skip:([bool](Get-Command Export-Excel -ErrorAction SilentlyContinue)) {
        $paths = Export-CoReport -Data $script:rows -OutputDirectory $TestDrive `
            -BaseName 'unit-test' -Format Xlsx -WarningVariable warnings -WarningAction SilentlyContinue 3> $null

        @($paths) | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-CoResourceGraphQuery' {
    It 'follows skip tokens until the result set is exhausted' {
        Mock -ModuleName CostOptKit.Common Search-AzGraph {
            if (-not $SkipToken) {
                $page = @(
                    [pscustomobject]@{ name = 'r1'; SkipToken = 'token-1' }
                    [pscustomobject]@{ name = 'r2'; SkipToken = 'token-1' }
                )
                return $page
            }
            return @([pscustomobject]@{ name = 'r3' })
        }

        $results = Invoke-CoResourceGraphQuery -Query 'Resources | project name'

        $results.Count | Should -Be 3
        $results[2].name | Should -Be 'r3'
        Should -Invoke Search-AzGraph -ModuleName CostOptKit.Common -Times 2 -Exactly
    }

    It 'passes subscription scoping through to Search-AzGraph' {
        Mock -ModuleName CostOptKit.Common Search-AzGraph { @() }

        Invoke-CoResourceGraphQuery -Query 'Resources' -SubscriptionId 'sub-1' | Out-Null

        Should -Invoke Search-AzGraph -ModuleName CostOptKit.Common -Times 1 -Exactly `
            -ParameterFilter { $Subscription -eq 'sub-1' }
    }
}

Describe 'Assert-CoAzContext' {
    It 'throws a CoAuthError when Az.Accounts is unavailable' -Skip:([bool](Get-Command Get-AzContext -ErrorAction SilentlyContinue)) {
        { Assert-CoAzContext } | Should -Throw '*CoAuthError*'
    }
}
