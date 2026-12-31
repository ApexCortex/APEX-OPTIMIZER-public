#Requires -Version 5.1
# APEX-OPTIMIZER - v24.5
# Pure PowerShell modular architecture - no C# classes, no `using assembly`.
#
# Changelog v24.5 (this release) - instant load + seamless tab transitions:
# - LOAD: the window now appears before anything heavy runs. Metrics counters and
#   the detached CIM hardware scan starts on Form.Shown (after the first paint) and the
#   one-shot scan waits 1200ms instead of 300ms - nothing runs between "window
#   appears" and "window is clickable". Chrome construction is wrapped in
#   SuspendLayout for a single layout pass.
# - TRANSITIONS: every tab's content panel is built ONCE and cached; revisits
#   re-attach the cached panel in a single frame (zero construction). The swap is
#   atomic: the ContentHost is layout-suspended and redraw-locked (WM_SETREDRAW)
#   while panels exchange, so WinForms does exactly ONE layout pass and ONE
#   repaint per switch - the old "growing from tight corners" incremental
#   layout/paint is gone. Dashboard and Logs panels refresh their content live
#   (Update-DashboardWidgets / LogsSetContent), browser panels rebuild only when
#   Refresh-TweakBrowser marks them dirty after a global state change (selection,
#   apply/restore, safe mode, search, settings) - one choke point, no stale UI.
# - SEARCH: live filter is debounced (250ms) - one card-grid rebuild after typing
#   stops instead of a full rebuild per keystroke.
# - Verified: gui-sim now asserts cache reuse on revisit, dirty-invalidation on
#   mutation, debounced search and Shown-deferred timers; the rebuild-always
#   regression FAILS these assertions (negative control). Full 7-test suite green.
#
# Changelog v24.4 - GDI+ text-rendering crash fix:
# - FIXED: unhandled-exception dialogs on paint ("Cannot convert argument
#   "point", with value "{X=0,Y=0,Width=42,Height=42}" ... to type
#   System.Drawing.PointF" and "{X=12,Y=0,Width=36,Height=14}"). Root cause:
#   real Graphics.DrawString accepts ONLY PointF/RectangleF layout targets -
#   there is no (String, Font, Brush, float x, float y) overload at all, no
#   (String, Font, Brush, Rectangle, StringFormat) overload, and the PS 5.1
#   method binder performs NO implicit Rectangle -> RectangleF conversion.
#   Draw-Txt passed a Rectangle and Draw-Watermark passed two bare integers,
#   so every paint of any text-bearing control threw. Both helpers now build
#   RectangleF / PointF explicitly; ALL GUI text flows through them, so the
#   entire app's text rendering is fixed in one place.
# - Hardened verification: the GUI simulator's System.Drawing shim previously
#   contained two overloads real GDI+ never had, which let this bug class
#   bind in simulation. The shim now carries EXACTLY the four real DrawString
#   overloads, a new static guard (Guard 4) bans any .DrawString call that
#   does not hand GDI+ a PointF/RectangleF, and the full 7-test suite
#   re-verified green end-to-end.
#
# Changelog v24.3 - full GUI runtime verification pass:
# - FIXED: GUI would crash at the sidebar ("Cannot find an overload for Point and
#   the argument count: 3"). PowerShell's comma binds tighter than arithmetic '+',
#   so `New-Object Point(4, 66 + ($i * 30))` bound THREE ctor arguments. 11 such
#   sites fixed by parenthesizing each computed element.
# - FIXED: every event-handler scriptblock that referenced function-local variables
#   ($scanTimer, $f, $setContent, $wiHandler, panel paint state, toolbar callbacks,
#   $rebuild, $intervalVals) would throw "variable cannot be retrieved" at the first
#   click/paint/tick, because PS 5.1 handler delegates cannot see the creating
#   function's locals. All such state now travels via control NoteProperties
#   (NfbState pattern), a script-level registry, or $this.FindForm().
# - FIXED: `return ,$array` combined with `@(fn)` call sites NESTED the array, so
#   @(Get-TweaksByTab ...).Count was always 1 - every tweak browser tab rendered
#   zero cards and sidebar counts stayed 0. Comma-wrappers removed.
# - NEW: full GUI-construction runtime simulation now executed during development
#   (WinForms/GDI shim under Set-StrictMode 3.0 + EAP Stop): all 9 tabs, every
#   dialog, every paint handler, timers, shortcuts and interactions.
#
# Changelog v24.2:
# - FIXED: GUI crash on launch - "The property 'Reg' cannot be found on this
#   object" (PropertyNotFoundStrict). Root cause: the font table was named
#   $script:T, and TweakCatalog.ps1 runs top-level loops with a plain `$t`
#   loop variable; PowerShell variable names are case-insensitive, so loading
#   the catalog REPLACED the font table with a tweak entry that has no 'Reg'
#   key. The first font access at GUI build time then threw. The font table is
#   now $script:Fonts and all catalog top-level loop variables are nfb-prefixed
#   so this class of collision cannot happen again.
# - Start-Verification now validates the font table (all 9 styles) and the full
#   catalog schema (every field the GUI reads), so -ValidateOnly catches this
#   entire failure class before the GUI ever starts.
# - GUI: every catalog category is now reachable from a sidebar tab - Privacy &
#   Telemetry, Visual Effects, Services & Startup and Extra Performance tweaks
#   (32 of 72) were previously mapped to no tab and invisible in the browser.
# - Background-scan timer tick now fully guarded; fatal GUI errors show a
#   readable message box and are written to the log instead of dying silently.
#
# Changelog v24.1:
# - Converted to pure PowerShell that fully loads under Windows PowerShell 5.1.
# - Removed `using assembly` statements (5.1-incompatible) - uses Add-Type instead.
# - Removed the undefined [NfbDraw] type - replaced with Get-ScoreColor / Get-StatusColor.
# - Missing modules (Capability, Profile, TweakHandlers, Tweaks, Engine, Verification,
#   Config, Download, Analyzer, Diagnostics) are no longer required: all 72 tweak
#   handlers are implemented in Engine.ps1 with automatic registry/service backups.
# - Fixed button Tag collision that broke custom painting (state now in NfbState).
# - Fixed unchecked .Count / negative indexer patterns under Set-StrictMode.
# - Added -ValidateOnly switch: loads every module and runs the self-test without GUI.
# - New: ring gauge health score, live CPU/RAM sparkline, activity feed, What-If
#   simulator, core baseline action, dark title bar, per-monitor DPI awareness.
#
# Changelog v24.0:
# - Modular architecture, enhanced capability engine, analyzers and recommendations.

