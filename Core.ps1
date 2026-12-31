#region --- Core.ps1 - Constants & State (v24.1 Cyber Edition) ---

$__nfbBaseDir = $env:LOCALAPPDATA
if ([string]::IsNullOrEmpty($__nfbBaseDir)) { $__nfbBaseDir = $env:TEMP }
if ([string]::IsNullOrEmpty($__nfbBaseDir)) { $__nfbBaseDir = (Get-Location).Path }

 $script:Const = @{
    AppName = 'APEX-OPTIMIZER'
    Version = '24.5'
    TaskName = 'ApexOptimizer_Verification'
    BasePath = Join-Path $__nfbBaseDir 'APEX-OPTIMIZER'
    ExePaths = @{
        Reg="$env:SystemRoot\System32\reg.exe"; Sc="$env:SystemRoot\System32\sc.exe"
        Fsutil="$env:SystemRoot\System32\fsutil.exe"; Schtasks="$env:SystemRoot\System32\schtasks.exe"
        PowerCfg="$env:SystemRoot\System32\powercfg.exe"; Netsh="$env:SystemRoot\System32\netsh.exe"
        Ipconfig="$env:SystemRoot\System32\ipconfig.exe"; Ping="$env:SystemRoot\System32\ping.exe"
        Shutdown="$env:SystemRoot\System32\shutdown.exe"; Wevtutil="$env:SystemRoot\System32\wevtutil.exe"
        Takeown="$env:SystemRoot\System32\takeown.exe"; Icacls="$env:SystemRoot\System32\icacls.exe"
    }
}
Remove-Variable -Name '__nfbBaseDir' -Scope Script -ErrorAction SilentlyContinue

# -- Expanded State (cyber GUI edition) --
 $script:State = @{
    App = @{ Stamp = (Get-Date).ToString('yyyyMMdd-HHmmss'); EngineVersion = $script:Const.Version }
    Paths = @{
        ConfigPath = Join-Path $script:Const.BasePath 'Config.json'
        VerificationLogPath = Join-Path $script:Const.BasePath 'Logs\VerificationLog.txt'
        JsonLogPath = Join-Path $script:Const.BasePath 'Logs\VerificationLog.json'
        VerificationStatePath = Join-Path $script:Const.BasePath 'VerificationState.json'
        ToolsPath = Join-Path $script:Const.BasePath 'Tools'
        SettingsPath = Join-Path $script:Const.BasePath 'Settings.json'
        BackupBasePath = $null; LogPath = $null
    }
    Logging = @{ Mutex = $null }
    Runtime = @{ Mutex = $null; InParallelMode = $false; StartupVerifyMode = $false; ProgressCurrent = 0; RestartRequired = $false; PendingBackup = $null; CurrentTweakId = $null }
    Machine = @{ Profile = $null; IsVM = $null; IsLaptop = $null; HasSSD = $null; RAM = 0; CPU = ''; GPU = ''; OS = ''; Build = 0; Cores = 0; BitLockerEnabled = $null; SystemInfoText = ''; VRAM = 0; StorageType = 'Unknown'; StorageFree = 0; StorageTotal = 0; DeviceType = 'Unknown'; PowerPlan = 'Unknown'; SecureBoot = $null; Virtualization = $null; NetworkAdapters = @() }
    Execution = @{ Manifest = [System.Collections.Generic.List[object]]::new() }
    Stats = [ordered]@{ Applied=0; Skipped=0; Failed=0; Warnings=0; SkippedIncompatible=0; Mutex = $null }
    # -- GUI state --
    Gui = @{
        ActiveTab = 'Dashboard'
        SafeMode = $false
        Search = ''
        Filter = @{ Recommended=$false; Selected=$false; Applied=$false; RequiresRestart=$false; HighRisk=$false; CompatibleOnly=$false; RiskFilter='All' }
        SystemLoaded = $false
        DetailTweakId = $null
        Activity = @()
        OrbTick = 0
        FxTick = -999
        IsAdmin = $false
    }
    # -- User settings --
    Settings = @{
        AmbientOrbs = $true
        ScrollAnimations = $true
        MetricsIntervalMs = 2200
        AutoMarkRead = $true
        CompactMode = $false
        ShowRiskScores = $true
    }
}

