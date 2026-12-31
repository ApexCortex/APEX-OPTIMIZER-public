#Requires -Version 5.1
# Native reads only. This is not permission to activate, create or delete a scheme.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
foreach($m in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1')){. (Join-Path $root $m)}
$watch=[Diagnostics.Stopwatch]::StartNew();$inventory=Read-NfbPowerInventory
$data=Read-NfbPowerSchemeData $inventory.ActiveGuid
$fingerprint=Get-NfbCanonicalPowerFingerprint $data
$again=Read-NfbPowerFingerprint $inventory.ActiveGuid
if($fingerprint.Hash -cne $again.Hash){throw 'Active scheme changed or canonical capture is not repeatable.'}
$report=@{Schema='nfb-power-read-observation-v1';Status='PASS';HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();Inventory=$inventory;Fingerprint=$fingerprint;DurationMilliseconds=$watch.Elapsed.TotalMilliseconds;Scope='Actual local read-only powercfg inventory and PowrProf enumeration, name/description and exact AC/DC value-index queries twice. No scheme creation, activation, deletion, privileged integration or benefit qualification. This host only; bounded enumeration is cooperative.';SourceFingerprints=@(foreach($p in @('Recovery.ps1','Contracts.ps1','Tests/Measure-PowerReadOnly.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p)).Hash}})}
$name='power-readonly-'+$(if($PSVersionTable.PSVersion.Major -eq 5){'windows-powershell'}else{'powershell7'})+'.json'
$null=Write-AtomicJson (Join-Path $root ('TestResults/'+$name)) $report
Write-Host ('PASS read-only power inventory and repeatable '+$fingerprint.SettingsCount+'-setting capture; no optimization qualification')
