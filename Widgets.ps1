#region --- Widgets.ps1 - Styled Control Helpers (v24.0 PS5.1+ Clean) ---
# Simple functions creating standard WinForms controls with Paint event handlers.
# No custom classes = no PS 5.1 class-scope bugs. All handlers use $this + $script:.
# v24.1: control state is stored in a NoteProperty (NfbState) instead of Tag, so
# callers can freely use .Tag for their own data without breaking custom painting.

function Enable-DoubleBuffer {
    param($Ctrl)
    if ($null -eq $Ctrl) { return }
    try {
        $prop = $Ctrl.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic,Public')
        if ($prop) { $prop.SetValue($Ctrl, $true, $null) }
    } catch { }
}

# -- Styled Panel --
function New-Panel {
    param([int]$W = 840, [int]$H = 100, [int]$Radius = 8, $Border = $script:Theme.BorderC)
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size($W, $H)
    $p.BackColor = $script:Theme.Panel
    Enable-DoubleBuffer $p
    # Per-control paint state (PS 5.1 event handlers cannot see function locals,
    # and GetNewClosure would break $script: resolution - so state lives on the control).
    Add-Member -InputObject $p -NotePropertyMembers @{ NfbState = @{ R = $Radius; Brd = $Border } } -Force
    $p.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $rect = $this.ClientRectangle; $rect.Inflate(-1, -1)
        Draw-RRect $g $rect.X $rect.Y $rect.Width $rect.Height $st.R ([System.Drawing.Color]::FromArgb(220, 13, 17, 23)) $st.Brd 1
    })
    return $p
}

# -- Styled Button --
function New-Btn {
    param([string]$Text = '', [int]$W = 80, [int]$H = 26, $Acc = $script:Theme.Accent, [bool]$Primary = $false, [double]$FontSize = 8)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderSize = 0
    $b.Font = New-Object System.Drawing.Font('Segoe UI', $FontSize, [System.Drawing.FontStyle]::Bold)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    Enable-DoubleBuffer $b

    $st = @{ Acc = $Acc; Prim = $Primary; Hover = $false; Active = $false }
    Add-Member -InputObject $b -NotePropertyMembers @{ NfbState = $st } -Force

    if ($Primary) {
        $b.BackColor = [System.Drawing.Color]::FromArgb(0, 92, 112)
        $b.ForeColor = [System.Drawing.Color]::White
    } else {
        $b.BackColor = [System.Drawing.Color]::FromArgb(24, 30, 40)
        $b.ForeColor = $script:Theme.SubText
    }

    $b.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $r = $this.ClientRectangle; $r.Inflate(-1, -1)
        $a = $st.Acc
        $bdA = 35
        if ($st.Active) { $bdA = 170 } elseif ($st.Hover) { $bdA = 110 }
        $brd = [System.Drawing.Color]::FromArgb($bdA, $a.R, $a.G, $a.B)
        $path = Draw-RPath $r.X $r.Y $r.Width $r.Height 5
        if ($st.Active -or $st.Prim) {
            $glow = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(22, $a.R, $a.G, $a.B))
            $g.FillPath($glow, $path); $glow.Dispose()
        }
        $pn = New-Object System.Drawing.Pen($brd, 1)
        $g.DrawPath($pn, $path); $pn.Dispose(); $path.Dispose()
    })
    $b.Add_MouseEnter({
        $st = $this.NfbState
        if ($st) {
            $st.Hover = $true
            if (-not $st.Active -and -not $st.Prim) { $this.BackColor = [System.Drawing.Color]::FromArgb(34, 42, 56); $this.ForeColor = $st.Acc }
            $this.Invalidate()
        }
    })
    $b.Add_MouseLeave({
        $st = $this.NfbState
        if ($st) {
            $cr = $this.ClientRectangle
            $mp = $this.PointToClient([System.Windows.Forms.Control]::MousePosition)
            if ($cr.Contains($mp)) { return }
            $st.Hover = $false
            if (-not $st.Active -and -not $st.Prim) { $this.BackColor = [System.Drawing.Color]::FromArgb(24, 30, 40); $this.ForeColor = $script:Theme.SubText }
            $this.Invalidate()
        }
    })
    return $b
}

# -- Label --
function New-Lbl {
    param([string]$Text = '', $Font = $script:Fonts.Reg, $Color = $script:Theme.Text, [int]$W = 100, [int]$H = 16)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Font = $Font; $l.ForeColor = $Color; $l.Size = New-Object System.Drawing.Size($W, $H)
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}

