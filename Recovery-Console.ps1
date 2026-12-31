#Requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Inspect','Restore','InspectStartup','DisableStartup')][string]$Action='Inspect', [string]$Id)
$ErrorActionPreference='Stop'
foreach ($module in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Planning.ps1','Security.ps1','Ownership.ps1','Governor.ps1','Startup.ps1')) { . (Join-Path $PSScriptRoot $module) }
if ($Action -in @('InspectStartup','DisableStartup')) {
    # This console never impersonates another user or accepts a foreign state path.
    $sid=Get-NfbIdentity; Assert-NfbExecutionIdentity 'CurrentUser' $sid
    $paths=Get-NfbInstalledPaths 'CurrentUser' $sid
    $approval=Read-NfbApproval $paths.Policy 'CurrentUser' $sid
    if ($Action -eq 'DisableStartup') { Disable-NfbAutonomy $approval $paths.State | ConvertTo-Json }
    else {
        Assert-NfbProtectedPath $paths.State @($sid)
        Read-NfbControllerState (Join-Path $paths.State 'controller-state.json') $approval | ConvertTo-Json -Depth 12
    }
    exit 0
}
if ($Action -eq 'Inspect') {
    foreach ($key in @($script:NfbContracts.Keys | Sort-Object)) {
        try {
            $record=Read-NfbJournal $key
            if ($record) { [pscustomobject]@{ Id=$key; State=$record.State; UpdatedUtc=$record.UpdatedUtc; Identity=$record.Identity } }
        } catch { [pscustomobject]@{ Id=$key; State='Invalid'; Detail=$_.Exception.Message } }
    }
    exit 0
}
if (-not $Id) { throw '-Id is required for restoration.' }
$result=Restore-TweakCore $Id
$result | ConvertTo-Json
if ($result.Status -ne 'Restored') { exit 1 }
