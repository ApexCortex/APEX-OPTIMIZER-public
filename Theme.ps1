#region --- Theme.ps1 - Cyber Palette & Drawing Helpers (v24.1 Clean) ---
# APEX-OPTIMIZER - Simple, clean dark cyber theme.
# All drawing functions are script-scope (callable from Paint event handlers).
# Pure PowerShell - no C# classes ([NfbDraw] was removed in v24.1).
#
# v24.4 GDI+ TYPE CONTRACT (PS 5.1 binder has NO implicit Rectangle->RectangleF
# conversion for method arguments, and Graphics.DrawString has NO
# (string, Font, Brush, float x, float y) overload at all - only PointF/RectangleF
# layout targets):
#   - Draw-Txt      must pass a RectangleF (a plain Rectangle threw
#                   "Cannot convert argument "point" ... to type
#                   System.Drawing.PointF" on every paint in v24.3).
#   - Draw-Watermark must pass a PointF.
# Every DrawString in this project goes through these two helpers - keep them
# on the float surface. Guarded by ps51-static-guard.ps1 Guard 4.

# -- Colors --
$script:Theme = @{
    Bg       = [System.Drawing.Color]::FromArgb(10, 10, 10)
    BgDeep   = [System.Drawing.Color]::FromArgb(5, 7, 9)
    Panel    = [System.Drawing.Color]::FromArgb(13, 17, 23)
    Panel2   = [System.Drawing.Color]::FromArgb(20, 26, 36)
    Accent   = [System.Drawing.Color]::FromArgb(0, 212, 255)
    Accent2  = [System.Drawing.Color]::FromArgb(0, 180, 216)
    Text     = [System.Drawing.Color]::White
    SubText  = [System.Drawing.Color]::FromArgb(176, 196, 222)
    SubDim   = [System.Drawing.Color]::FromArgb(100, 120, 140)
    Success  = [System.Drawing.Color]::FromArgb(0, 255, 140)
    Warning  = [System.Drawing.Color]::FromArgb(255, 215, 0)
    Danger   = [System.Drawing.Color]::FromArgb(255, 59, 48)
    Purple   = [System.Drawing.Color]::FromArgb(199, 125, 255)
    BorderC  = [System.Drawing.Color]::FromArgb(25, 0, 212, 255)
    WmColor  = [System.Drawing.Color]::FromArgb(7, 0, 212, 255)
}

# -- Fonts --
# NOTE: named $script:Fonts (NOT $script:T) on purpose. PowerShell variable names
# are CASE-INSENSITIVE, and TweakCatalog.ps1 runs top-level loops that use `$t`
# as a loop variable - under the old name those loops clobbered the font table
# at load time, so the GUI died with "The property 'Reg' cannot be found on this
# object" (PropertyNotFoundStrict) on first font access. v24.2 fixes this.
$script:Fonts = @{
    Reg   = New-Object System.Drawing.Font('Segoe UI', 9)
    Bold  = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    Small = New-Object System.Drawing.Font('Segoe UI', 8)
    Tiny  = New-Object System.Drawing.Font('Segoe UI', 7.5)
    Title = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    Hero  = New-Object System.Drawing.Font('Segoe UI', 20, [System.Drawing.FontStyle]::Bold)
    Mono  = New-Object System.Drawing.Font('Consolas', 8.5)
    Big   = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
    Water = New-Object System.Drawing.Font('Segoe UI', 22, [System.Drawing.FontStyle]::Bold)
}

# -- Sidebar items --
$script:SidebarItems = @(
    @{ Key='Dashboard';   Label='Dashboard';   Desc='System overview, statistics, quick actions' }
    @{ Key='Performance'; Label='Performance'; Desc='CPU, memory, scheduling, NTFS tuning' }
    @{ Key='Stability';   Label='Stability';   Desc='System integrity, cleanup, safe defaults' }
    @{ Key='Gaming';      Label='Gaming';      Desc='GPU, display, network latency, game mode' }
    @{ Key='Memory';      Label='Memory';      Desc='Memory compression, caching, large pages' }
    @{ Key='Storage';     Label='Storage';     Desc='SSD/NVMe, indexing, MFT, cleanup' }
    @{ Key='Network';     Label='Network';     Desc='DNS, TCP, MTU, latency tuning' }
    @{ Key='Advanced';    Label='Advanced';    Desc='Power, devices, Windows Update, diagnostics' }
    @{ Key='Logs';        Label='Logs';        Desc='Structured log viewer, change history, profiles' }
)

# -- Drawing helpers (script-scope - safe from Paint event handlers) --

function Draw-RPath([int]$x, [int]$y, [int]$w, [int]$h, [int]$r) {
    if ($r -lt 1) { $r = 1 }
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc($x, $y, $r, $r, 180, 90)
    $p.AddArc($x + $w - $r, $y, $r, $r, 270, 90)
    $p.AddArc($x + $w - $r, $y + $h - $r, $r, $r, 0, 90)
    $p.AddArc($x, $y + $h - $r, $r, $r, 90, 90)
    $p.CloseFigure()
    return $p
}

function Draw-RRect($g, $x, $y, $w, $h, $r, $fill, $border, $bw) {
    $p = Draw-RPath $x $y $w $h $r
    if ($fill.A -gt 0) { $b = New-Object System.Drawing.SolidBrush($fill); $g.FillPath($b, $p); $b.Dispose() }
    if ($bw -gt 0 -and $border.A -gt 0) { $pn = New-Object System.Drawing.Pen($border, $bw); $g.DrawPath($pn, $p); $pn.Dispose() }
    $p.Dispose()
}