try { $script:State.Stats.Mutex = New-Object System.Threading.Mutex($false, 'Global\ApexOptimizer_StatsMutex') } catch {
    try { $script:State.Stats.Mutex = New-Object System.Threading.Mutex($false, 'ApexOptimizer_StatsMutex_Local') } catch { $script:State.Stats.Mutex = $null }
}

Set-StrictMode -Version 3.0
 $ErrorActionPreference = 'Stop'

#endregion

#region --- Settings Persistence ---

function Load-Settings {
    $path = $script:State.Paths.SettingsPath
    if (Test-Path $path) {
        try {
            $saved = Get-Content $path -Raw | ConvertFrom-Json
            $keys = @('AmbientOrbs', 'ScrollAnimations', 'MetricsIntervalMs', 'AutoMarkRead', 'CompactMode', 'ShowRiskScores')
            foreach ($key in $keys) {
                $prop = $saved.PSObject.Properties[$key]
                if ($prop -and $null -ne $prop.Value) { $script:State.Settings[$key] = $prop.Value }
            }
        } catch { Write-Log "Failed to load settings: $($_.Exception.Message)" 'WARN' 'Settings' }
    }
}

function Save-Settings {
    $path = $script:State.Paths.SettingsPath
    $dir = Split-Path $path -Parent
    if (-not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
    try {
        $script:State.Settings | ConvertTo-Json | Out-File -FilePath $path -Encoding UTF8 -Force
    } catch { Write-Log "Failed to save settings: $($_.Exception.Message)" 'WARN' 'Settings' }
}

#endregion

#region --- Activity Feed ---

function Push-Activity {
    param([string]$Kind, [string]$Title, [string]$Detail = '')
    $entry = @{
        Id = "act-$(Get-Date -Format 'yyyyMMddHHmmss')-$(Get-Random -Maximum 9999)"
        Timestamp = (Get-Date).ToString('o')
        Kind = $Kind
        Title = $Title
        Detail = $Detail
        Read = $false
    }
    $script:State.Gui.Activity = @($entry) + @($script:State.Gui.Activity)
    if ($script:State.Gui.Activity.Count -gt 50) {
        $script:State.Gui.Activity = @($script:State.Gui.Activity | Select-Object -First 50)
    }
}

function Get-UnreadActivityCount {
    return @($script:State.Gui.Activity | Where-Object { -not $_.Read }).Count
}

function Mark-ActivityRead {
    param([string]$Id = '')
    if ($Id) {
        foreach ($e in $script:State.Gui.Activity) { if ($e.Id -eq $Id) { $e.Read = $true } }
    } else {
        foreach ($e in $script:State.Gui.Activity) { $e.Read = $true }
    }
}

#endregion

#region --- Core Utilities ---

function Write-Log {
    param([Parameter(Mandatory)][string]$Message, [string]$Level='INFO', [string]$Context='', [string]$Duration='', [string]$Component='')
    $ts = (Get-Date).ToString('HH:mm:ss.fff')
    $isoTs = (Get-Date).ToString('o')
    $line = "[$ts] [$Level] [$Component] $Message"

    $mutex = $script:State.Logging.Mutex
    $ownsMutex = $false
    if ($null -ne $mutex) {
        try { $mutex.WaitOne(5000, $false) | Out-Null; $ownsMutex = $true } catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true } catch { }
    }
    try {
        if ($script:State.Paths.LogPath -and (Test-Path (Split-Path $script:State.Paths.LogPath -Parent) -ErrorAction SilentlyContinue)) {
            try { Add-Content -Path $script:State.Paths.LogPath -Value $line -ErrorAction Stop } catch { }
        }
        if ($script:State.Paths.JsonLogPath -and (Test-Path (Split-Path $script:State.Paths.JsonLogPath -Parent) -ErrorAction SilentlyContinue)) {
            $logObj = [ordered]@{ Timestamp=$isoTs; Level=$Level; Message=$Message; Context=$Context; Duration=$Duration; Component=$Component }
            try { Add-Content -Path $script:State.Paths.JsonLogPath -Value ($logObj | ConvertTo-Json -Compress) -ErrorAction Stop } catch { }
        }
        if ($Level -in 'ERROR','WARN','HEADER','OK') {
            $color = switch ($Level) { 'OK'{'Green'} 'WARN'{'Yellow'} 'ERROR'{'Red'} 'HEADER'{'Cyan'} default{'Gray'} }
            try { Write-Host $line -ForegroundColor $color } catch { }
        }
    } finally { if ($ownsMutex) { try { $mutex.ReleaseMutex() } catch { } } }
}

