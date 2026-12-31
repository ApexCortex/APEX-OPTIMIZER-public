#Requires -Version 5.1
param([ValidateSet('Before','After')][string]$Phase='Before')
# Read-only decomposition of the event-pump proxy; no settings or workloads change.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Split-Path $PSScriptRoot -Parent
foreach($module in @('Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1')){. (Join-Path $root $module)}
$script:State.Paths.LogPath=$null;$script:State.Paths.JsonLogPath=$null
$form=Show-GuiMenu -BuildOnly;$form.CreateControl();$runs=@()
try {
 for($trial=0;$trial -lt 5;$trial++){
  $before=Get-NfbProcessObservation;$gc=@(0..2 | ForEach-Object {[GC]::CollectionCount($_)})
  $null=Start-NfbHardwareScan;$clock=[Diagnostics.Stopwatch]::StartNew();$last=0.0;$gap=0.0;$pump=0.0;$receive=0.0;$sleep=0.0
  do {
   $now=$clock.Elapsed.TotalMilliseconds;$gap=[Math]::Max($gap,$now-$last);$last=$now
   $w=[Diagnostics.Stopwatch]::StartNew();[Windows.Forms.Application]::DoEvents();$pump=[Math]::Max($pump,$w.Elapsed.TotalMilliseconds)
   $w.Restart();$r=Receive-NfbHardwareScan;$receive=[Math]::Max($receive,$w.Elapsed.TotalMilliseconds)
   if($clock.Elapsed.TotalSeconds -gt 30){throw 'Observation deadline exceeded.'}
   if($r.Status -eq 'Pending'){$w.Restart();Start-Sleep -Milliseconds 20;$sleep=[Math]::Max($sleep,$w.Elapsed.TotalMilliseconds)}
  }while($r.Status -eq 'Pending')
  if($r.Status -ne 'Completed'){throw ('Scan observation failed: '+$r.Status)}
  $after=Get-NfbProcessObservation
  $runs+=@{Trial=$trial;ScanMilliseconds=$clock.Elapsed.TotalMilliseconds;MaxGapMilliseconds=$gap;MaxDoEventsMilliseconds=$pump;MaxReceiveMilliseconds=$receive;MaxRequested20msSleepMilliseconds=$sleep;GcCollections=@(0..2 | ForEach-Object {[GC]::CollectionCount($_)-$gc[$_]});CpuMilliseconds=$after.CpuMilliseconds-$before.CpuMilliseconds;After=$after;WorkerRemaining=($null -ne $script:NfbScanWorker)}
 }
 $report=@{Schema='nfb-scan-observation-v1';Status='PASS';Phase=$Phase;HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();Runs=$runs;Scope='Five sequential read-only scans; proxy includes requested sleep, host dispatch, scheduler and GC. No causal attribution from correlation, human-input latency, startup process-launch measurement or optimization benefit.';SourceFingerprints=@('Engine.ps1','GUI.ps1','Tests/Measure-ScanResponsiveness.ps1' | ForEach-Object {@{Path=$_;SHA256=(Get-FileHash (Join-Path $root $_)).Hash}})}
 $name='scan-observation-'+$Phase.ToLowerInvariant()+'-'+$(if($PSVersionTable.PSVersion.Major -eq 5){'windows-powershell'}else{'powershell7'})+'.json'
 $null=Write-AtomicJson (Join-Path $root ('TestResults/'+$name)) $report
 Write-Host ($name+': gaps '+(($runs.MaxGapMilliseconds | ForEach-Object {[Math]::Round($_,1)}) -join ', ')+' ms')
}finally{Stop-LiveMetrics;$form.Dispose()}
