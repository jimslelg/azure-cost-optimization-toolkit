<#
    Repo-wide conformance suite. Every .ps1 under scripts/ and runbooks/ is
    auto-discovered - new scripts inherit these gates with zero registration:

      - parses cleanly (AST)
      - [CmdletBinding()] present
      - comment-based help with .SYNOPSIS, .DESCRIPTION and at least one .EXAMPLE
      - destructive scripts (Remove-/Clear-/Set-/Invoke-*Cleanup names) declare
        SupportsShouldProcess; runbooks instead declare -ReportOnly and default
        it to $true (runbooks must be observe-first by design)
#>

BeforeDiscovery {
    $repoRoot = Resolve-Path (Join-Path $PSScriptRoot '../..')
    $scriptFiles = @(
        Get-ChildItem -Path (Join-Path $repoRoot 'scripts') -Filter '*.ps1' -Recurse -ErrorAction SilentlyContinue
        Get-ChildItem -Path (Join-Path $repoRoot 'runbooks') -Filter '*.ps1' -ErrorAction SilentlyContinue
    ) | Where-Object { $_ }

    $script:AllScriptCases = foreach ($file in $scriptFiles) {
        @{
            Name       = $file.Name
            FullName   = $file.FullName
            IsRunbook  = $file.FullName -match '[\\/]runbooks[\\/]'
            IsDestructive = ($file.BaseName -match '^(Remove|Clear|Set)-') -or ($file.BaseName -match 'Cleanup')
        }
    }
}

Describe 'Script conformance: <Name>' -AllowNullOrEmptyForEach -ForEach $script:AllScriptCases {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $FullName, [ref]$tokens, [ref]$parseErrors)
        $script:ParseErrors = $parseErrors
        $script:Help = $script:Ast.GetHelpContent()
        $script:ParamBlock = $script:Ast.ParamBlock
    }

    It 'parses without errors' {
        $script:ParseErrors | Should -BeNullOrEmpty
    }

    It 'declares [CmdletBinding()]' {
        $attributes = @($script:ParamBlock.Attributes.TypeName.FullName)
        $attributes | Should -Contain 'CmdletBinding'
    }

    It 'has comment-based help (synopsis, description, example)' {
        $script:Help | Should -Not -BeNullOrEmpty
        $script:Help.Synopsis.Trim() | Should -Not -BeNullOrEmpty
        $script:Help.Description | Should -Not -BeNullOrEmpty
        $script:Help.Examples.Count | Should -BeGreaterThan 0
    }

    It 'destructive script declares SupportsShouldProcess' -Skip:(-not $IsDestructive -or $IsRunbook) {
        $cmdletBinding = $script:ParamBlock.Attributes |
            Where-Object { $_.TypeName.FullName -eq 'CmdletBinding' }
        $named = @($cmdletBinding.NamedArguments | Where-Object ArgumentName -eq 'SupportsShouldProcess')
        $named.Count | Should -BeGreaterThan 0 -Because 'destructive actions must support -WhatIf/-Confirm'
    }

    It 'runbook declares -ReportOnly defaulting to $true' -Skip:(-not $IsRunbook) {
        $reportOnly = $script:ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'ReportOnly' }
        $reportOnly | Should -Not -BeNullOrEmpty -Because 'runbooks are observe-first'
        $reportOnly.DefaultValue.Extent.Text | Should -Be '$true'
    }
}

Describe 'Repository hygiene' {
    It 'module manifest is valid' {
        $manifest = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '../..')) 'modules/CostOptKit.Common/CostOptKit.Common.psd1'
        { Test-ModuleManifest -Path $manifest -ErrorAction Stop } | Should -Not -Throw
    }
}
