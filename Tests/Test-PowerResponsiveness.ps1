#Requires -Version 5.1
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path $PSScriptRoot -Parent
foreach($m in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1')){. (Join-Path $root $m)}
$out=Join-Path $root ('TestResults/PowerResponsiveness-'+[Guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($out)
$script:State.Paths.LogPath=$null;$script:State.Paths.JsonLogPath=$null
$results=New-Object 'Collections.Generic.List[object]'
function Assert([bool]$Value,[string]$Message='Assertion failed'){if(-not $Value){throw $Message}}
function Rejects([scriptblock]$Body){$rejected=$false;try{& $Body | Out-Null}catch{$rejected=$true};Assert $rejected}
function Check([string]$Name,[scriptblock]$Body){try{& $Body;$results.Add(@{Name=$Name;Result='PASS'});Write-Host "PASS $Name"}catch{$results.Add(@{Name=$Name;Result='FAIL';Detail=$_.Exception.Message;Location=$_.ScriptStackTrace});Write-Host "FAIL $Name : $($_.Exception.Message)"}}
$realEligibility=${function:Get-NfbEligibility};$realSave=${function:Save-NfbJournal};$realReadFingerprint=${function:Read-NfbPowerFingerprint}
Check 'Ordinary candidate eligibility and raw native write gates remain closed' {
 foreach($id in @('HighPerformancePower','ExtraVisualTrim','UltimatePerformance','UnlockPowerPlans','DisableCoreParking','NvmePerformanceMode','DisableMemoryCompression','DisableSuperFetch','DisablePrefetch')){Assert (-not (Get-NfbEligibility $id).Eligible)}
 Rejects {Write-NfbPowerAction Activate '11111111-1111-1111-1111-111111111111'}
 Rejects {Write-NfbAnimationPreference MenuAnimation $false}
 Assert ((Invoke-TweakOperation HighPerformancePower).Status -eq 'Skipped')
 Assert ((Invoke-NfbCandidateOperation (Get-NfbContract HighPerformancePower) $null).Status -eq 'Failed')
 foreach($id in @('HighPerformancePower','ExtraVisualTrim')){Assert (-not (Get-NfbContract $id).AutomaticEligible)}
}
Check 'Canonical power fingerprint is order and scheme GUID independent but sensitive to name description and every AC/DC index' {
 $data=@{Schema='nfb-power-scheme-data-v1';Guid='11111111-1111-1111-1111-111111111111';Name='Reviewed plan';Description='Exact metadata';Complete=$true;Settings=@(@{Subgroup='54533251-82be-4824-96c1-47b60b740d00';Setting='bc5038f7-23e0-4960-96da-33abaf5935ec';AC=95;DC=80},@{Subgroup='54533251-82be-4824-96c1-47b60b740d00';Setting='893dee8e-2bef-41e0-89c6-b55d0929964c';AC=5;DC=1})}
 $baseline=Get-NfbCanonicalPowerFingerprint $data;$copy=$data.Clone();$copy.Guid='22222222-2222-2222-2222-222222222222';$copy.Settings=@($data.Settings[1],$data.Settings[0]);Assert ((Get-NfbCanonicalPowerFingerprint $copy).Hash -ceq $baseline.Hash)
 foreach($field in @('Name','Description')){$copy=$data.Clone();$copy[$field]+=' changed';Assert ((Get-NfbCanonicalPowerFingerprint $copy).Hash -cne $baseline.Hash)}
 foreach($field in @('AC','DC')){$copy=$data.Clone();$row=$data.Settings[0].Clone();$row[$field]++;$copy.Settings=@($row,$data.Settings[1]);Assert ((Get-NfbCanonicalPowerFingerprint $copy).Hash -cne $baseline.Hash)}
 Assert ($baseline.Coverage -eq 'CompleteCanonicalSettings' -and $baseline.NativeQualification -eq 'UNVERIFIED')
}
Check 'Incomplete duplicated malformed or non-integer canonical power captures are rejected' {
 $data=@{Schema='nfb-power-scheme-data-v1';Guid='11111111-1111-1111-1111-111111111111';Name='Plan';Description='';Complete=$true;Settings=@(@{Subgroup='54533251-82be-4824-96c1-47b60b740d00';Setting='bc5038f7-23e0-4960-96da-33abaf5935ec';AC=100;DC=80})}
 foreach($case in @('Complete','Empty','Duplicate','Fraction','Negative','Boolean','Guid','Metadata')){
  $copy=$data.Clone();$row=$data.Settings[0].Clone();$copy.Settings=@($row)
  switch($case){Complete {$copy.Complete=$false} Empty {$copy.Settings=@()} Duplicate {$copy.Settings=@($row,$row)} Fraction {$row.AC=99.5} Negative {$row.DC=-1} Boolean {$row.AC=$true} Guid {$row.Setting='command'} Metadata {$copy.Name=1}}
  Rejects {Get-NfbCanonicalPowerFingerprint $copy}
 }
}
# Only this isolated process replaces eligibility and every mutation adapter.
function Get-NfbEligibility {param($Id) @{Eligible=$true;Reason='Mock candidate protocol only'}}
function Get-NfbIdentity {$script:sid}
function Get-NfbCandidateContext {$script:context}
function Enter-NfbCandidateLock {param($Contract) Enter-NfbMutationLock}
function Read-NfbPowerInventory {@{ActiveGuid=$script:active;Schemes=@($script:schemes.Keys)}}
function Read-NfbPowerFingerprint {param($Guid) if(-not $script:schemes.ContainsKey($Guid)){throw 'Missing mock scheme'};@{Hash=$script:schemes[$Guid];Coverage=$script:coverage}}
function Write-NfbPowerAction {param($Action,$Guid,$Destination)
 $script:writes++
 if($script:failAction -eq $Action){throw ('Injected '+$Action+' failure')}
 switch($Action){Duplicate {if($script:schemes.ContainsKey($Destination)){throw 'Destination exists'};$script:schemes[$Destination]=$script:schemes[$Guid];if($script:interruptCreate){throw 'Injected interruption after creation'}} Activate {if(-not $script:ignoreActivate){$script:active=$Guid}} Delete {if($script:active -eq $Guid){throw 'Cannot delete active scheme'};$script:schemes.Remove($Guid)}}
}
function Read-NfbAnimationPreference {param($Preference) $script:preferences[$Preference]}
function Write-NfbAnimationPreference {param($Preference,$Value) $script:writes++;if($script:failPreference){throw 'Injected preference write failure'};$script:preferences[$Preference]=$Value}
$a='11111111-1111-1111-1111-111111111111';$b='22222222-2222-2222-2222-222222222222';$c='33333333-3333-3333-3333-333333333333';$ha='A'*64;$hb='B'*64
function Reset-Mock {
 $script:State.Runtime.RecoveryRoot=Join-Path $out ([Guid]::NewGuid().ToString('N'))
 $script:sid='S-1-5-21-0-0-0-1001'
 $script:context=@{Identity=$script:sid;Machine=[Environment]::MachineName;IsSystem=$false;Elevated=$true;ProtectedMachineRecovery=$true;Policy='Unmanaged';PowerSource='AC';DeviceType='Desktop';Thermal='Qualified';WorkloadCompatible=$true;Interactive=$true}
 $script:active=$a;$script:schemes=@{};$script:schemes[$a]=$ha;$script:schemes[$b]=$hb
 $script:coverage='CompleteCanonicalSettings';$script:writes=0;$script:failAction='';$script:ignoreActivate=$false;$script:interruptCreate=$false;$script:failPreference=$false
 $script:preferences=@{MenuAnimation=$true;ClientAreaAnimation=$false}
 $script:request=@{Approved=$true;Identity=$script:sid;Machine=[Environment]::MachineName;Scope='Machine';PowerSource='AC';DeviceType='Desktop';ActiveGuid=$a;ActiveFingerprint=$ha;Mode='Existing';TargetGuid=$b;TemplateGuid=$b;TargetFingerprint=$hb;Justification='Duplicate qualified existing template for isolated workload.'}
}
function Apply-Power {Invoke-TweakOperation HighPerformancePower -ReviewedRequest $script:request}
Check 'Existing power scheme has exact active GUID restoration and never deletes user schemes' {
 Reset-Mock;Assert ((Apply-Power).Status -eq 'Applied');$j=Read-NfbJournal HighPerformancePower
 Assert ($j.Original.TargetExisted -and -not $j.Original.CreationAcknowledged -and $j.Original.ActiveGuid -eq $a -and $script:active -eq $b)
 Assert ((Test-NfbManualResult HighPerformancePower).Status -eq 'Verified')
 Assert ((Apply-Power).Status -eq 'Skipped' -and $script:writes -eq 1)
 Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Restored' -and $script:active -eq $a -and $script:schemes.Count -eq 2)
}
Check 'Approved active scheme already correct is captured without an unnecessary write' {
 Reset-Mock;$script:request.TargetGuid=$a;$script:request.TargetFingerprint=$ha
 Assert ((Apply-Power).Status -eq 'Applied' -and $script:writes -eq 0)
 Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Restored' -and $script:writes -eq 0)
}
Check 'Justified duplicate receives unique GUID and only the durable owned unchanged scheme is deleted' {
 Reset-Mock;$script:request.Mode='Duplicate';Assert ((Apply-Power).Status -eq 'Applied');$j=Read-NfbJournal HighPerformancePower
 Assert (-not $j.Original.TargetExisted -and $j.Original.CreationAcknowledged -and $script:schemes.Count -eq 3 -and $j.Original.TargetGuid -notin @($a,$b))
 Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Restored' -and $script:schemes.Count -eq 2 -and $script:schemes.ContainsKey($b) -and $script:active -eq $a)
}
Check 'Unjustified duplication unavailable targets malformed GUIDs and incomplete fingerprints prevent writes' {
 foreach($case in @('Justification','Target','Guid','Coverage')){
  Reset-Mock
  switch($case){Justification {$script:request.Mode='Duplicate';$script:request.Justification=''} Target {$script:request.TargetGuid=$c} Guid {$script:request.TargetGuid='/delete all'} Coverage {$script:coverage='VisibleQueryOnly'}}
  Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)
 }
}
Check 'Request identity machine scope and explicit approval are mandatory' {
 foreach($case in @('Identity','Machine','Scope','Approved')){Reset-Mock;$script:request[$case]=$(if($case -eq 'Approved'){$false}else{'Wrong'});Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}
}
Check 'Caller-supplied contract scope cannot bypass source-controlled machine privileges' {
 Reset-Mock;$script:context.ProtectedMachineRecovery=$false;$forged=@{Id='HighPerformancePower';Kind='PowerScheme';Scope='CurrentUser'};$script:request.Scope='CurrentUser'
 Assert ((Invoke-NfbCandidateOperation $forged $script:request).Status -eq 'Failed' -and $script:writes -eq 0)
}
Check 'Power compatibility refuses unknown DC unsupported thermal workload privilege and protected recovery states' {
 foreach($pair in @(@('PowerSource','UNKNOWN'),@('PowerSource','DC'),@('DeviceType','UNKNOWN'),@('Thermal','UNKNOWN'),@('WorkloadCompatible',$false),@('Elevated',$false),@('ProtectedMachineRecovery',$false),@('IsSystem',$true))){Reset-Mock;$script:context[$pair[0]]=$pair[1];Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}
}
Check 'Laptop AC requires exact reviewed device context and thermal qualification' {
 Reset-Mock;$script:context.DeviceType='Laptop';Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)
 $script:request.DeviceType='Laptop';Assert ((Apply-Power).Status -eq 'Applied');Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Restored')
}
Check 'Unknown managed and contradictory organization policy veto apply and recovery' {
 foreach($policy in @('UNKNOWN','Managed','Contradictory')){Reset-Mock;$script:context.Policy=$policy;Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}
 Reset-Mock;$null=Apply-Power;$script:context.Policy='Managed';$before=$script:writes;Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Failed' -and $script:writes -eq $before)
}
Check 'Reviewed active or target changes are refused before any write' {
 foreach($case in @('Active','Original','Target')){Reset-Mock;switch($case){Active {$script:active=$b} Original {$script:schemes[$a]=$hb} Target {$script:schemes[$b]=$ha}};Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}
}
Check 'External active scheme drift prevents reapplication and restoration' {
 Reset-Mock;$null=Apply-Power;$script:schemes[$c]=$ha;$script:active=$c;$before=$script:writes
 Assert ((Apply-Power).Status -eq 'Failed' -and (Restore-TweakCore HighPerformancePower).Status -eq 'Failed' -and $script:writes -eq $before)
 Assert ((Read-NfbJournal HighPerformancePower).State -eq 'RecoveryRequired')
}
Check 'Externally modified original or created scheme is retained and never overwritten or deleted' {
 foreach($guid in @('Original','Created')){Reset-Mock;$script:request.Mode='Duplicate';$null=Apply-Power;$j=Read-NfbJournal HighPerformancePower;$target=$j.Original.TargetGuid;if($guid -eq 'Original'){$script:schemes[$a]=$hb}else{$script:schemes[$target]=$ha};$before=$script:writes
  Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Failed' -and $script:schemes.ContainsKey($target) -and $script:writes -eq $before)
 }
}
Check 'Failed activation restores exact original and deletes only acknowledged created plan' {
 Reset-Mock;$script:request.Mode='Duplicate';$script:failAction='Activate';Assert ((Apply-Power).Status -eq 'Failed')
 Assert ($script:active -eq $a -and $script:schemes.Count -eq 2 -and (Read-NfbJournal HighPerformancePower).State -eq 'Restored')
}
Check 'Failed independent activation read-back remains a failed operation' {
 Reset-Mock;$script:ignoreActivate=$true;Assert ((Apply-Power).Status -eq 'Failed' -and $script:active -eq $a)
}
Check 'Failed restoration is persistently RecoveryRequired and retry preserves originals' {
 Reset-Mock;$null=Apply-Power;$script:failAction='Activate';Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Failed')
 $j=Read-NfbJournal HighPerformancePower;Assert ($j.State -eq 'RecoveryRequired' -and $j.Original.ActiveGuid -eq $a)
 $script:failAction='';Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Restored')
}
Check 'Interruption after duplication before durable ownership preserves orphan and refuses deletion' {
 Reset-Mock;$script:request.Mode='Duplicate';$script:interruptCreate=$true;Assert ((Apply-Power).Status -eq 'Failed')
 $j=Read-NfbJournal HighPerformancePower;Assert (-not $j.Original.CreationAcknowledged -and $j.State -eq 'RecoveryRequired' -and $script:schemes.Count -eq 3)
 $before=$script:writes;Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Failed' -and $script:writes -eq $before)
}
Check 'Prepared interrupted record blocks another apply but supports reviewed recovery' {
 Reset-Mock;$null=Apply-Power;$j=Read-NfbJournal HighPerformancePower;$j.State='Applying';Save-NfbJournal $j
 $before=$script:writes;Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq $before);Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Restored')
}
Check 'Failed journal persistence prevents all native writes' {
 Reset-Mock
 function script:Save-NfbJournal {param($Journal) throw 'Injected persistence failure'}
 try{Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}finally{Set-Item function:script:Save-NfbJournal $realSave}
}
Check 'Failed creation ownership save recovers from durable flags rather than optimistic memory' {
 Reset-Mock;$script:request.Mode='Duplicate'
 function script:Save-NfbJournal {param($Journal) if($Journal.State -eq 'Created'){throw 'Injected ownership save failure'};& $realSave $Journal}
 try{Assert ((Apply-Power).Status -eq 'Failed');$j=Read-NfbJournal HighPerformancePower;Assert ($j.State -eq 'RecoveryRequired' -and -not $j.Original.CreationAcknowledged -and $script:schemes.Count -eq 3)}finally{Set-Item function:script:Save-NfbJournal $realSave}
}
Check 'Failed write-intent save cannot authorize restoration over a later external change' {
 Reset-Mock
 function script:Save-NfbJournal {param($Journal) if($Journal.State -eq 'Applying'){$script:active=$b;throw 'Injected failed intent save plus external selection'};& $realSave $Journal}
 try{
  Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)
  $j=Read-NfbJournal HighPerformancePower;Assert ($j.State -eq 'RecoveryRequired' -and -not $j.Original.WriteIntentAcknowledged)
  Assert ((Restore-TweakCore HighPerformancePower).Status -eq 'Failed' -and $script:active -eq $b -and $script:writes -eq 0)
 }finally{Set-Item function:script:Save-NfbJournal $realSave}
}
Check 'Policy and battery changes immediately before execution suspend the native write' {
 foreach($change in @('Policy','PowerSource')){
  Reset-Mock;$script:contextReads=0;$script:contextChange=$change
  function script:Get-NfbCandidateContext {$script:contextReads++;if($script:contextReads -ge 3){$script:context[$script:contextChange]=$(if($script:contextChange -eq 'Policy'){'Managed'}else{'DC'})};$script:context}
  try{Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}finally{function script:Get-NfbCandidateContext {$script:context}}
 }
}
Check 'Duplicate execution lock rejects an overlapping native operation' {
 Reset-Mock;$lock=Enter-NfbMutationLock
 try{Assert ((Apply-Power).Status -eq 'Failed' -and $script:writes -eq 0)}finally{$lock.Dispose()}
}
Check 'Native journal rejects different owner machine version forged ownership and resource injection' {
 foreach($case in @('Identity','Machine','Version','Ownership','Guid')){Reset-Mock;$null=Apply-Power;$j=Read-NfbJournal HighPerformancePower
  switch($case){Identity {$j.Identity='S-1-5-18'} Machine {$j.Machine='Other'} Version {$j.Version=99} Ownership {$j.Original.CreationAcknowledged=$true} Guid {$j.Original.TargetGuid='Invoke-Expression'}}
  Rejects {Save-NfbJournal $j}
 }
}
Check 'Menu and client-area preferences capture Boolean originals and restore individually' {
 foreach($pref in @('MenuAnimation','ClientAreaAnimation')){Reset-Mock;$baseline=$script:preferences[$pref];$request=@{Approved=$true;Identity=$script:sid;Machine=[Environment]::MachineName;Scope='CurrentUser';Preference=$pref;Baseline=$baseline;Desired=(-not $baseline)}
  Assert ((Invoke-TweakOperation ExtraVisualTrim -ReviewedRequest $request).Status -eq 'Applied')
  Assert ($script:preferences[$pref] -ne $baseline -and $script:writes -eq 1)
  Assert ((Invoke-TweakOperation ExtraVisualTrim -ReviewedRequest $request).Status -eq 'Skipped' -and $script:writes -eq 1)
  Assert ((Restore-TweakCore ExtraVisualTrim).Status -eq 'Restored' -and $script:preferences[$pref] -eq $baseline)
 }
}
Check 'Animation no-op skips writes and rejects bundled unknown numeric or stale requests' {
 foreach($case in @('NoOp','Unknown','Type','Stale')){Reset-Mock;$request=@{Approved=$true;Identity=$script:sid;Machine=[Environment]::MachineName;Scope='CurrentUser';Preference='MenuAnimation';Baseline=$true;Desired=$true}
  switch($case){Unknown {$request.Preference='DragAndScrollBundle'} Type {$request.Desired=0} Stale {$request.Baseline=$false}}
  $r=Invoke-TweakOperation ExtraVisualTrim -ReviewedRequest $request
  Assert ($script:writes -eq 0);Assert (($case -eq 'NoOp' -and $r.Status -eq 'Applied') -or ($case -ne 'NoOp' -and $r.Status -eq 'Failed'))
 }
}
Check 'Animation failed write and interrupted recovery remain exact and data only' {
 Reset-Mock;$request=@{Approved=$true;Identity=$script:sid;Machine=[Environment]::MachineName;Scope='CurrentUser';Preference='MenuAnimation';Baseline=$true;Desired=$false};$script:failPreference=$true
 Assert ((Invoke-TweakOperation ExtraVisualTrim -ReviewedRequest $request).Status -eq 'Failed' -and $script:preferences.MenuAnimation)
 $script:failPreference=$false;$null=Invoke-TweakOperation ExtraVisualTrim -ReviewedRequest $request;$j=Read-NfbJournal ExtraVisualTrim;$j.State='Applying';Save-NfbJournal $j
 Assert ((Restore-TweakCore ExtraVisualTrim).Status -eq 'Restored' -and $script:preferences.MenuAnimation)
 $j=Read-NfbJournal ExtraVisualTrim;$j.Original.Preference='Invoke-Expression';Rejects {Save-NfbJournal $j}
}
Set-Item function:script:Get-NfbEligibility $realEligibility
# All diagnostic providers are replaced, including the fixed read-only native query.
$script:providers=@{};$script:agent=$null
function Get-CimInstance {param($ClassName,$Namespace,$Filter,$OperationTimeoutSec) if($script:providers.ContainsKey($ClassName)){return $script:providers[$ClassName]};throw 'Unavailable mock provider'}
function Invoke-CimMethod {param($Namespace,$ClassName,$MethodName,$OperationTimeoutSec) if($script:agent){return $script:agent};throw 'Unavailable agent'}
function Read-NfbTrimNotifications {ConvertFrom-NfbTrimOutput $script:trimText}
function Read-NfbSystemPowerStatus {@{Source='UNKNOWN';BatteryPercent=$null}}
$script:trimText=''
Check 'AC DC unknown and no-battery native status bytes never invent battery capacity' {
 $bytes=New-Object byte[] 12;$bytes[0]=1;$bytes[1]=128;$bytes[2]=0;$r=ConvertFrom-NfbSystemPowerStatus $bytes;Assert ($r.Source -eq 'AC' -and $null -eq $r.BatteryPercent)
 $bytes[0]=0;$bytes[1]=1;$bytes[2]=50;$r=ConvertFrom-NfbSystemPowerStatus $bytes;Assert ($r.Source -eq 'DC' -and $r.BatteryPercent -eq 50)
 $bytes[0]=255;$bytes[1]=255;$bytes[2]=255;$r=ConvertFrom-NfbSystemPowerStatus $bytes;Assert ($r.Source -eq 'UNKNOWN' -and $null -eq $r.BatteryPercent)
 Assert ((ConvertFrom-NfbSystemPowerStatus @()).Source -eq 'UNKNOWN')
}
Check 'Unavailable memory storage and compression providers report UNKNOWN or null without default assumptions' {
 $watch=[Diagnostics.Stopwatch]::StartNew();$d=Get-NfbMemoryDiagnostics $watch $null
 Assert ($d.Status -eq 'UNKNOWN' -and $null -eq $d.AvailableBytes -and $null -eq $d.CommitUsedPercent -and $d.Compression -eq 'UNKNOWN' -and $d.PageFiles.Count -eq 0)
 $d=Get-NfbStorageDiagnostics $watch;Assert ($d.Maintenance -eq 'UNKNOWN' -and $d.DeleteNotifications.DeviceTrimSupport -eq 'UNKNOWN' -and $d.Responses.Count -eq 0)
}
Check 'Memory observations preserve physical commit paging units and hard-fault proxy distinctions' {
 $script:providers['Win32_PerfFormattedData_PerfOS_Memory']=@{AvailableMBytes=4096;CommittedBytes=12GB;CommitLimit=24GB;PagesInputPersec=20;PagesOutputPersec=5;PageReadsPersec=4}
 $script:providers['Win32_PageFileUsage']=@{Name='C:\pagefile.sys';AllocatedBaseSize=8192;CurrentUsage=100;PeakUsage=200}
 $script:agent=@{ReturnValue=0;CmdletOutput=@{MemoryCompression=$true}}
 $d=Get-NfbMemoryDiagnostics ([Diagnostics.Stopwatch]::StartNew()) 16GB
 Assert ($d.AvailableBytes -eq 4GB -and $d.PhysicalUsedPercent -eq 75 -and $d.CommitUsedPercent -eq 50 -and $d.HardFaultDiskReadsPerSecond -eq 4 -and $null -eq $d.ExactHardFaultsPerSecond)
 Assert ($d.Compression -eq $true -and $d.PageFiles[0].CurrentMegabytes -eq 100)
}
Check 'Invalid and inconsistent memory observations never manufacture valid pressure ratios' {
 $script:providers['Win32_PerfFormattedData_PerfOS_Memory']=@{AvailableMBytes=-1;CommittedBytes=30GB;CommitLimit=24GB;PageReadsPersec=[double]::NaN}
 $script:agent=@{ReturnValue=1;CmdletOutput=@{MemoryCompression=$true}}
 $d=Get-NfbMemoryDiagnostics ([Diagnostics.Stopwatch]::StartNew()) 16GB
 Assert ($null -eq $d.AvailableBytes -and $null -eq $d.CommitUsedPercent -and $null -eq $d.PhysicalUsedPercent -and $null -eq $d.HardFaultDiskReadsPerSecond -and $d.Compression -eq 'UNKNOWN')
}
Check 'TRIM notification parsing preserves per-filesystem UNKNOWN and never implies device support' {
 $d=ConvertFrom-NfbTrimOutput "NTFS DisableDeleteNotify = 0`nReFS DisableDeleteNotify = 1";Assert ($d.NTFS -eq 'Enabled' -and $d.ReFS -eq 'Disabled' -and $d.DeviceTrimSupport -eq 'UNKNOWN')
 $d=ConvertFrom-NfbTrimOutput "NTFS DisableDeleteNotify = 0`nNTFS DisableDeleteNotify = 1";Assert ($d.NTFS -eq 'UNKNOWN' -and $d.ReFS -eq 'UNKNOWN')
 Assert ((ConvertFrom-NfbTrimOutput 'localized unsupported format').NTFS -eq 'UNKNOWN')
}
Check 'Passive disk response uses two samples frequency and operation base rather than integer cooked seconds' {
 $before=@{Name='Disk0';Frequency_PerfTime=1000000;Timestamp_PerfTime=1000;AvgDisksecPerRead=1000;AvgDisksecPerRead_Base=10};$after=@{Name='Disk0';Frequency_PerfTime=1000000;Timestamp_PerfTime=2000;AvgDisksecPerRead=7000;AvgDisksecPerRead_Base=13}
 Assert ((Get-NfbDiskResponse $before $after Read) -eq 2)
 foreach($field in @('Name','Frequency_PerfTime','Timestamp_PerfTime','AvgDisksecPerRead','AvgDisksecPerRead_Base')){$bad=$after.Clone();$bad[$field]=$(if($field -eq 'Name'){'Other'}else{0});Assert ($null -eq (Get-NfbDiskResponse $before $bad Read))}
}
Check 'Expired diagnostic budget issues no extra provider native query or sample wait' {
 $w=[Diagnostics.Stopwatch]::StartNew();Start-Sleep -Milliseconds 15;$w.Stop()
 # Query helper's explicit zero budget avoids any call; source enforces the shared 15s budget.
 Assert (@(Invoke-NfbHardwareQuery AnyClass $w -BudgetSeconds 0).Count -eq 0)
}
Check 'Paired qualification rejects missing inconclusive functionality and thermal or power regressions' {
 $baseline=@{};$after=@{}
 foreach($metric in @('CpuWorkloadMilliseconds','PowerWatts','TemperatureCelsius')){$baseline[$metric]=New-NfbMeasurement $metric @(100,100,100,100,100) 'Mock paired qualification' Simulated;$after[$metric]=New-NfbMeasurement $metric @(80,80,80,80,80) 'Mock paired qualification' Simulated}
 $r=Compare-NfbQualificationMeasurements Power $baseline $after $true;Assert ($r.Status -eq 'ReviewCandidate' -and -not $r.ProductionQualified -and -not $r.PerformanceVerified)
 Assert ((Compare-NfbQualificationMeasurements Power $baseline $after $false).Status -eq 'RejectedRegression')
 $after.PowerWatts=New-NfbMeasurement PowerWatts @(120,120,120,120,120) 'Mock paired qualification' Simulated;Assert ((Compare-NfbQualificationMeasurements Power $baseline $after $true).Status -eq 'RejectedRegression')
 $after.PowerWatts=$baseline.PowerWatts;Assert ((Compare-NfbQualificationMeasurements Power $baseline $after $true).Status -eq 'Inconclusive')
 $after.Remove('TemperatureCelsius');Assert ((Compare-NfbQualificationMeasurements Power $baseline $after $true).Status -eq 'Inconclusive')
}
Check 'Measurement metric substitution and unmatched environments cannot bypass paired rules' {
 $b=@{StorageMilliseconds=(New-NfbMeasurement StorageMilliseconds @(100,100,100,100,100) 'A' Simulated);CpuMilliseconds=(New-NfbMeasurement CpuMilliseconds @(100,100,100,100,100) 'A' Simulated)};$after=$b.Clone()
 $after.StorageMilliseconds=New-NfbMeasurement NetworkMilliseconds @(80,80,80,80,80) 'A' Simulated;Rejects {Compare-NfbQualificationMeasurements Storage $b $after $true}
 $after.StorageMilliseconds=New-NfbMeasurement StorageMilliseconds @(80,80,80,80,80) 'B' Simulated;Rejects {Compare-NfbQualificationMeasurements Storage $b $after $true}
}
$failed=@($results | Where-Object Result -eq FAIL)
$report=@{Schema='nfb-power-responsiveness-tests-v1';Passed=$results.Count-$failed.Count;Failed=$failed.Count;HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();Scope='Isolated mocked OS mutation, compatibility, policy and diagnostic providers; real repository-local durable journals and locks. No native mutation, installer execution, task registration, real performance benefit or Windows qualification.';Tests=$results.ToArray();SourceFingerprints=@(foreach($p in @('Contracts.ps1','Recovery.ps1','Governor.ps1','Engine.ps1','Tests/Test-PowerResponsiveness.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p)).Hash}})}
$null=Write-AtomicJson (Join-Path $root 'TestResults/power-responsiveness-latest.json') $report
Write-Host "Power and responsiveness: $($report.Passed) passed, $($report.Failed) failed"
if($failed.Count){exit 1}