# -- Risk Badge --
function New-RiskBadge {
    param([string]$Risk = 'Low', [int]$Score = 0, [int]$W = 60, [int]$H = 16)
    $p = New-Object System.Windows.Forms.Panel; $p.Size = New-Object System.Drawing.Size($W, $H)
    Enable-DoubleBuffer $p
    Add-Member -InputObject $p -NotePropertyMembers @{ NfbState = @{ Risk = $Risk; Score = $Score } } -Force
    $p.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $c = Get-RiskColor $st.Risk
        $bg = [System.Drawing.Color]::FromArgb(20, $c.R, $c.G, $c.B)
        Draw-RRect $g 0 0 $this.Width $this.Height 4 $bg ([System.Drawing.Color]::FromArgb(70, $c.R, $c.G, $c.B)) 1
        $db = New-Object System.Drawing.SolidBrush($c); $g.FillEllipse($db, 4, 5, 5, 5); $db.Dispose()
        $tx = $st.Risk.ToUpper()
        if ($st.Score -gt 0 -and $script:State.Settings.ShowRiskScores) { $tx += " $($st.Score)" }
        Draw-Txt $g $tx $script:Fonts.Tiny $c 12 0 ($this.Width - 14) $this.Height ([System.Drawing.StringAlignment]::Near)
    })
    return $p
}

# -- Progress Bar (single persistent Paint handler) --
function New-ProgBar {
    param([int]$W = 200, [int]$H = 6, $Col = $script:Theme.Accent, [int]$Max = 100, [int]$Val = 0, [string]$Lbl = '', [string]$ValTxt = '')
    $p = New-Object System.Windows.Forms.Panel
    $pH = $H
    if ($Lbl) { $pH = $H + 12 }
    $p.Size = New-Object System.Drawing.Size($W, $pH)
    Enable-DoubleBuffer $p
    Add-Member -InputObject $p -NotePropertyMembers @{ NfbState = @{ Max = $Max; Val = $Val; Col = $Col; Lbl = $Lbl; ValTxt = $ValTxt; BarH = $H } } -Force

    $p.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $barY = 0
        if ($st.Lbl) {
            $barY = 12
            Draw-Txt $g $st.Lbl $script:Fonts.Tiny $script:Theme.SubDim 0 0 $this.Width 10 ([System.Drawing.StringAlignment]::Near)
        }
        if ($st.ValTxt) { Draw-Txt $g $st.ValTxt $script:Fonts.Mono $script:Theme.Text 0 0 $this.Width 10 ([System.Drawing.StringAlignment]::Far) }
        Draw-RRect $g 0 $barY $this.Width $st.BarH 2 ([System.Drawing.Color]::FromArgb(15, 255, 255, 255)) ([System.Drawing.Color]::Empty) 0
        $pct = 0.0
        if ($st.Max -gt 0) { $pct = [Math]::Min(1.0, $st.Val / $st.Max) }
        if ($pct -gt 0) {
            $fw = [int]($this.Width * $pct)
            if ($fw -lt 2) { $fw = 2 }
            $col = $st.Col
            $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Rectangle(0, $barY, $fw, $st.BarH)), ([System.Drawing.Color]::FromArgb(80, $col.R, $col.G, $col.B)), $col, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
            $fp = Draw-RPath 0 $barY $fw $st.BarH 2
            $g.FillPath($gb, $fp); $gb.Dispose(); $fp.Dispose()
        }
    })
    return $p
}

# -- Update a ProgBar's value (updates NfbState only, no handler re-add) --
function Set-ProgBar {
    param($Bar, [int]$Val, [string]$ValTxt = '')
    if ($Bar -and $Bar.NfbState) {
        $Bar.NfbState.Val = $Val
        if ($ValTxt) { $Bar.NfbState.ValTxt = $ValTxt }
        $Bar.Invalidate()
    }
}

# -- Impact Meter --
function New-Impact {
    param([string]$Lbl = '', [string]$Val = 'Low', [bool]$Neg = $false, [int]$W = 58, [int]$H = 22)
    $p = New-Object System.Windows.Forms.Panel; $p.Size = New-Object System.Drawing.Size($W, $H)
    Enable-DoubleBuffer $p
    Add-Member -InputObject $p -NotePropertyMembers @{ NfbState = @{ Lbl = $Lbl; Val = $Val; Neg = $Neg } } -Force
    $p.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $bars = 1
        switch ($st.Val) { 'Low' { $bars = 1 } 'Medium' { $bars = 2 } 'High' { $bars = 3 } default { $bars = 1 } }
        $c = $script:Theme.SubDim
        switch ($st.Val) {
            'High'   { $c = $script:Theme.Success; if ($st.Neg) { $c = $script:Theme.Danger } }
            'Medium' { $c = $script:Theme.Accent; if ($st.Neg) { $c = $script:Theme.Warning } }
            default  { $c = $script:Theme.SubDim }
        }
        Draw-Txt $g $st.Lbl $script:Fonts.Tiny $script:Theme.SubDim 0 0 $this.Width 8 ([System.Drawing.StringAlignment]::Near)
        Draw-Txt $g $st.Val $script:Fonts.Tiny $c 0 0 $this.Width 8 ([System.Drawing.StringAlignment]::Far)
        $bw = [int](($this.Width - 4) / 3)
        for ($i = 0; $i -lt 3; $i++) {
            $bc = [System.Drawing.Color]::FromArgb(15, 255, 255, 255)
            if ($i -lt $bars) { $bc = $c }
            Draw-RRect $g ($i * ($bw + 2)) 11 $bw 3 1 $bc ([System.Drawing.Color]::Empty) 0
        }
    })
    return $p
}

