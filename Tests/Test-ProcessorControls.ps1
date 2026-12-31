#Requires -Version 5.1
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path $PSScriptRoot -Parent
foreach($m in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1')){. (Join-Path $root $m)}
$out=Join-Path $root ('TestResults/ProcessorControls-'+[Guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($out)
$results=New-Object 'Collections.Generic.List[object]'
function Assert([bool]$Value,[string]$Message='Assertion failed'){if(-not $Value){throw $Message}}
function Rejects([scriptblock]$Body){$rejected=$false;try{& $Body | Out-Null}catch{$rejected=$true};Assert $rejected}
function Check([string]$Name,[scriptblock]$Body){try{& $Body;$results.Add(@{Name=$Name;Result='PASS'});Write-Host "PASS $Name"}catch{$results.Add(@{Name=$Name;Result='FAIL';Detail=$_.Exception.Message;Location=$_.ScriptStackTrace});Write-Host "FAIL $Name : $($_.Exception.Message)"}}

$script:processorGuid='11111111-1111-1111-1111-111111111111'
$script:invalidIndex=''
function Read-NfbPowerInventory {@{ActiveGuid=$script:processorGuid;Schemes=@($script:processorGuid)}}
function Read-NfbPowerSchemeData {param($Guid) $rows=@(foreach($definition in $script:NfbProcessorSettings.Values){$ac=[uint32][Math]::Min(50,[double]$definition.Maximum);$dc=[uint32][Math]::Min(25,[double]$definition.Maximum);if($script:invalidIndex -ceq $definition.Id){$ac=[uint32]101};@{Subgroup=$definition.Subgroup;Setting=$definition.Setting;AC=$ac;DC=$dc}});@{Schema='nfb-power-scheme-data-v1';Guid=$Guid;Name='Mock Balanced';Description='Read-only fixture';Settings=$rows;Complete=$true}}
function Get-NfbCanonicalPowerFingerprint {param($Data) @{Hash=('A'*64);Coverage='CompleteCanonicalSettings';SettingsCount=$Data.Settings.Count}}
function Read-NfbProcessorSettingAttributes {param($Subgroup,$Setting) if($script:hidden.Contains($Setting)) { return [uint32]1 };return [uint32]0}
function Snapshot {Read-NfbProcessorControlSnapshot}
function New-Context { @{ExplicitSelection=$true;Policy='Unmanaged';OrganizationManaged=$false;PowerSource='AC';DeviceType='Desktop';Thermal='Qualified';OEMControl=$false;WorkloadCompatible=$true;CPPCv2Autonomous=$true;TopologyQualified=$true;BoostCapability='Qualified'} }
function Valid-Values { @{ProcessorMinPerformance=@{AC=[uint32]20;DC=[uint32]10};ProcessorMaxPerformance=@{AC=[uint32]80;DC=[uint32]60};ProcessorEnergyPreference=@{AC=[uint32]40;DC=[uint32]70};ProcessorBoostMode=@{AC=[uint32]2;DC=[uint32]1}} }
function New-CpuSetBytes {param([byte]$First,[byte]$Second)
    $bytes=New-Object byte[] 64
    [BitConverter]::GetBytes([uint32]32).CopyTo($bytes,0);[BitConverter]::GetBytes([uint32]0).CopyTo($bytes,4);[BitConverter]::GetBytes([uint32]0).CopyTo($bytes,8);[BitConverter]::GetBytes([uint16]0).CopyTo($bytes,12);$bytes[14]=0;$bytes[15]=0;$bytes[17]=0;$bytes[18]=$First
    [BitConverter]::GetBytes([uint32]32).CopyTo($bytes,32);[BitConverter]::GetBytes([uint32]0).CopyTo($bytes,36);[BitConverter]::GetBytes([uint32]1).CopyTo($bytes,40);[BitConverter]::GetBytes([uint16]0).CopyTo($bytes,44);$bytes[46]=1;$bytes[47]=1;$bytes[49]=0;$bytes[50]=$Second
    return ,$bytes
}

Check 'Processor controls are source-allowlisted, versioned and separate from the ordinary catalog' {
 Assert ($script:NfbProcessorSettings.Count -eq 8 -and $script:NfbProcessorProfiles.Count -eq 6)
 Assert ($null -eq (Get-NfbContract ProcessorMinPerformance))
 foreach($setting in $script:NfbProcessorSettings.Values){Assert ($setting.Version -eq 1 -and $setting.Kind -eq 'ProcessorIndex' -and -not $setting.AutomaticEligible -and $setting.QualificationRequired)}
 Assert ((Get-NfbProcessorSetting ProcessorMinPerformance).Setting -ceq '893dee8e-2bef-41e0-89c6-b55d0929964c')
 Assert ((Get-NfbProcessorProfile BatteryConscious).PowerSource -ceq 'DC')
}
Check 'Read-only processor snapshot captures active plan, exact AC/DC, existence and visibility without mutating' {
 $script:hidden=@();$snapshot=Snapshot
 Assert ($snapshot.Schema -ceq 'nfb-processor-control-snapshot-v1' -and $snapshot.ActiveGuid -ceq $script:processorGuid -and $snapshot.ActiveFingerprint -ceq ('A'*64))
 Assert ($snapshot.PowerSettings.ProcessorMinPerformance.AC -eq 50 -and $snapshot.PowerSettings.ProcessorMinPerformance.DC -eq 25)
 Assert ($snapshot.PowerSettings.ProcessorMinPerformance.Visibility -ceq 'Exposed' -and $snapshot.PowerSettings.ProcessorMinPerformance.Exists)
 Assert ($snapshot.NativeMutationStatus -ceq 'UNVERIFIED_DISABLED')
 $original=New-NfbProcessorOriginalRecord $snapshot ProcessorMinPerformance
 Assert ($original.AC -eq 50 -and $original.DC -eq 25 -and $original.ActiveGuid -ceq $script:processorGuid -and $original.Attributes -eq 0)
}
Check 'Missing and hidden processor controls remain unavailable and cannot produce originals' {
 $script:hidden=@((Get-NfbProcessorSetting ProcessorEnergyPreference).Setting);$snapshot=Snapshot
 Assert ($snapshot.PowerSettings.ProcessorEnergyPreference.Status -ceq 'UNAVAILABLE_HIDDEN')
 Rejects {New-NfbProcessorOriginalRecord $snapshot ProcessorEnergyPreference}
 $realData=${function:Read-NfbPowerSchemeData};function Read-NfbPowerSchemeData {param($Guid) @{Schema='nfb-power-scheme-data-v1';Guid=$Guid;Name='Mock';Description='';Settings=@();Complete=$true}}
 try{$missing=Snapshot;Assert (-not $missing.PowerSettings.ProcessorMinPerformance.Exists);Rejects {New-NfbProcessorOriginalRecord $missing ProcessorMinPerformance}}finally{Set-Item Function:Read-NfbPowerSchemeData $realData}
}
Check 'Out-of-range observed indices and missing min/max originals cannot authorize profile requests' {
 $script:hidden=@();$script:invalidIndex='ProcessorMinPerformance';$invalid=Snapshot
 Assert ($invalid.PowerSettings.ProcessorMinPerformance.Status -ceq 'INVALID_OBSERVED_VALUE')
 Rejects {New-NfbProcessorOriginalRecord $invalid ProcessorMinPerformance}
 Assert (-not (Test-NfbProcessorProfileRequest Everyday $invalid (Valid-Values) (New-Context)).ProtocolValid)
 $script:invalidIndex='';$realData=${function:Read-NfbPowerSchemeData};function Read-NfbPowerSchemeData {param($Guid) @{Schema='nfb-power-scheme-data-v1';Guid=$Guid;Name='Mock';Description='';Settings=@();Complete=$true}}
 try{$missing=Snapshot;Assert (-not (Test-NfbProcessorProfileRequest Everyday $missing @{ProcessorMaxPerformance=@{AC=[uint32]50;DC=[uint32]40}} (New-Context)).ProtocolValid)}finally{Set-Item Function:Read-NfbPowerSchemeData $realData}
}
Check 'Profile request validates explicit independent AC/DC values and minimum-to-maximum consistency' {
 $script:hidden=@();$snapshot=Snapshot;$context=New-Context;$values=Valid-Values
 $result=Test-NfbProcessorProfileRequest Everyday $snapshot $values $context
 Assert $result.ProtocolValid ('Unexpected preflight blockers: '+($result.Reasons -join ' | '));Assert (-not $result.Eligible -and -not $result.AutomaticEligible);Assert ($result.Status -ceq 'UNVERIFIED_DISABLED')
 $values.ProcessorMinPerformance.DC=[uint32]70
 Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
}
Check 'Profile selection rejects invalid ranges, guessed types, hidden settings, policy vetoes and unsupported capability claims' {
 $script:hidden=@();$snapshot=Snapshot;$context=New-Context;$values=Valid-Values
 $values.ProcessorBoostMode.AC=[uint32]5;Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
 $values=Valid-Values;$values.ProcessorMinPerformance.AC=20;Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
 $values=Valid-Values;$context=New-Context;$context.Policy='UNKNOWN';Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
 $context=New-Context;$context.PowerSource='DC';Assert (-not (Test-NfbProcessorProfileRequest MaximumSustainable $snapshot $values $context).ProtocolValid)
 $context=New-Context;$context.CPPCv2Autonomous=$false;Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
 $context=New-Context;$context.BoostCapability='UNKNOWN';Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
 $context=New-Context;$context.Thermal='UNKNOWN';Assert (-not (Test-NfbProcessorProfileRequest Everyday $snapshot $values $context).ProtocolValid)
}
Check 'Battery profile requires observed DC context and still refuses unqualified writes' {
 $script:hidden=@();$snapshot=Snapshot;$context=New-Context;$context.PowerSource='DC';$context.DeviceType='Laptop';$context.BoostCapability='Qualified';$context.TopologyQualified=$true
 $values=@{ProcessorMaxPerformance=@{AC=[uint32]60;DC=[uint32]45}}
 $result=Test-NfbProcessorProfileRequest BatteryConscious $snapshot $values $context
 Assert $result.ProtocolValid;Assert (-not $result.Eligible)
}
Check 'CPU-set topology parser reports only observed efficiency classes and NUMA/group data' {
 $bytes=New-CpuSetBytes 0 2;$topology=ConvertFrom-NfbCpuSetBuffer $bytes 64
 Assert ($topology.HybridCoreLayout -ceq 'HeterogeneousEfficiencyClassesObserved' -and $topology.LogicalCpuSetCount -eq 2 -and $topology.NUMANodes -eq 1 -and $topology.ProcessorGroups.Count -eq 1)
 $bytes=New-CpuSetBytes 1 1;$topology=ConvertFrom-NfbCpuSetBuffer $bytes 64;Assert ($topology.HybridCoreLayout -ceq 'NoEfficiencyClassVariationObserved')
}
Check 'Malformed or incomplete CPU-set buffers are rejected without topology inference' {
 $bytes=New-CpuSetBytes 0 1;Rejects {ConvertFrom-NfbCpuSetBuffer $bytes 65}
 $bytes[0]=7;Rejects {ConvertFrom-NfbCpuSetBuffer $bytes 64}
 $bytes=New-Object byte[] 12;[BitConverter]::GetBytes([uint32]12).CopyTo($bytes,0);Rejects {ConvertFrom-NfbCpuSetBuffer $bytes 12}
}
Check 'Existing diagnostics expose observed topology and disabled processor contract status' {
 $script:State.Runtime.HardwareSnapshot=@{Schema='nfb-hardware-v1';DurationMilliseconds=1;Completeness='test';Details=@{Processors=@(@{Name='Observed processor';Vendor='UNKNOWN';PhysicalCores=$null;LogicalProcessors=$null});Topology=@{Status='Observed';EfficiencyClasses=@(0,2);HybridCoreLayout='HeterogeneousEfficiencyClassesObserved';NUMANodes=1};ProcessorIndexContractStatus='UNVERIFIED_DISABLED';Storage=@();Graphics=@();MemoryDiagnostics=@{Status='UNKNOWN';AvailableBytes=$null;CommittedBytes=$null;CommitLimitBytes=$null;Compression='UNKNOWN';HardFaultDiskReadsPerSecond=$null};StorageDiagnostics=@{Status='UNKNOWN';DeleteNotifications=@{NTFS='UNKNOWN';DeviceTrimSupport='UNKNOWN'};Maintenance=@{};Responses=@()}}}
 $text=Get-NfbApplicationDiagnostics
 Assert ($text.Contains('HeterogeneousEfficiencyClassesObserved') -and $text.Contains('Processor index contracts: 8 source-controlled controls') -and $text.Contains('UNVERIFIED_DISABLED'))
}

$failed=@($results | Where-Object Result -ne 'PASS')
$report=@{Schema='nfb-processor-control-tests-v1';Passed=$results.Count-$failed.Count;Failed=$failed.Count;HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();Scope='Source-allowlisted processor-index metadata, read-only snapshot protocol and mocked CPU topology/profile validation. No power-setting writes or hardware performance qualification.';Tests=$results.ToArray();SourceFingerprints=@(foreach($p in @('Contracts.ps1','Recovery.ps1','Engine.ps1','Governor.ps1','Tests/Test-ProcessorControls.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p) -Algorithm SHA256).Hash}})}
$report | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath (Join-Path $out 'report.json') -Encoding UTF8
$null = [IO.Directory]::CreateDirectory((Join-Path $root 'TestResults'))
$report | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath (Join-Path $root ('TestResults/processor-controls-'+$(if($PSVersionTable.PSVersion.Major -le 5){'windows-powershell'}else{'powershell7'})+'.json')) -Encoding UTF8
Write-Host ("Passed={0} Failed={1}" -f $report.Passed,$report.Failed)
if($failed.Count){exit 1}
