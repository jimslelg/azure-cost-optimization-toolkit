@{
    Severity     = @('Error', 'Warning')

    ExcludeRules = @(
        # Findings/report objects are intentionally plural collections
        'PSUseSingularNouns',
        # Scripts write progress to the information stream by design
        'PSAvoidUsingWriteHost',
        # New-CoFinding / New-CoHtmlReport are pure factories that change no
        # system state; destructive scripts still declare SupportsShouldProcess
        # (enforced by the conformance test suite)
        'PSUseShouldProcessForStateChangingFunctions'
    )

    Rules        = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('7.0')
        }
        PSAvoidUsingCmdletAliases = @{
            Enable = $true
        }
    }
}