# -- Ring Gauge (health score etc.) --
function New-RingGauge {
    param([int]$Size = 84, [int]$Val = 0, [string]$Label = '')
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size($Size, $Size)
    Enable-DoubleBuffer $p
    Add-Member -InputObject $p -NotePropertyMembers @{ NfbState = @{ Val = $Val; Label = $Label } } -Force
    $p.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $side = [Math]::Min($this.Width, $this.Height)
        $pad = 5
        $d = $side - ($pad * 2)
        if ($d -lt 10) { $d = 10 }
        $rect = New-Object System.Drawing.Rectangle($pad, $pad, $d, $d)
        $c = Get-ScoreColor $st.Val
        $track = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(25, 255, 255, 255), 5)
        $track.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $track.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        $g.DrawArc($track, $rect, -90, 360); $track.Dispose()
        $pct = [Math]::Min(1.0, [Math]::Max(0.0, $st.Val / 100.0))
        $sweep = [int](360 * $pct)
        if ($sweep -gt 2) {
            $pen = New-Object System.Drawing.Pen($c, 5)
            $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
            $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
            $g.DrawArc($pen, $rect, -90, $sweep); $pen.Dispose()
        }
        Draw-TxtC $g "$($st.Val)" $script:Fonts.Big $c 0 ([int]($this.Height * 0.26)) $this.Width ([int]($this.Height * 0.32))
        if ($st.Label) { Draw-TxtC $g $st.Label $script:Fonts.Tiny $script:Theme.SubText 0 ([int]($this.Height * 0.60)) $this.Width ([int]($this.Height * 0.22)) }
    })
    return $p
}

function Set-RingGauge {
    param($G, [int]$Val, [string]$Label = '')
    if ($G -and $G.NfbState) {
        $G.NfbState.Val = $Val
        if ($Label) { $G.NfbState.Label = $Label }
        $G.Invalidate()
    }
}

# -- Sparkline (live CPU history in the status bar) --
function New-Sparkline {
    param([int]$W = 110, [int]$H = 20, $Col = $script:Theme.Accent, [int]$Max = 100)
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size($W, $H)
    Enable-DoubleBuffer $p
    Add-Member -InputObject $p -NotePropertyMembers @{ NfbState = @{ Values = [System.Collections.Generic.List[double]]::new(); Max = $Max; Col = $Col } } -Force
    $p.Add_Paint({
        $st = $this.NfbState
        if (-not $st) { return }
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $bp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(20, 255, 255, 255), 1)
        $g.DrawLine($bp, 0, ($this.Height - 1), $this.Width, ($this.Height - 1)); $bp.Dispose()
        $vals = $st.Values
        if ($vals.Count -ge 2) {
            $n = $vals.Count
            $pts = New-Object 'System.Drawing.PointF[]' $n
            $step = $this.Width / [double]($n - 1)
            for ($i = 0; $i -lt $n; $i++) {
                $v = $vals[$i]
                if ($v -gt $st.Max) { $v = $st.Max }
                if ($v -lt 0) { $v = 0 }
                $y = $this.Height - 2 - (($v / $st.Max) * ($this.Height - 4))
                $pts[$i] = New-Object System.Drawing.PointF(([float]($i * $step)), ([float]$y))
            }
            $pn = New-Object System.Drawing.Pen($st.Col, 1.5)
            $g.DrawLines($pn, $pts); $pn.Dispose()
        }
    })
    return $p
}

function Push-Sparkline {
    param($Sp, [double]$Val)
    if ($Sp -and $Sp.NfbState) {
        $Sp.NfbState.Values.Add($Val)
        while ($Sp.NfbState.Values.Count -gt 40) { $Sp.NfbState.Values.RemoveAt(0) }
        $Sp.Invalidate()
    }
}

#endregion
