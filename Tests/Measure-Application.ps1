#Requires -Version 5.1
# Read-only application observations; no optimization, workload benchmark or policy change.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Split-Path $PSScriptRoot -Parent
$startup=[Diagnostics.Stopwatch]::StartNew()
foreach($module in @('Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1')){. (Join-Path $root $module)}
$out=Join-Path $root ('TestResults\Application-Observation-'+[Guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($out)
$script:Const.BasePath=$out;$script:State.Paths.SettingsPath=Join-Path $out 'unused-settings.json';$script:State.Paths.LogPath=$null;$script:State.Paths.JsonLogPath=$null;$script:State.Runtime.RecoveryRoot=$out
$form=$null
try {
 $before=Get-NfbProcessObservation
 $form=Show-GuiMenu -BuildOnly;$startup.Stop()
 $form.CreateControl()
 $tabs=@('Dashboard','Performance','Stability','Gaming','Memory','Storage','Network','Advanced','Logs')
 foreach($tab in $tabs){Switch-Tab $tab}
 $samples=@(for($i=0;$i -lt 5;$i++){$w=[Diagnostics.Stopwatch]::StartNew();foreach($tab in $tabs){Switch-Tab $tab};[Windows.Forms.Application]::DoEvents();$w.Stop();$w.Elapsed.TotalMilliseconds})
 $null=Start-NfbHardwareScan;$scan=[Diagnostics.Stopwatch]::StartNew();$last=0.0;$maxGap=0.0;$ticks=0
 do {
   [Windows.Forms.Application]::DoEvents();$now=$scan.Elapsed.TotalMilliseconds;$maxGap=[Math]::Max($maxGap,$now-$last);$last=$now;$ticks++
   $result=Receive-NfbHardwareScan
   if($scan.Elapsed.TotalSeconds -ge 30){throw 'Read-only scan did not finish cancellation within observation bound.'}
   if($result.Status -eq 'Pending'){Start-Sleep -Milliseconds 20}
 } while($result.Status -eq 'Pending')
 $scan.Stop()
 if($result.Status -eq 'Completed'){$null=Invoke-SystemScan -Snapshot $result.Snapshot}
 $after=Get-NfbProcessObservation
 $report=@{Schema='nfb-application-observation-v1';Status='PASS';HostVersion=$PSVersionTable.PSVersion.ToString();GitRevision=(& git rev-parse HEAD | Out-String).Trim();Scope='One host process, real cached WinForms controls and read-only CIM runspace. Startup excludes host process launch and modal onboarding; event-pump gap is a proxy, not human input latency. No optimization benefit or representative hardware qualification.';StartupModulesAndConstructionMilliseconds=$startup.Elapsed.TotalMilliseconds;CachedNineTabRoundTrip=(New-NfbMeasurement UiDispatchMilliseconds $samples 'Current host; warmed nine-tab controls; five round trips' Observed);HardwareScanStatus=$result.Status;ScanWallMilliseconds=$scan.Elapsed.TotalMilliseconds;MaxEventPumpGapMilliseconds=$maxGap;EventPumpIterations=$ticks;Before=$before;After=$after;CpuDeltaMilliseconds=$after.CpuMilliseconds-$before.CpuMilliseconds;WorkerRemaining=($null -ne $script:NfbScanWorker);SourceFingerprints=@(Get-ChildItem $root -File -Filter '*.ps1' | ForEach-Object {@{Path=$_.Name;SHA256=(Get-FileHash $_.FullName).Hash}})}
 if($result.Status -eq 'Completed'){$report.Hardware=$result.Snapshot}
 $null=Write-AtomicJson (Join-Path $root 'TestResults/application-observation-latest.json') $report
 Write-Host ('Observed: startup '+[Math]::Round($report.StartupModulesAndConstructionMilliseconds)+' ms; scan '+[Math]::Round($report.ScanWallMilliseconds)+' ms ('+$result.Status+'); event-pump gap '+[Math]::Round($maxGap)+' ms; process private '+[Math]::Round($after.PrivateBytes/1MB)+' MiB. No optimization performance claim.')
} finally {Stop-LiveMetrics;if($form){$form.Dispose()}}
