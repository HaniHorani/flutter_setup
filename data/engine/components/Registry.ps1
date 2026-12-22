#Requires -Version 5.1
<#
.SYNOPSIS
    Returns all 8 setup components in exact dependency order.
#>

function Get-AllSetupComponents {
    return @(
        (New-GitComponent),
        (New-FlutterComponent),
        (New-AndroidStudioComponent),
        (New-AndroidSdkComponent),
        (New-GradleComponent),
        (New-PubCacheComponent),
        (New-VSCodeComponent),
        (New-LicensesComponent),
        (New-EmulatorComponent)
    )
}
