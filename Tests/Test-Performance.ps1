#Requires -Version 5.1
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Split-Path $PSScriptRoot -Parent
foreach($module in @('Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1')){. (Join-Path $root $module)}
$out=Join-Path $root ('TestResults\Performance-'+[Guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($out)
$script:State.Runtime.RecoveryRoot=$out;$script:State.Paths.LogPath=$null;$script:State.Paths.JsonLogPath=$null
$results=New-Object 'Collections.Generic.List[object]'
function Assert([bool]$Value,[string]$Message='Assertion failed'){if(-not $Value){throw $Message}}
function Rejects([scriptblock]$Body){$bad=$false;try{& $Body | Out-Null}catch{$bad=$true};Assert $bad}
function Check([string]$Name,[scriptblock]$Body){try{& $Body;$results.Add(@{Name=$Name;Result='PASS'});Write-Host "PASS $Name"}catch{$results.Add(@{Name=$Name;Result='FAIL';Detail=$_.Exception.Message;Location=$_.ScriptStackTrace});Write-Host "FAIL $Name : $($_.Exception.Message)"}}
$realEligibility=${function:Get-NfbEligibility};$realSnapshot=${function:Get-NfbHardwareSnapshot}
function Get-NfbIdentity {'S-1-5-21-0-0-0-1001'}
function Get-NfbPolicyObservation {param($Contract) @{Status=$script:policy}}
function Read-NfbRegistryState {param($Resource) if($script:registry.ContainsKey($Resource.Name)){return $script:registry[$Resource.Name]};return @{Exists=$false;Kind=$null;Value=$null}}
function Write-NfbRegistryState {param($Resource,$State) $script:writes++;if($script:failWrite -and $script:writes -eq 2){throw 'Injected second write failure'};if($State.Exists){$script:registry[$Resource.Name]=$State}else{$script:registry.Remove($Resource.Name)}}
function Reset-Contract {
    $script:State.Runtime.RecoveryRoot=Join-Path $out ([Guid]::NewGuid().ToString('N'))
    $script:registry=@{StartupBoostEnabled=@{Exists=$true;Kind='DWord';Value=1}};$script:writes=0;$script:failWrite=$false;$script:policy='Unmanaged'
}
Check 'New Edge contract remains unavailable in normal application and automatic execution' {
 Assert (-not (Get-NfbEligibility DisableEdgePrelaunch).Eligible)
 Assert (-not (Get-NfbContract DisableEdgePrelaunch).AutomaticEligible)
 $p=Get-NfbWorkloadPlan Gaming $null @('DisableEdgePrelaunch');Assert ($p.OrderedIds.Count -eq 0 -and -not $p.AutomaticSelection)
}
# Only the isolated harness replaces eligibility; no runtime bypass switch exists.
function Get-NfbEligibility {param($Id) @{Eligible=$true;Reason='Isolated mock contract testing only'}}
Check 'Edge captures exact DWORD and absent originals, skips desired values and verifies exact restoration' {
 Reset-Contract;$c=Get-NfbContract DisableEdgePrelaunch;$preview=@(Get-DryRunItems @($c.Id))[0]
 Assert ($preview.Available -and $preview.Baseline[0].Original.Value -eq 1 -and -not $preview.Baseline[1].Original.Exists)
 $r=Invoke-TweakOperation $c.Id -ApprovedBaseline $preview.Baseline;Assert ($r.Status -eq 'Applied' -and $script:writes -eq 2)
 Assert ((Test-NfbManualResult $c.Id).Status -eq 'Verified')
 $null=Invoke-TweakOperation $c.Id;Assert ($script:writes -eq 2)
 Assert ((Restore-TweakCore $c.Id).Status -eq 'Restored')
 Assert ($script:registry.StartupBoostEnabled.Value -eq 1 -and -not $script:registry.ContainsKey('BackgroundModeEnabled'))
}
Check 'Edge requires authoritative unmanaged policy and rejects unknown managed or contradictory observations' {
 foreach($policy in @('Unknown','Unavailable','Managed','Contradictory')){Reset-Contract;$script:policy=$policy;Assert ((Invoke-TweakOperation DisableEdgePrelaunch).Status -eq 'Failed');Assert ($script:writes -eq 0)}
}
Check 'Edge failed second write rolls back originals without replacing absent values with defaults' {
 Reset-Contract;$script:failWrite=$true;$r=Invoke-TweakOperation DisableEdgePrelaunch
 Assert ($r.Status -eq 'Failed' -and (Read-NfbJournal DisableEdgePrelaunch).State -eq 'Restored')
 Assert ($script:registry.StartupBoostEnabled.Value -eq 1 -and -not $script:registry.ContainsKey('BackgroundModeEnabled'))
}
Check 'Edge restoration refuses external drift and tampered journal resources' {
 Reset-Contract;$null=Invoke-TweakOperation DisableEdgePrelaunch;$script:registry.StartupBoostEnabled=@{Exists=$true;Kind='DWord';Value=9}
 $before=$script:writes;Assert ((Restore-TweakCore DisableEdgePrelaunch).Status -eq 'Failed' -and $script:writes -eq $before)
 $j=Read-NfbJournal DisableEdgePrelaunch;$j.Entries[0].Resource.Sub='Software\Unauthorized';Rejects {Save-NfbJournal $j};Assert ($script:writes -eq $before)
}
Check 'Edge interrupted journal rejects reapplication and preserves exact recovery record' {
 Reset-Contract;$null=Invoke-TweakOperation DisableEdgePrelaunch;$j=Read-NfbJournal DisableEdgePrelaunch;$j.State='Applying';Save-NfbJournal $j
 $before=$script:writes;Assert ((Invoke-TweakOperation DisableEdgePrelaunch).Status -eq 'Failed' -and $script:writes -eq $before)
 Assert ((Restore-TweakCore DisableEdgePrelaunch).Status -eq 'Restored')
}
Set-Item function:script:Get-NfbEligibility $realEligibility
$script:hardwareFailure=$false
function Read-NfbTrimNotifications {@{NTFS='UNKNOWN';ReFS='UNKNOWN';DeviceTrimSupport='UNKNOWN'}}
function Read-NfbSystemPowerStatus {@{Source='UNKNOWN';BatteryPercent=$null}}
function Read-NfbProcessorTopology {@{Status='UNKNOWN';Source='MockUnavailable';HybridCoreLayout='UNKNOWN';NUMANodes='UNKNOWN';EfficiencyClasses=@();ProcessorGroups=@()}}
function Invoke-CimMethod {param($Namespace,$ClassName,$MethodName,$OperationTimeoutSec) throw 'Unavailable mock compression provider'}
function Get-CimInstance {param($ClassName,$Namespace,$Filter,$OperationTimeoutSec)
 if($script:hardwareFailure){throw 'Injected unavailable provider'}
 switch($ClassName){
 'Win32_ComputerSystem' {[pscustomobject]@{TotalPhysicalMemory=32GB}}
 'Win32_Processor' {[pscustomobject]@{Name='Intel fixture';Manufacturer='GenuineIntel';NumberOfCores=6;NumberOfLogicalProcessors=12;SocketDesignation='Socket 0'};[pscustomobject]@{Name='AMD fixture';Manufacturer='AuthenticAMD';NumberOfCores=8;NumberOfLogicalProcessors=16;SocketDesignation='Socket 1'}}
 'Win32_OperatingSystem' {[pscustomobject]@{Caption='Windows fixture';BuildNumber='26100';OperatingSystemSKU=48}}
 'Win32_PhysicalMemory' {[pscustomobject]@{Capacity=16GB;Speed=3200;ConfiguredClockSpeed=3000;DeviceLocator='DIMM 0'}}
 'Win32_VideoController' {[pscustomobject]@{Name='Intel graphics';AdapterRAM=1GB;DriverVersion='1';PNPDeviceID='GPU-1'};[pscustomobject]@{Name='AMD graphics';AdapterRAM=2GB;DriverVersion='2';PNPDeviceID='GPU-2'}}
 'MSFT_PhysicalDisk' {[pscustomobject]@{BusType=17;MediaType=4;FriendlyName='NVMe'};[pscustomobject]@{BusType=11;MediaType=4;FriendlyName='SATA SSD'};[pscustomobject]@{BusType=11;MediaType=3;FriendlyName='HDD'}}
 'Win32_SystemEnclosure' {[pscustomobject]@{ChassisTypes=@(3)}}
 'Win32_NetworkAdapter' {[pscustomobject]@{Name='Ethernet';NetConnectionStatus=2;Speed=1000000000;PNPDeviceID='NET-1'}}
 'Win32_PnPSignedDriver' {[pscustomobject]@{DeviceID='NET-1';DriverVersion='1.2';DriverProviderName='Fixture';IsSigned=$true}}
 }
}
Check 'Intel AMD topology, memory speed, Windows edition and desktop are observed without inventing advanced capabilities' {
 $s=Get-NfbHardwareSnapshot;Assert ($s.Machine.Cores -eq 28 -and $s.Machine.DeviceType -eq 'Desktop' -and $s.Machine.RAM -eq 32)
 Assert ($s.Details.Processors[0].Vendor -eq 'GenuineIntel' -and $s.Details.Processors[1].PhysicalCores -eq 8)
 Assert ($s.Details.Memory[0].ConfiguredClockMHz -eq 3000 -and $s.Details.WindowsEdition -eq 48 -and $s.Details.Processors[0].HybridCoreLayout -eq 'UNKNOWN')
 Assert ($s.Details.PolicyRestrictions -eq 'UNKNOWN' -and $s.Details.PowerCapabilities -eq 'UNKNOWN')
}
Check 'Per-device NVMe SATA SSD HDD graphics network and driver identities preserve unknown capability boundaries' {
 $s=Get-NfbHardwareSnapshot;Assert ($s.Machine.StorageType -eq 'Mixed' -and $s.Details.Storage[1].Interface -eq 'SATA' -and $s.Details.Storage[2].Type -eq 'HDD')
 Assert ($s.Details.Graphics.Count -eq 2 -and $s.Details.Graphics[0].Role -eq 'UNKNOWN' -and $null -eq $s.Details.Graphics[1].DedicatedMemoryBytes)
 Assert ($s.Details.Network[0].DeviceId -eq 'NET-1' -and $s.Details.Drivers[0].Version -eq '1.2')
}
Check 'Unavailable providers clear observations without retaining stale capabilities' {
 $script:hardwareFailure=$true;$s=Get-NfbHardwareSnapshot;$script:hardwareFailure=$false
 Assert ($s.Machine.Cores -eq 0 -and $s.Machine.StorageType -eq 'Unknown' -and $s.Machine.DeviceType -eq 'Unknown')
 $script:State.Machine.CPU='stale';$script:TotalRamMB=123;Clear-NfbHardwareObservations;Assert ($script:State.Machine.CPU -eq '' -and $script:TotalRamMB -eq 0 -and -not $script:State.Gui.SystemLoaded)
}
Check 'Exhausted query budget skips the adapter and laptop evidence does not override conflicting desktop evidence' {
 $mock=${function:Get-CimInstance};$script:queryCalls=0
 try {
  function script:Get-CimInstance {param($ClassName,$Namespace,$Filter,$OperationTimeoutSec) $script:queryCalls++;if($ClassName -eq 'Win32_Battery'){[pscustomobject]@{Name='Battery'}}elseif($ClassName -eq 'Win32_SystemEnclosure'){[pscustomobject]@{ChassisTypes=@(9)}}}
  $w=[Diagnostics.Stopwatch]::StartNew();$null=Invoke-NfbHardwareQuery Win32_Processor $w -BudgetSeconds 0;Assert ($script:queryCalls -eq 0)
  $s=Get-NfbHardwareSnapshot;Assert ($s.Machine.DeviceType -eq 'Laptop' -and $s.Machine.IsLaptop)
  function script:Get-CimInstance {param($ClassName,$Namespace,$Filter,$OperationTimeoutSec) if($ClassName -eq 'Win32_Battery'){[pscustomobject]@{Name='Battery'}}elseif($ClassName -eq 'Win32_SystemEnclosure'){[pscustomobject]@{ChassisTypes=@(3,9)}}}
  Assert ((Get-NfbHardwareSnapshot).Machine.DeviceType -eq 'Unknown')
 } finally {Set-Item function:script:Get-CimInstance $mock}
}
Check 'Paired comparison detects improvement candidates regressions and variability without qualification' {
 $b=New-NfbMeasurement FrameMilliseconds @(100,100,100,100,100) 'fixture-A' Simulated
 $a=New-NfbMeasurement FrameMilliseconds @(90,90,90,90,90) 'fixture-A' Simulated
 $c=Compare-NfbMeasurement $b $a;Assert ($c.Status -eq 'ImprovementCandidate' -and -not $c.ProductionQualified)
 $a.Samples=@(110,110,110,110,110);Assert ((Compare-NfbMeasurement $b $a).Status -eq 'Regression')
 $a.Samples=@(1,180,1,180,1);Assert ((Compare-NfbMeasurement $b $a).Status -eq 'Inconclusive')
}
Check 'Invalid missing non-comparable and forged summary measurements cannot claim improvement' {
 Rejects {New-NfbMeasurement FrameMilliseconds @(1,2) 'fixture'}
 Rejects {New-NfbMeasurement FrameMilliseconds @(1,2,3,4,[double]::NaN) 'fixture'}
 $b=New-NfbMeasurement FrameMilliseconds @(100,100,100,100,100) 'A';$a=New-NfbMeasurement FrameMilliseconds @(100,100,100,100,100) 'B'
 Rejects {Compare-NfbMeasurement $b $a};$a.Context='A';$a.Mean=1;Assert ((Compare-NfbMeasurement $b $a).Status -eq 'Inconclusive')
}
Check 'All four workload intents use explicit selection and preserve candidate and legacy qualification gates' {
 foreach($profile in @('Everyday','Gaming','Sustainable','Latency')){$p=Get-NfbWorkloadPlan $profile $null @('DisablePhoneLink','EnableHAGS','DisableEdgePrelaunch');Assert ($p.OrderedIds.Count -eq 1 -and $p.Blocked.Count -eq 2 -and -not $p.AutomaticSelection)}
}
Check 'Workload intent survives selection profile import and unknown intents reject without selecting settings' {
 $script:State.Gui['WorkloadIntent']='Latency';$script:State.Machine.Profile='Gaming'
 $p=New-NfbSelectionProfile;Assert ($p.WorkloadIntent -eq 'Latency')
 $p.WorkloadIntent='Sustainable';$null=Import-NfbSelectionProfile $p;Assert ($script:State.Gui.WorkloadIntent -eq 'Sustainable')
 $p.WorkloadIntent='unqualified';Rejects {Import-NfbSelectionProfile $p};Assert ($script:State.Gui.WorkloadIntent -eq 'Sustainable')
}
Check 'Every reviewed quarantined operation has a distinct source-bound decision and remains ineligible' {
 $review=Get-Content (Join-Path $root 'Tests/Optimization_Review.json') -Raw | ConvertFrom-Json
 $legacy=@($script:TweakMap.Keys | Where-Object {$_ -notin @('DisablePhoneLink','DisableTeamsAutoStart','DisableOneDriveAutostart')})
 Assert ($review.Operations.Count -eq 69 -and (@($review.Operations.Id | Sort-Object) -join '|') -ceq (@($legacy | Sort-Object) -join '|'))
 $t=$null;$e=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root Engine.ps1),[ref]$t,[ref]$e)
 foreach($row in $review.Operations){$name='Tweak-'+$row.Id;$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true);$sha=[Security.Cryptography.SHA256]::Create();try{$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fn.Extent.Text))).Replace('-','')}finally{$sha.Dispose()};Assert ($hash -ceq $row.HandlerSHA256 -and $row.Disposition -eq 'QUARANTINED' -and -not $row.WindowsQualified -and -not (Get-NfbEligibility $row.Id).Eligible)}
}
Check 'Workload selector preserves all choices without applying or selecting unreviewed operations' {
 $panel=New-LogsTab
 try {$combo=$panel.Controls.Find('WorkloadIntent',$true)[0];Assert ($combo.Items.Count -eq 4);$before=@(Get-SelectedTweakIds) -join '|';$combo.SelectedIndex=3;Assert ($script:State.Gui.WorkloadIntent -eq 'Latency' -and (@(Get-SelectedTweakIds) -join '|') -ceq $before)}finally{$panel.Dispose()}
}
function Wait-Worker {
 $watch=[Diagnostics.Stopwatch]::StartNew()
 do {$r=Receive-NfbHardwareScan;if($r.Status -ne 'Pending'){return $r};Start-Sleep -Milliseconds 25}while($watch.Elapsed.TotalSeconds -lt 10)
 throw 'Worker did not finish within test bound.'
}
Check 'Detached runspace does not block GUI dispatch or share state and overlapping scans are rejected' {
 function script:Get-NfbHardwareSnapshot {Start-Sleep -Milliseconds 600;@{Schema='nfb-hardware-v1';Machine=@{CPU='detached'};Details=@{}}}
 $original=$script:State.Machine.CPU;$watch=[Diagnostics.Stopwatch]::StartNew();Assert (Start-NfbHardwareScan);$dispatch=$watch.Elapsed.TotalMilliseconds
 Assert (-not (Start-NfbHardwareScan));Assert ($script:State.Machine.CPU -ceq $original)
 [Windows.Forms.Application]::DoEvents();Assert ($dispatch -lt 1500)
 $r=Wait-Worker;Assert ($r.Status -eq 'Completed' -and $r.Snapshot.Machine.CPU -eq 'detached' -and $null -eq $script:NfbScanWorker)
}
Check 'Failed and cancelled workers discard partial data and release execution ownership' {
 function script:Get-NfbHardwareSnapshot {throw 'Injected worker error'}
 $null=Start-NfbHardwareScan;Assert ((Wait-Worker).Status -eq 'Failed')
 function script:Get-NfbHardwareSnapshot {Start-Sleep -Seconds 5;@{Schema='nfb-hardware-v1'}}
 $null=Start-NfbHardwareScan;Stop-NfbHardwareScan;Assert ((Wait-Worker).Status -eq 'Cancelled');Assert ($null -eq $script:NfbScanWorker)
}
Check 'Worker deadline requests asynchronous cancellation without accepting incomplete hardware data' {
 function script:Get-NfbHardwareSnapshot {Start-Sleep -Seconds 5;@{Schema='nfb-hardware-v1'}}
 $null=Start-NfbHardwareScan;$script:NfbScanWorker.Watch=@{Elapsed=[TimeSpan]::FromSeconds(21)}
 Assert ((Wait-Worker).Status -eq 'Cancelled')
}
Check 'GUI timer adopts a detached snapshot on its thread and metrics restart preserves the active scan' {
 function script:Get-NfbHardwareSnapshot {
  Start-Sleep -Milliseconds 600
  @{Schema='nfb-hardware-v1';Machine=@{CPU='Detached GUI fixture';Cores=4;RAM=8;OS='Fixture';Build=26100;GPU='';VRAM=0;StorageFree=10;StorageTotal=100;HasSSD=$null;StorageType='Unknown';DeviceType='Unknown';IsLaptop=$null;PowerPlan='Unknown';SecureBoot=$null;BitLockerEnabled=$null;NetworkAdapters=@()};Details=@{Processors=@();Storage=@();Graphics=@()};DurationMilliseconds=600;Completeness='Fixture'}
 }
 $script:Const.BasePath=$out;$script:State.Paths.SettingsPath=Join-Path $out 'unused-settings.json';$form=Show-GuiMenu -BuildOnly
 try {
  $form.ShowInTaskbar=$false;$form.StartPosition=[Windows.Forms.FormStartPosition]::Manual;$form.Location=New-Object Drawing.Point(-20000,-20000);$form.Show();[Windows.Forms.Application]::DoEvents()
  $timer=$script:GuiControls.ScanTimer;Assert ($null -ne $timer)
  Start-LiveMetrics;Assert ([object]::ReferenceEquals($timer,$script:GuiControls.ScanTimer) -and -not $script:NfbScanWorker.Cancelled)
  $w=[Diagnostics.Stopwatch]::StartNew()
  do {[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 10}while($script:NfbScanWorker -and $w.Elapsed.TotalSeconds -lt 5)
  Assert ($script:State.Machine.CPU -eq 'Detached GUI fixture' -and $null -eq $script:NfbScanWorker -and $null -eq $script:GuiControls.ScanTimer)
 }finally{Stop-LiveMetrics;$form.Close();$form.Dispose()}
}
Set-Item function:script:Get-NfbHardwareSnapshot $realSnapshot
Check 'Read-only process diagnostics expose actual counters without performing a workload' {
 $p=Get-NfbProcessObservation;Assert ($p.CpuMilliseconds -ge 0 -and $p.WorkingSetBytes -gt 0 -and $p.PrivateBytes -gt 0)
}
$failed=@($results | Where-Object Result -eq FAIL)
$report=@{Schema='nfb-performance-tests-v1';Passed=$results.Count-$failed.Count;Failed=$failed.Count;HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();Scope='Mocked registry/policy/CIM with real local journals; actual detached runspaces and WinForms dispatch. Simulated benchmark samples. No Windows mutation, workload benchmark or qualification.';Tests=$results.ToArray();SourceFingerprints=@(foreach($p in @('Engine.ps1','Contracts.ps1','Governor.ps1','Recovery.ps1','GUI.ps1','Tests/Test-Performance.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p)).Hash}})}
$null=Write-AtomicJson (Join-Path $root 'TestResults/performance-latest.json') $report
Write-Host "Performance results: $($report.Passed) passed, $($report.Failed) failed"
if($failed.Count){exit 1}
