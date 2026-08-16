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
}
