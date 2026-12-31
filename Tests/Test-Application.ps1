#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$root=Split-Path $PSScriptRoot -Parent
$testRoot=Join-Path $root ('TestResults\Application-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($testRoot)
foreach($module in @('Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Security.ps1','Ownership.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1')){. (Join-Path $root $module)}
function Read-NfbTrimNotifications {@{NTFS='UNKNOWN';ReFS='UNKNOWN';DeviceTrimSupport='UNKNOWN'}}
function Read-NfbSystemPowerStatus {@{Source='UNKNOWN';BatteryPercent=$null}}
function Invoke-CimMethod {param($Namespace,$ClassName,$MethodName,$OperationTimeoutSec) throw 'Unavailable mock compression provider'}
$script:Const.BasePath=$testRoot;$script:State.Paths.SettingsPath=Join-Path $testRoot 'settings.json'
$script:State.Paths.LogPath=$null;$script:State.Paths.JsonLogPath=$null
$results=New-Object 'Collections.Generic.List[object]'
function Assert([bool]$Value,[string]$Message='Assertion failed'){if(-not $Value){throw $Message}}
function Rejects([scriptblock]$Body){$rejected=$false;try{& $Body | Out-Null}catch{$rejected=$true};Assert $rejected 'Expected rejection'}
function Check([string]$Name,[scriptblock]$Body){try{Reset; & $Body;$results.Add(@{Name=$Name;Result='PASS'});Write-Host "PASS $Name"}catch{$results.Add(@{Name=$Name;Result='FAIL';Detail=$_.Exception.Message;Location=$_.ScriptStackTrace});Write-Host "FAIL $Name : $($_.Exception.Message)"}}
function Get-NfbIdentity {'S-1-5-21-0-0-0-1001'}
function Get-NfbPolicyObservation {param($Contract) return @{Status=$script:policy;Reason='Injected observation'}}
function Read-NfbRegistryState {param($Resource)
 if($script:registry.ContainsKey($Resource.Name)){return ($script:registry[$Resource.Name] | ConvertTo-Json -Depth 8 | ConvertFrom-Json)}
 return @{Exists=$false;Kind=$null;Value=$null}
}
function Write-NfbRegistryState {param($Resource,$Value)
 $script:writes++;if($Value.Exists){$script:registry[$Resource.Name]=$Value}else{$script:registry.Remove($Resource.Name)}
}
function Reset {
 Initialize-NfbCatalogSafety
 foreach($category in $script:TweakCatalog.Keys){foreach($item in $script:TweakCatalog[$category]){$item.Status='Idle'}}
 $script:State.Runtime.RecoveryRoot=Join-Path $testRoot ([Guid]::NewGuid().ToString('N'))
 $script:registry=@{PhoneLink=@{Exists=$true;Kind='String';Value='inert-phone.exe'};YourPhone=@{Exists=$true;Kind='String';Value='inert-old-phone.exe'}}
 $script:writes=0;$script:policy='Unavailable';$script:State.Gui.Remove('SelectedProfile')
}
function PhonePreview {@(Get-DryRunItems @('DisablePhoneLink'))[0]}
Check 'All 72 catalog entries remain visible with only three supported manual preferences' {
 $count=0;$eligible=0
 foreach($category in $script:TweakCatalog.Keys){foreach($item in $script:TweakCatalog[$category]){$count++;if((Get-NfbEligibility $item.Name).Eligible){$eligible++};Assert (-not $item.AutomaticEligible)}}
 Assert ($count -eq 72 -and $eligible -eq 3)
}
Check 'Unavailable cards and detail actions cannot select or apply legacy operations' {
 $item=Find-TweakById RemoveXbox;$card=New-TweakCard $item
 $detail=Show-TweakDetailDialog $item -BuildOnly
 try {Assert (-not $card.Controls.Find('Select_RemoveXbox',$true)[0].Enabled);Assert (-not $detail.Controls.Find('DetailApply',$true)[0].Enabled);Assert (-not $detail.Controls.Find('DetailSelect',$true)[0].Enabled)}finally{$card.Dispose();$detail.Dispose()}
 Assert ($script:writes -eq 0)
}
Check 'Read-only preview includes exact baselines and blocks unavailable or managed operations' {
 $p=PhonePreview;Assert ($p.Available -and $p.Baseline.Count -eq 2 -and $p.Baseline[0].Original.Value -ceq 'inert-phone.exe')
 $script:policy='Managed';Assert (-not (PhonePreview).Available)
 $blocked=@(Get-DryRunItems @('RemoveXbox'));$form=Show-DryRunDialog @{TotalCount=1;Items=$blocked} -BuildOnly
 try{Assert (-not $form.Controls.Find('PreviewApply',$true)[0].Enabled)}finally{$form.Dispose()}
 Assert ($script:writes -eq 0)
}
Check 'A changed original after preview is rejected before any write' {
 $p=PhonePreview;$script:registry.PhoneLink.Value='external-user-change.exe'
 $r=Invoke-ApplyCore @('DisablePhoneLink') -ReviewedBaselines @{DisablePhoneLink=$p.Baseline}
 Assert ($r.Failed -eq 1 -and $script:writes -eq 0 -and $script:registry.PhoneLink.Value -eq 'external-user-change.exe')
}
Check 'Missing reviewed approval cannot add another operation to the preview' {
 $r=Invoke-ApplyCore @('DisablePhoneLink') -ReviewedBaselines @{}
 Assert ($r.Skipped -eq 1 -and $script:writes -eq 0)
}
Check 'Reviewed apply verifies results and rehydrates ownership from durable journals after restart' {
 $p=PhonePreview;$r=Invoke-ApplyCore @('DisablePhoneLink') -ReviewedBaselines @{DisablePhoneLink=$p.Baseline}
 Assert ($r.Applied -eq 1 -and $script:writes -eq 2)
 Assert ((Test-NfbManualResult DisablePhoneLink).Status -eq 'Verified')
 Initialize-NfbCatalogSafety;Sync-NfbManualCatalogState
 Assert ((Find-TweakById DisablePhoneLink).Status -eq 'Applied')
}
Check 'Read-back detects drift while preserving originals and refusing restoration over user changes' {
 $p=PhonePreview;$null=Invoke-ApplyCore @('DisablePhoneLink') -ReviewedBaselines @{DisablePhoneLink=$p.Baseline}
 $before=$script:writes;$script:registry.PhoneLink=@{Exists=$true;Kind='String';Value='external-change.exe'}
 Assert ((Test-NfbManualResult DisablePhoneLink).Status -eq 'Drift')
 Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed' -and $script:writes -eq $before)
 Assert ((Read-NfbJournal DisablePhoneLink).Entries[0].Original.Value -ceq 'inert-phone.exe')
}
Check 'Supported restoration returns exact originals and independently verifies them' {
 $p=PhonePreview;$null=Invoke-ApplyCore @('DisablePhoneLink') -ReviewedBaselines @{DisablePhoneLink=$p.Baseline}
 Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Restored')
 $r=Test-NfbManualResult DisablePhoneLink;Assert ($r.Status -eq 'Verified' -and $r.JournalState -eq 'Restored')
 Assert ($script:registry.PhoneLink.Value -ceq 'inert-phone.exe')
}
Check 'Absent journals cannot infer ownership from matching Windows values' {
 $script:registry.Clear();Assert ((Test-NfbManualResult DisablePhoneLink).Status -eq 'NoBackup')
 Assert ($script:writes -eq 0)
}
Check 'Versioned selection profiles round-trip without settings changes or startup authorization' {
 $t=Find-TweakById DisablePhoneLink;$t.Selected=$true
 $script:State.Machine.Profile='Gaming';$p=New-NfbSelectionProfile
 $path=Join-Path $testRoot 'profile.json';Assert (Write-AtomicJson $path $p)
 $t.Selected=$false;$result=Import-NfbSelectionProfile (Read-NfbBoundedJson $path)
 Assert ($t.Selected -and $result.Applied -eq 0 -and -not $result.StartupApproved -and $script:writes -eq 0)
 Assert ((New-NfbSelectionProfile).Profile -eq 'Gaming')
}
Check 'Foreign, stale, duplicate and unsupported profiles reject before selection changes' {
 $t=Find-TweakById DisablePhoneLink;$t.Selected=$true;$script:State.Machine.Profile='Office'
 $p=New-NfbSelectionProfile;$p.OwnerSid='S-1-5-21-0-0-0-1002';Rejects {Import-NfbSelectionProfile $p};Assert $t.Selected
 $p=New-NfbSelectionProfile;$p.Entries[0].ContractDigest='0'*64;Rejects {Import-NfbSelectionProfile $p}
 $p=New-NfbSelectionProfile;$p.Entries+=@($p.Entries[0]);Rejects {Import-NfbSelectionProfile $p}
 Rejects {Import-NfbSelectionProfile @{Schema='nfb-export-v1';App='APEX-OPTIMIZER';Selected=@('RemoveXbox');Profile='Office'}}
 Assert ($t.Selected -and $script:writes -eq 0)
}
Check 'Legacy Applied claims and executable-looking profile fields never establish ownership or execute' {
 $result=Import-NfbSelectionProfile @{Schema='nfb-export-v1';App='APEX-OPTIMIZER';Selected=@('DisablePhoneLink');Applied=@('DisableOneDriveAutostart');Profile='Office';Command='throw unsafe'}
 Assert ($result.Applied -eq 0 -and (Find-TweakById DisableOneDriveAutostart).Status -eq 'Idle')
 Assert ((Test-NfbManualResult DisablePhoneLink).Status -eq 'NoBackup' -and $script:writes -eq 0)
}
Check 'Individual detail apply routes through one reviewed preview and exact baselines' {
 $realDialog=${function:Show-TweakDetailDialog};$realPreview=${function:Show-DryRunDialog};$realApply=${function:Invoke-Apply}
 try {
  function script:Show-TweakDetailDialog {param($Tweak) return 'apply'}
  function script:Show-DryRunDialog {param($Result) $script:previewCount++;return 'apply'}
  function script:Invoke-Apply {param($Ids,$ReviewedBaselines) $script:captured=$ReviewedBaselines}
  $script:previewCount=0;$script:captured=$null;Show-TweakDetail DisablePhoneLink
  Assert ($script:previewCount -eq 1 -and $script:captured.DisablePhoneLink.Count -eq 2 -and $script:writes -eq 0)
 }finally {Set-Item function:script:Show-TweakDetailDialog $realDialog;Set-Item function:script:Show-DryRunDialog $realPreview;Set-Item function:script:Invoke-Apply $realApply}
}
Check 'Logs show separate profile, recovery, diagnostic and unavailable startup information' {
 $panel=New-LogsTab
 try {
  & $script:GuiControls.LogsSetContent 'Profiles';Assert ($script:GuiControls.LogsBox.Text -match 'never applies settings')
  & $script:GuiControls.LogsSetContent 'Recovery';Assert ($script:GuiControls.LogsHeader.Text -match 'RECOVERY RECORDS')
  & $script:GuiControls.LogsSetContent 'Startup';Assert ($script:GuiControls.LogsBox.Text -match 'Startup automation: unavailable' -and $script:GuiControls.LogsBox.Text -match 'no workload improvement measured')
 }finally{$panel.Dispose()}
}
function Get-CimInstance {param($ClassName,$Namespace,$Filter,$OperationTimeoutSec)
 if($script:failHardware){throw 'Injected hardware provider failure'}
 switch($ClassName){
  'Win32_ComputerSystem' {@{TotalPhysicalMemory=[long](64GB)}}
  'Win32_Processor' {[pscustomobject]@{Name='CPU A';NumberOfLogicalProcessors=8};[pscustomobject]@{Name='CPU B';NumberOfLogicalProcessors=16}}
  'Win32_OperatingSystem' {@{Caption='Inert Windows'}}
  'Win32_VideoController' {@{Name='GPU A';AdapterRAM=1GB};@{Name='GPU B';AdapterRAM=2GB}}
  'MSFT_PhysicalDisk' {@{BusType=17;MediaType=4};@{BusType=11;MediaType=3}}
  'Win32_LogicalDisk' {@{FreeSpace=10GB;Size=100GB}}
  'Win32_Battery' {}
 }
}
function Invoke-Native {param($FilePath,$ArgumentList) return @{Output=@('inert power plan (Test)');ExitCode=0}}
function Confirm-SecureBootUEFI {return $true}
function Get-BitLockerVolume {param($MountPoint) return @{ProtectionStatus='On'}}
function Get-NetAdapter {return @()}
Check 'Hardware observations preserve multi-CPU and GPU data without guessing VRAM or homogeneous storage' {
 $script:failHardware=$false;$null=Invoke-SystemScan
 Assert ($script:State.Machine.Cores -eq 24 -and $script:State.Machine.GPU -match 'GPU A / GPU B') ("Observed cores: $($script:State.Machine.Cores); GPUs: $($script:State.Machine.GPU)")
 Assert ($script:State.Machine.VRAM -eq 0 -and $script:State.Machine.StorageType -eq 'Mixed')
 Assert ($script:State.Machine.DeviceType -eq 'Unknown' -and $null -eq $script:State.Machine.IsLaptop)
 Assert ($script:writes -eq 0)
}
Check 'Failed hardware refresh clears stale positive observations rather than retaining fabricated data' {
 $script:failHardware=$false;$null=Invoke-SystemScan;$script:failHardware=$true;$null=Invoke-SystemScan
 Assert ($script:State.Machine.CPU -eq '' -and $script:State.Machine.RAM -eq 0 -and $script:State.Machine.GPU -eq '')
 Assert ($script:State.Machine.StorageType -eq 'Unknown' -and $script:TotalRamMB -eq 0 -and $script:writes -eq 0)
}
$failed=@($results | Where-Object Result -eq FAIL)
$report=@{Schema='nfb-application-tests-v1';Passed=($results.Count-$failed.Count);Failed=$failed.Count;HostVersion=$PSVersionTable.PSVersion.ToString();Scope='Real WinForms control/dialog construction and application functions; mocked registry/policy/hardware adapters with actual repository-local journals/profile I/O. No live configuration changes or hardware benchmarks.';Tests=$results.ToArray();SourceFingerprints=@(foreach($p in @('Governor.ps1','GUI.ps1','Dialogs.ps1','Engine.ps1','DashboardPanel.ps1','Tests/Test-Application.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p) -Algorithm SHA256).Hash}})}
$null=Write-AtomicJson (Join-Path $root 'TestResults/application-latest.json') $report
Write-Host "Application results: $($report.Passed) passed, $($report.Failed) failed"
if($failed.Count){exit 1}
