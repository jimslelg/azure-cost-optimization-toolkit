@{
    RootModule        = 'CostOptKit.Common.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '7f4c2a91-3b8e-4d16-9c5a-2e8f1d6b0a43'
    Author            = 'Jim Eligio'
    Description       = 'Shared services for the azure-cost-optimization-toolkit: logging, auth guard, Resource Graph paging, finding objects, cost estimation, and the CSV/Excel/HTML report framework.'
    PowerShellVersion = '7.0'

    # Az.Accounts / Az.ResourceGraph are deliberately NOT listed in
    # RequiredModules so CI can import this module and unit-test the report
    # framework without Az installed. Functions that need Az verify at call
    # time and fail with actionable guidance.
    RequiredModules   = @()

    FunctionsToExport = @(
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

    PrivateData       = @{
        PSData = @{
            Tags       = @('Azure', 'FinOps', 'CostOptimization')
            LicenseUri = 'https://github.com/jimslelg/azure-cost-optimization-toolkit/blob/main/LICENSE'
            ProjectUri = 'https://github.com/jimslelg/azure-cost-optimization-toolkit'
        }
    }
}
