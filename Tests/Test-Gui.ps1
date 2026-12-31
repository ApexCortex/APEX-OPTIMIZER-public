#Requires -Version 5.1
[CmdletBinding()]
param([string]$ApplicationRoot)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$repository=Split-Path $PSScriptRoot -Parent
$root=$repository
if($ApplicationRoot){$root=[IO.Path]::GetFullPath($ApplicationRoot)}
$out=Join-Path $repository 'TestResults\Gui'
[IO.Directory]::CreateDirectory($out) | Out-Null
foreach ($module in @('Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1')) { . (Join-Path $root $module) }
$script:Const.BasePath=$out
$script:State.Paths.SettingsPath=Join-Path $out 'unused-settings.json'
$script:State.Paths.JsonLogPath=$null
$script:State.Paths.LogPath=$null
$script:State.Runtime.RecoveryRoot=Join-Path $out 'Recovery'
$form=$null; $bitmap=$null
$watch=[Diagnostics.Stopwatch]::StartNew()
try {
    $form=Show-GuiMenu -BuildOnly
    if (-not $script:NfbNative) { throw 'PowerShell native API declarations did not load' }
    $searchBox=$form.Controls.Find('SearchBox',$true)[0]
    $cueResult=[NfbNative]::SendMessage($searchBox.Handle,0x1501,[IntPtr]1,'Search tweaks...')
    if ($cueResult -eq [IntPtr]::Zero) { throw 'Native Unicode cue-banner call failed' }
    $buildMilliseconds=$watch.ElapsedMilliseconds
    $tabs=@('Dashboard','Performance','Stability','Gaming','Memory','Storage','Network','Advanced','Logs')
    foreach ($tab in $tabs) {
        Switch-Tab $tab
        if (-not $script:GuiControls.TabCache.ContainsKey($tab)) { throw "Tab not cached: $tab" }
        $panel=$script:GuiControls.TabCache[$tab]
        Switch-Tab Dashboard
        Switch-Tab $tab
        if (-not [object]::ReferenceEquals($panel,$script:GuiControls.TabCache[$tab])) { throw "Cache regression: $tab" }
    }
    Switch-Tab Performance
    $old=$script:GuiControls.TabCache.Performance
    Refresh-TweakBrowser
    Switch-Tab Performance
    if ([object]::ReferenceEquals($old,$script:GuiControls.TabCache.Performance)) { throw 'Dirty panel was not rebuilt' }
    Switch-Tab Dashboard
    # WinForms omits effectively invisible children from DrawToBitmap. Create a
    # non-taskbar window outside the desktop, then immediately stop all timers.
    $form.ShowInTaskbar=$false
    $form.StartPosition=[Windows.Forms.FormStartPosition]::Manual
    $form.Location=New-Object Drawing.Point(-20000,-20000)
    $form.Show()
    [Windows.Forms.Application]::DoEvents()
    Stop-LiveMetrics
    $cleanup=[Diagnostics.Stopwatch]::StartNew()
    while($script:NfbScanWorker){$r=Receive-NfbHardwareScan;if($r.Status -eq 'Pending'){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 10};if($cleanup.Elapsed.TotalSeconds -ge 10){throw 'Cancelled Shown worker did not finish within test cleanup bound.'}}
    Update-All
    [Windows.Forms.Application]::DoEvents()
    $bitmap=New-Object Drawing.Bitmap($form.Width,$form.Height)
    $form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle(0,0,$form.Width,$form.Height)))
    $bitmap.Save((Join-Path $out 'dashboard.png'),[Drawing.Imaging.ImageFormat]::Png)
    Switch-Tab Logs
    & $script:GuiControls.LogsSetContent Profiles
    [Windows.Forms.Application]::DoEvents()
    $form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle(0,0,$form.Width,$form.Height)))
    $bitmap.Save((Join-Path $out 'profiles.png'),[Drawing.Imaging.ImageFormat]::Png)
    $report=[ordered]@{
        Schema='nfb-gui-evidence-v1'; Status='PASS'; HostVersion=$PSVersionTable.PSVersion.ToString()
        Scope='Real WinForms construction, nine tabs, cached revisits, dirty invalidation and dashboard/profile offscreen renders. Shown event pumped, timers stopped and worker cancellation drained. No user interaction, modal dialogs, sustained metrics, apply, restore or installer testing.'
        Tabs=$tabs; BuildMilliseconds=$buildMilliseconds; PerformanceQualification='Single cold construction observation; not a performance budget or gain'
        SourceFingerprints=@(Get-ChildItem $root -File -Filter '*.ps1' | Sort-Object Name | ForEach-Object { @{ Path=$_.Name; SHA256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
    }
    $null=Write-AtomicJson (Join-Path $repository 'TestResults/gui-latest.json') $report
    Write-Host "PASS: nine real WinForms tabs, cache reuse, invalidation, dashboard render. Construction: $buildMilliseconds ms."
} finally {
    Stop-LiveMetrics
    if ($bitmap) { $bitmap.Dispose() }
    if ($form) { $form.Dispose() }
}
