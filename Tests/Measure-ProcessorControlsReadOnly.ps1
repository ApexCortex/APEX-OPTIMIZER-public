#Requires -Version 5.1
param([string]$OutputPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
foreach($m in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1')){. (Join-Path $root $m)}
$snapshot=Read-NfbProcessorControlSnapshot
$topology=Read-NfbProcessorTopology
$processors=@(Get-CimInstance Win32_Processor -OperationTimeoutSec 2 -ErrorAction Stop | Select-Object -First 128 | ForEach-Object {@{Name=$_.Name;Vendor=$(if($_.Manufacturer -in @('GenuineIntel','AuthenticAMD')){$_.Manufacturer}else{'UNKNOWN'});PhysicalCores=$_.NumberOfCores;LogicalProcessors=$_.NumberOfLogicalProcessors;Socket=$_.SocketDesignation}})
$statusById=[ordered]@{}
foreach($id in $script:NfbProcessorSettings.Keys){$r=$snapshot.PowerSettings[$id];$statusById[$id]=@{Exists=$r.Exists;Visibility=$r.Visibility;AC=$r.AC;DC=$r.DC;Attributes=$r.Attributes;SupportedValueRange=$r.SupportedValueRange;Status=$r.Status}}
$report=@{Schema='nfb-processor-readonly-observation-v1';Status='READ_ONLY_OBSERVED';HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();ActiveGuid=$snapshot.ActiveGuid;ActiveFingerprint=$snapshot.ActiveFingerprint;Coverage=$snapshot.Coverage;Settings=$statusById;ProcessorCim=$processors;Topology=$topology;Policy='UNKNOWN';CPPCv2Autonomous='UNKNOWN';BoostCapability='UNKNOWN';Thermal='UNKNOWN';OEMControl='UNKNOWN';NativeMutationStatus='UNVERIFIED_DISABLED';RealWindowsQualification=$false;PerformanceVerified=$false;Scope='Read-only power scheme and CPU topology APIs on the development host. No power setting was written, hidden state was not changed, and no performance benchmark was executed.';SourceFingerprints=@(foreach($p in @('Contracts.ps1','Recovery.ps1','Engine.ps1','Tests/Measure-ProcessorControlsReadOnly.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p) -Algorithm SHA256).Hash}})}
$null = [IO.Directory]::CreateDirectory((Join-Path $root 'TestResults'))
if($OutputPath){$report | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $OutputPath -Encoding UTF8}else{$name=if($PSVersionTable.PSVersion.Major -le 5){'windows-powershell'}else{'powershell7'};$report | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $root ('TestResults/processor-readonly-'+$name+'.json')) -Encoding UTF8}
$report | ConvertTo-Json -Depth 8