function Draw-Txt($g, $text, $font, $color, $x, $y, $w, $h, $align) {
    $b = New-Object System.Drawing.SolidBrush($color)
    $f = New-Object System.Drawing.StringFormat
    $f.Alignment = $align; $f.LineAlignment = [System.Drawing.StringAlignment]::Center
    $f.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
    # v24.4: DrawString only accepts RectangleF here. A Rectangle throws on the
    # PS 5.1 binder (no implicit Rectangle->RectangleF in method-argument
    # conversion) - this was the v24.3 on-paint crash dialog.
    $rectangleF = New-Object System.Drawing.RectangleF([float]$x, [float]$y, [float]$w, [float]$h)
    $g.DrawString($text, $font, $b, $rectangleF, $f)
    $b.Dispose(); $f.Dispose()
}

function Draw-TxtC($g, $text, $font, $color, $x, $y, $w, $h) {
    Draw-Txt $g $text $font $color $x $y $w $h ([System.Drawing.StringAlignment]::Center)
}

function Draw-Watermark($g, $w, $h) {
    $font = $script:Fonts.Water
    $brush = New-Object System.Drawing.SolidBrush($script:Theme.WmColor)
    $g.RotateTransform(-28)
    for ($y = -400; $y -lt $h + 400; $y += 75) {
        $row = [Math]::Floor($y / 75)
        $xOff = 150
        if (($row % 2) -eq 0) { $xOff = 0 }
        for ($x = -700; $x -lt $w + 700; $x += 320) {
            # v24.4: DrawString has NO (string, Font, Brush, float x, float y)
            # overload - the two coordinates must be one PointF struct.
            $pointF = New-Object System.Drawing.PointF([float]($x + $xOff), [float]$y)
            $g.DrawString('APEX-OPTIMIZER', $font, $brush, $pointF)
        }
    }
    $g.ResetTransform()
    $brush.Dispose()
}

function Draw-AmbientOrbs($g, [int]$w, [int]$h) {
    # Slow-drifting translucent accent orbs painted on tab backgrounds.
    $tick = [int]$script:State.Gui.OrbTick
    $t = $tick * 0.05
    $defs = @(
        @(0.20, 0.28, 150, 10),
        @(0.80, 0.22, 190, 7),
        @(0.55, 0.85, 220, 5)
    )
    for ($i = 0; $i -lt 3; $i++) {
        $d = $defs[$i]
        $cx = [int]($w * $d[0] + [Math]::Sin($t + $i * 2.1) * ($w * 0.06))
        $cy = [int]($h * $d[1] + [Math]::Cos($t * 0.8 + $i * 1.7) * ($h * 0.05))
        $rad = [int]($d[2] * (1 + 0.08 * [Math]::Sin($t * 1.3 + $i)))
        $alpha = [int]$d[3]
        if ($rad -lt 20) { $rad = 20 }
        $rect = New-Object System.Drawing.Rectangle(($cx - $rad), ($cy - $rad), ($rad * 2), ($rad * 2))
        $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, ([System.Drawing.Color]::FromArgb($alpha, 0, 212, 255)), ([System.Drawing.Color]::FromArgb(0, 0, 212, 255)), [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
        $g.FillEllipse($gb, $rect)
        $gb.Dispose()
    }
}

function Draw-SwitchFx($g, [int]$w) {
    # Brief accent sweep line at the top of the content host after a tab switch.
    if (-not $script:State.Settings.ScrollAnimations) { return }
    $age = [int]$script:State.Gui.OrbTick - [int]$script:State.Gui.FxTick
    if ($age -lt 0 -or $age -gt 10) { return }
    $a = (10 - $age) * 16
    if ($a -gt 255) { $a = 255 }
    $b = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($a, 0, 212, 255))
    $g.FillRectangle($b, 0, 0, $w, 2)
    $b2 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(([int]($a / 2)), 0, 212, 255))
    $g.FillRectangle($b2, 0, 2, $w, 1)
    $b.Dispose(); $b2.Dispose()
}

function Get-RiskColor([string]$r) {
    switch ($r) { 'Low' { return $script:Theme.Success } 'Medium' { return $script:Theme.Warning } 'High' { return $script:Theme.Danger } default { return $script:Theme.SubText } }
}

function Get-StatusColor([string]$s) {
    switch ($s) {
        'Applied'   { return $script:Theme.Success }
        'Selected'  { return $script:Theme.Accent }
        'Failed'    { return $script:Theme.Danger }
        'Restored'  { return $script:Theme.Warning }
        'Incompatible' { return $script:Theme.SubDim }
        default     { return $script:Theme.SubText }
    }
}

function Get-ScoreColor([int]$s) {
    if ($s -ge 90) { return $script:Theme.Success }
    if ($s -ge 75) { return $script:Theme.Accent }
    if ($s -ge 60) { return $script:Theme.Warning }
    if ($s -ge 40) { return [System.Drawing.Color]::FromArgb(255, 140, 0) }
    return $script:Theme.Danger
}

function Get-Grade([int]$s) {
    if ($s -ge 90) { return 'A' }
    if ($s -ge 75) { return 'B' }
    if ($s -ge 60) { return 'C' }
    if ($s -ge 40) { return 'D' }
    return 'F'
}

#endregion