[CmdletBinding()]
param(
    [switch]$StartupVerify,
    [switch]$ValidateOnly
)

try { Add-Type -AssemblyName System.Drawing } catch { }
try { Add-Type -AssemblyName System.Windows.Forms } catch { }

# Dot-source modules
$modulePath = $PSScriptRoot
if (-not $modulePath) { $modulePath = Split-Path -Parent $MyInvocation.MyCommand.Path }

$modules = @(
    'Core.ps1',
    'Theme.ps1',
    'Widgets.ps1',
    'TweakCatalog.ps1',
    'Contracts.ps1',
    'Security.ps1',
    'Authentication.ps1',
    'Deployment.ps1',
    'Ownership.ps1',
    'PolicyProvenance.ps1',
    'Recovery.ps1',
    'Engine.ps1',
    'Planning.ps1',
    'Governor.ps1',
    'DashboardPanel.ps1',
    'Dialogs.ps1',
    'GUI.ps1'
)

foreach ($mod in $modules) {
    $modPath = Join-Path $modulePath $mod
    if (Test-Path $modPath) {
        . $modPath
    } else {
        Write-Host "FATAL: Module $mod not found at $modPath" -ForegroundColor Red
        exit 3
    }
}

try { [Console]::Title = "$($script:Const.AppName) v$($script:Const.Version)" } catch { }

#region --- ValidateOnly: load + self-test, no GUI, no elevation ---

if ($ValidateOnly) {
    # Validation never writes machine configuration or ProgramData.
    $script:State.Paths.VerificationStatePath = Join-Path $env:TEMP "NFB_ValidationState_$($script:State.App.Stamp).json"
    $script:State.Paths.JsonLogPath = $null
    $script:State.Paths.LogPath = Join-Path $env:TEMP "NFB_Validate_$($script:State.App.Stamp).log"
    Write-Host "APEX-OPTIMIZER v$($script:Const.Version) - validation on PowerShell $($PSVersionTable.PSVersion)"
    Write-Host ""
    $ver = Start-Verification
    foreach ($c in $ver.Checks) {
        $color = 'Gray'
        if ($c.Severity -eq 'OK') { $color = 'Green' }
        elseif ($c.Severity -eq 'WARN') { $color = 'Yellow' }
        elseif ($c.Severity -eq 'FAIL') { $color = 'Red' }
        Write-Host ("[{0}] {1}: {2}" -f $c.Severity, $c.Name, $c.Detail) -ForegroundColor $color
    }
    Write-Host ""
    if ($ver.Success) {
        Write-Host 'LOAD VALIDATION PASSED - runtime behavior and performance are not qualified by this check.' -ForegroundColor Green
        exit 0
    }
    Write-Host 'VALIDATION FAILED - see checks above.' -ForegroundColor Red
    exit 1
}

#endregion

#region --- StartupVerify (legacy switch) ---

if ($StartupVerify.IsPresent) {
    $script:State.Runtime.StartupVerifyMode = $true
    $startupLogDir = Join-Path $script:Const.BasePath 'Logs'
    if (-not (Test-Path $startupLogDir)) { New-Item -Path $startupLogDir -ItemType Directory -Force | Out-Null }
    $script:State.Paths.LogPath = Join-Path $startupLogDir "StartupVerification_$(Get-Date -Format 'yyyyMMdd').log"
    try {
        Add-Content -Path $script:State.Paths.LogPath -Value "=== $($script:Const.AppName) v$($script:Const.Version) Startup Verification ==="
        Add-Content -Path $script:State.Paths.LogPath -Value "=== Started: $((Get-Date).ToString('o')) ==="
    } catch { $script:State.Paths.LogPath = Join-Path $env:TEMP "NahFxck_StartupVerification_$(Get-Date -Format 'yyyyMMdd').log" }

    Write-Log "Running in StartupVerify mode." 'INFO' 'Main'
    try { $result = Start-Verification; if ($result.Success) { exit 0 }; exit 1 } catch { Write-Log "Critical error: $($_.Exception.Message)" 'ERROR' 'Main'; exit 1 }
}

#endregion

#region --- Main Execution ---
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    throw 'Run with 64-bit PowerShell.'
}
if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) {
    throw 'The interactive application cannot run as SYSTEM.'
}
# Ordinary monitoring and qualified per-user preferences need no elevation.
$script:State.Paths.BackupBasePath = $script:Const.BasePath
$logDirectory = Join-Path $script:Const.BasePath 'Logs'
[IO.Directory]::CreateDirectory($logDirectory) | Out-Null
$script:State.Paths.LogPath = Join-Path $logDirectory ("OptimizationLog_" + $script:State.App.Stamp + '.log')
try { Show-GuiMenu }
catch {
    Write-Log ("Fatal GUI error: " + $_.Exception.Message) 'ERROR' 'Main'
    [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Startup failed', 0, 16) | Out-Null
    exit 4
}
#endregion