function Set-StateValue {
    param([hashtable]$Hashtable, [string]$Key, $Value)
    $mutex = $script:State.Runtime.Mutex
    if ($null -ne $mutex) {
        try { $mutex.WaitOne(5000, $false) | Out-Null; $Hashtable[$Key] = $Value } finally { $mutex.ReleaseMutex() }
    } else { $Hashtable[$Key] = $Value }
}

function Add-Stat ([string]$Name) {
    if ($null -ne $script:State.Stats[$Name]) {
        $mutex = $script:State.Stats.Mutex
        if ($null -ne $mutex) {
            try { $mutex.WaitOne(5000, $false) | Out-Null; $script:State.Stats[$Name]++ } finally { $mutex.ReleaseMutex() }
        } else { $script:State.Stats[$Name]++ }
    }
}

function Increment-Progress {
    $mutex = $script:State.Runtime.Mutex
    if ($null -ne $mutex) {
        try { $mutex.WaitOne(5000, $false) | Out-Null; $script:State.Runtime.ProgressCurrent++ } finally { $mutex.ReleaseMutex() }
    } else { $script:State.Runtime.ProgressCurrent++ }
}

function Write-AtomicJson {
    param([string]$Path, $Object)
    $full = [IO.Path]::GetFullPath($Path)
    $dir = [IO.Path]::GetDirectoryName($full)
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $tempFile = Join-Path $dir ([IO.Path]::GetRandomFileName())
    try {
        $json = ConvertTo-Json -InputObject $Object -Depth 32
        $null = ConvertFrom-Json -InputObject $json -ErrorAction Stop
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($json)
        $stream = New-Object IO.FileStream($tempFile, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        $null = Get-Content -LiteralPath $tempFile -Raw | ConvertFrom-Json -ErrorAction Stop
        # PowerShell 5.1 binds $null to an empty string for this .NET argument.
        if ([IO.File]::Exists($full)) { [IO.File]::Replace($tempFile, $full, [NullString]::Value) }
        else { [IO.File]::Move($tempFile, $full) }
        return $true
    } finally {
        if ([IO.File]::Exists($tempFile)) { [IO.File]::Delete($tempFile) }
    }
}

function Test-PathWritable {
    param([string]$Path)
    try {
        $testFile = Join-Path $Path "writetest_$(Get-Random).tmp"
        "test" | Out-File -FilePath $testFile -Force -ErrorAction Stop
        Remove-Item $testFile -Force -ErrorAction SilentlyContinue
        return $true
    } catch { return $false }
}

function Test-ProtectedService { param([string]$Name); foreach ($p in $script:ProtectedServices) { if ($Name -like $p) { return $true } }; return $false }
function Test-AppxWhitelisted { param([string]$Name); foreach ($w in $script:AppxWhitelist) { if ($Name -like $w) { return $true } }; return $false }

function Find-TweakById {
    param([string]$Id)
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            if ($t.Name -eq $Id) { return $t }
        }
    }
    return $null
}

function Get-SelectedTweakIds {
    $ids = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            if ($t.Selected) { $ids += $t.Name }
        }
    }
    # NOTE: no comma-wrapper here. `return ,$ids` plus the @(fn) call sites would
    # NEST the array ( @(fn).Count would be 1 ) and break every caller.
    return $ids
}

function Get-TweaksByTab {
    param([string]$Tab)
    $result = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            if ($t.Tabs -contains $Tab) { $result += $t }
        }
    }
    # NOTE: no comma-wrapper here - see Get-SelectedTweakIds.
    return $result
}

#endregion
