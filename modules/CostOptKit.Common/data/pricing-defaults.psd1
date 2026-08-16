@{
    # Conservative monthly USD estimates used to PRIORITIZE findings - they
    # are deliberately round retail-list approximations, not billing data.
    # Real spend comes from Cost Management reports; override any value with
    # Get-CoEstimatedMonthlyCost -PriceTable. Reviewed: 2026-08.

    ManagedDiskPerGB = @{
        'Standard_LRS'    = 0.05   # Standard HDD
        'StandardSSD_LRS' = 0.075
        'Premium_LRS'     = 0.135
        'UltraSSD_LRS'    = 0.16
        'Default'         = 0.075
    }

    SnapshotPerGB    = 0.05

    PublicIpStandard = 3.65        # per IP, per month

    # Flat monthly estimates where per-unit pricing is not practical
    LoadBalancerStandard = 18.25
    StorageAccountBase   = 0.10    # empty account overhead (transactions/metadata)

    # Idle-VM estimates: approximate monthly cost per vCPU, with a core-count
    # map for common sizes (unknown sizes assume 2 cores)
    VmPerCoreMonthly = 30.0
    VmCoreMap        = @{
        'Standard_B1s'    = 1
        'Standard_B2s'    = 2
        'Standard_B2ms'   = 2
        'Standard_B4ms'   = 4
        'Standard_D2s_v5' = 2
        'Standard_D4s_v5' = 4
        'Standard_D8s_v5' = 8
        'Standard_E4s_v5' = 4
        'Standard_F4s_v2' = 4
        'Default'         = 2
    }

    # Empty App Service plan estimate by tier letter (first char of SKU name)
    AppServicePlanMonthly = @{
        'B' = 13.0
        'S' = 73.0
        'P' = 124.0
        'I' = 300.0
        'Default' = 55.0
    }
}
