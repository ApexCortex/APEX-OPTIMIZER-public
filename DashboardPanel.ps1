#region --- DashboardPanel.ps1 - Dashboard (v24.1 Clean, No [NfbDraw]) ---

function New-DashboardPanel {
    param($OnDryRun, $OnPreApply)
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Dock = [System.Windows.Forms.DockStyle]::Fill; $panel.BackColor = $script:Theme.Bg; $panel.AutoScroll = $true
    $panel.Padding = New-Object System.Windows.Forms.Padding(12)
    $panel.Add_Paint({
        $g = $_.Graphics
        Draw-Watermark $g $this.Width $this.Height
        if ($script:State.Settings.AmbientOrbs) { Draw-AmbientOrbs $g $this.Width $this.Height }
        Draw-SwitchFx $g $this.Width
    })
    $flow = New-Object System.Windows.Forms.FlowLayoutPanel
    $flow.Dock = [System.Windows.Forms.DockStyle]::Fill; $flow.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $flow.WrapContents = $false; $flow.AutoScroll = $true; $flow.BackColor = [System.Drawing.Color]::Transparent
    Enable-DoubleBuffer $flow
    $panel.Controls.Add($flow)
    $flow.Controls.Add((New-HeroPanel $OnDryRun $OnPreApply))
    $flow.Controls.Add((New-HealthScore))
    $flow.Controls.Add((New-SystemInfo))
    $flow.Controls.Add((New-StatsAndActions))
    $flow.Controls.Add((New-Distribution))
    $flow.Controls.Add((New-WhatIf))
    $script:GuiDashboard = @{ Flow = $flow }
    return $panel
}

function New-HeroPanel {
    param($OnDryRun, $OnPreApply)
    $p = New-Panel 840 90; $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)

    $logo = New-Object System.Windows.Forms.Panel
    $logo.Location = New-Object System.Drawing.Point(12, 12); $logo.Size = New-Object System.Drawing.Size(44, 44)
    Enable-DoubleBuffer $logo
    $logo.Add_Paint({
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $r = New-Object System.Drawing.Rectangle(0, 0, 42, 42)
        $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, ([System.Drawing.Color]::FromArgb(30, 0, 212, 255)), $script:Theme.Panel, [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
        $path = Draw-RPath $r.X $r.Y $r.Width $r.Height 10; $g.FillPath($gb, $path); $gb.Dispose()
        $pn = New-Object System.Drawing.Pen(([System.Drawing.Color]::FromArgb(50, 0, 212, 255)), 1); $g.DrawPath($pn, $path); $pn.Dispose(); $path.Dispose()
        Draw-TxtC $g '>' $script:Fonts.Hero $script:Theme.Accent 0 0 42 42
    })
    $p.Controls.Add($logo)

    $titleLbl = New-Lbl "$($script:Const.AppName)  v$($script:Const.Version)" $script:Fonts.Title $script:Theme.Text 400 22
    $titleLbl.Location = New-Object System.Drawing.Point(66, 10)
    $p.Controls.Add($titleLbl)

    $subLbl = New-Lbl 'Windows Optimization Control Panel' $script:Fonts.Small $script:Theme.SubText 400 16
    $subLbl.Location = New-Object System.Drawing.Point(66, 32)
    $p.Controls.Add($subLbl)

    $stats = New-Lbl 'Loading catalog...' $script:Fonts.Tiny $script:Theme.SubDim 400 14
    $stats.Name = 'HeroStats'; $stats.Location = New-Object System.Drawing.Point(66, 50)
    $p.Controls.Add($stats)

    $ad = New-Lbl 'Elevated' $script:Fonts.Small $script:Theme.Success 70 16
    $ad.Name = 'HeroAdmin'
    $ad.Location = New-Object System.Drawing.Point(715, 14)
    $ad.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $p.Controls.Add($ad)

    $tb = New-ActionToolbar $OnDryRun $OnPreApply
    $tb.Location = New-Object System.Drawing.Point(12, 62)
    $p.Controls.Add($tb)
    return $p
}

function New-HealthScore {
    $p = New-Panel 840 140; $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $t = New-Lbl 'Configuration Preview' $script:Fonts.Bold $script:Theme.Text 300 16
    $t.Location = New-Object System.Drawing.Point(12, 8)
    $p.Controls.Add($t)
    $st = New-Lbl 'Illustrative model; not measured performance' $script:Fonts.Tiny $script:Theme.SubDim 300 12
    $st.Location = New-Object System.Drawing.Point(350, 10)
    $p.Controls.Add($st)

    $ring = New-RingGauge 104 0 'Grade F'
    $ring.Name = 'HRing'
    $ring.Location = New-Object System.Drawing.Point(14, 28)
    $p.Controls.Add($ring)

    $factors = @('Coverage', 'Risk model', 'Restore model', 'Selections')
    for ($i = 0; $i -lt 4; $i++) {
        $y = 36 + ($i * 22)
        $fl = New-Lbl $factors[$i] $script:Fonts.Small $script:Theme.SubText 70 14
        $fl.Location = New-Object System.Drawing.Point(140, $y)
        $p.Controls.Add($fl)
        $bar = New-ProgBar 380 6 $script:Theme.Accent 100 0
        $bar.Location = New-Object System.Drawing.Point(215, ($y + 3))
        $bar.Name = "HBar$i"
        $p.Controls.Add($bar)
        $vl = New-Lbl '0/100' $script:Fonts.Mono $script:Theme.Text 60 14
        $vl.Location = New-Object System.Drawing.Point(605, $y)
        $vl.Name = "HVal$i"
        $p.Controls.Add($vl)
    }
    $sum = New-Lbl 'No tweaks applied yet.' $script:Fonts.Tiny $script:Theme.SubDim 600 12
    $sum.Location = New-Object System.Drawing.Point(140, 122)
    $sum.Name = 'HSum'
    $p.Controls.Add($sum)
    return $p
}

function New-SystemInfo {
    $p = New-Panel 840 118; $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $t = New-Lbl 'System Information' $script:Fonts.Bold $script:Theme.Text 300 16
    $t.Location = New-Object System.Drawing.Point(12, 8)
    $p.Controls.Add($t)
    $st = New-Lbl 'Detected hardware & environment' $script:Fonts.Tiny $script:Theme.SubDim 300 12
    $st.Location = New-Object System.Drawing.Point(12, 26)
    $p.Controls.Add($st)
    $keys = @('CPU', 'THREADS', 'MEMORY', 'GPU', 'STORAGE', 'OS', 'POWER', 'SECURITY')
    for ($i = 0; $i -lt 8; $i++) {
        $col = $i % 4; $row = [Math]::Floor($i / 4)
        $card = New-Panel 200 38 6
        $card.Location = New-Object System.Drawing.Point((12 + ($col * 205)), (42 + ($row * 34)))
        $kl = New-Lbl $keys[$i] $script:Fonts.Tiny $script:Theme.SubDim 184 10
        $kl.Location = New-Object System.Drawing.Point(8, 3)
        $card.Controls.Add($kl)
        $vl = New-Lbl 'Scanning...' $script:Fonts.Bold $script:Theme.Text 184 16
        $vl.Location = New-Object System.Drawing.Point(8, 14)
        $vl.Name = "InfoLbl$i"
        $card.Controls.Add($vl)
        $p.Controls.Add($card)
    }
    return $p
}

function New-StatsAndActions {
    $c = New-Object System.Windows.Forms.Panel
    $c.Width = 840; $c.Height = 140; $c.BackColor = [System.Drawing.Color]::Transparent
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)

    $sp = New-Panel 540 140; $sp.Location = New-Object System.Drawing.Point(0, 0)
    $t = New-Lbl 'Optimization Statistics' $script:Fonts.Bold $script:Theme.Text 300 16
    $t.Location = New-Object System.Drawing.Point(12, 8)
    $sp.Controls.Add($t)
    $statItems = @(
        @('Total', 0, $script:Theme.SubText),
        @('Recommended', 0, $script:Theme.Success),
        @('Selected', 0, $script:Theme.Accent),
        @('Applied', 0, $script:Theme.Success),
        @('Failed', 0, $script:Theme.Danger),
        @('Incompatible', 0, $script:Theme.Warning)
    )
    for ($i = 0; $i -lt 6; $i++) {
        $s = $statItems[$i]
        $col = $i % 3; $row = [Math]::Floor($i / 3)
        $card = New-Panel 168 36 6
        $card.Location = New-Object System.Drawing.Point((12 + ($col * 173)), (34 + ($row * 48)))
        $card.Name = "Stat$i"
        $kl = New-Lbl $s[0].ToUpper() $script:Fonts.Tiny $script:Theme.SubDim 154 10
        $kl.Location = New-Object System.Drawing.Point(8, 3)
        $card.Controls.Add($kl)
        $val = New-Lbl "$($s[1])" $script:Fonts.Big $s[2] 154 22
        $val.Location = New-Object System.Drawing.Point(8, 12)
        $val.Name = 'SVal'
        $card.Controls.Add($val)
        $sp.Controls.Add($card)
    }
    $c.Controls.Add($sp)

    $qa = New-Panel 280 140; $qa.Location = New-Object System.Drawing.Point(550, 0)
    $t2 = New-Lbl 'Quick Actions' $script:Fonts.Bold $script:Theme.Text 200 16
    $t2.Location = New-Object System.Drawing.Point(12, 8)
    $qa.Controls.Add($t2)
    $acts = @('Scan System', 'Recommended', 'Dry Run', 'Core Baseline', 'Restore All', 'View Logs')
    for ($i = 0; $i -lt 6; $i++) {
        $b = New-Btn $acts[$i] 255 18 $script:Theme.Accent $false 7.5
        $b.Location = New-Object System.Drawing.Point(12, (30 + ($i * 18)))
        $b.Tag = $acts[$i]
        if($acts[$i] -eq 'Core Baseline'){$b.Text='Core Baseline - unavailable';$b.Enabled=$false}
        $b.Add_Click({ Invoke-QuickAction $this.Tag })
        $qa.Controls.Add($b)
    }
    $c.Controls.Add($qa)
    return $c
}

function New-Distribution {
    $p = New-Panel 840 120; $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $t = New-Lbl 'Tweak Distribution' $script:Fonts.Bold $script:Theme.Text 300 16
    $t.Location = New-Object System.Drawing.Point(12, 8)
    $p.Controls.Add($t)
    $st = New-Lbl 'Catalog breakdown by category' $script:Fonts.Tiny $script:Theme.SubDim 300 12
    $st.Location = New-Object System.Drawing.Point(12, 26)
    $p.Controls.Add($st)
    $cats = @('Performance', 'Stability', 'Gaming', 'Memory', 'Storage', 'Network', 'Advanced')
    $cols = @($script:Theme.Warning, $script:Theme.Success, $script:Theme.Danger, $script:Theme.Purple, ([System.Drawing.Color]::FromArgb(128, 255, 219)), $script:Theme.Accent2, ([System.Drawing.Color]::FromArgb(255, 140, 0)))
    for ($i = 0; $i -lt 7; $i++) {
        $y = 44 + ($i * 10)
        $cl = New-Lbl $cats[$i] $script:Fonts.Tiny $script:Theme.SubText 65 10
        $cl.Location = New-Object System.Drawing.Point(12, $y)
        $p.Controls.Add($cl)
        $bar = New-ProgBar 500 6 $cols[$i] 72 0
        $bar.Location = New-Object System.Drawing.Point(80, ($y + 1))
        $bar.Name = "DBar$i"
        $p.Controls.Add($bar)
        $cnt = New-Lbl '0' $script:Fonts.Mono $script:Theme.SubText 30 10
        $cnt.Location = New-Object System.Drawing.Point(590, $y)
        $cnt.Name = "DCnt$i"
        $p.Controls.Add($cnt)
    }
    return $p
}

function New-WhatIf {
    $p = New-Panel 840 130; $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $t = New-Lbl 'What-If Simulator' $script:Fonts.Bold $script:Theme.Text 300 16
    $t.Location = New-Object System.Drawing.Point(12, 8)
    $p.Controls.Add($t)
    $st = New-Lbl 'Illustrative configuration arithmetic; performance benefits are unmeasured' $script:Fonts.Tiny $script:Theme.SubDim 600 12
    $st.Location = New-Object System.Drawing.Point(12, 26)
    $p.Controls.Add($st)

    $curL = New-Lbl 'Current' $script:Fonts.Small $script:Theme.SubText 160 14
    $curL.Location = New-Object System.Drawing.Point(12, 76)
    $curL.Name = 'WICur'
    $p.Controls.Add($curL)
    $curVL = New-Lbl '0 / 100  Grade F' $script:Fonts.Bold $script:Theme.SubText 180 14
    $curVL.Location = New-Object System.Drawing.Point(12, 92)
    $curVL.Name = 'WICurV'
    $p.Controls.Add($curVL)
    $arrL = New-Lbl '-->' (New-Object System.Drawing.Font('Segoe UI', 14)) $script:Theme.Success 60 24
    $arrL.Location = New-Object System.Drawing.Point(150, 82)
    $arrL.Name = 'WIArr'
    $p.Controls.Add($arrL)
    $projL = New-Lbl 'Projected' $script:Fonts.Small $script:Theme.SubText 180 14
    $projL.Location = New-Object System.Drawing.Point(215, 76)
    $projL.Name = 'WIProj'
    $p.Controls.Add($projL)
    $projVL = New-Lbl '0 / 100  Grade F' $script:Fonts.Bold $script:Theme.SubText 180 14
    $projVL.Location = New-Object System.Drawing.Point(215, 92)
    $projVL.Name = 'WIProjV'
    $p.Controls.Add($projVL)
    $sumL = New-Lbl 'Select a scenario above.' $script:Fonts.Small $script:Theme.SubText 420 14
    $sumL.Location = New-Object System.Drawing.Point(405, 92)
    $sumL.Name = 'WISum'
    $p.Controls.Add($sumL)

    # 5.1 event handlers cannot see function locals - the three labels travel with
    # each button as NoteProperties; $this is the clicked button at invocation time.
    $wiHandler = {
        $scen = [string]$this.Tag
        $curVL = $this.WICur
        $projVL = $this.WIProj
        $sumL = $this.WISum
        $cur = Compute-HealthScore
        $proj = Get-ProjectedScore -Scenario $scen
        $curVL.Text = "$($cur.Overall) / 100  Grade $($cur.Grade)"
        $projVL.Text = "$($proj.Overall) / 100  Grade $($proj.Grade)"
        $delta = $proj.Overall - $cur.Overall
        $sign = '+'
        if ($delta -lt 0) { $sign = '' }
        $sumL.Text = "$sign$delta points ($($cur.Grade) -> $($proj.Grade)) - scenario: $scen"
        $col = $script:Theme.Success
        if ($delta -lt 0) { $col = $script:Theme.Danger }
        elseif ($delta -eq 0) { $col = $script:Theme.SubText }
        $projVL.ForeColor = $col
        $sumL.ForeColor = $col
    }

    $scen = @('Current', 'Recommended', 'Conservative', 'Gaming', 'Maximum', 'Cleared')
    for ($i = 0; $i -lt 6; $i++) {
        $b = New-Btn $scen[$i] 130 24 $script:Theme.Accent $false 7.5
        $b.Location = New-Object System.Drawing.Point((12 + ($i * 135)), 42)
        $b.Tag = $scen[$i]
        Add-Member -InputObject $b -NotePropertyMembers @{ WICur = $curVL; WIProj = $projVL; WISum = $sumL } -Force
        $b.Add_Click($wiHandler)
        $p.Controls.Add($b)
    }
    return $p
}

function Update-DashboardWidgets {
    if (-not $script:GuiDashboard) { return }
    $f = $script:GuiDashboard.Flow
    if (-not $f) { return }

    $total = 0; $sel = 0; $app = 0; $fl = 0; $rec = 0; $inc = 0
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            $total++
            if ($t.Selected) { $sel++ }
            if ($t.Status -eq 'Applied') { $app++ }
            if ($t.Status -eq 'Failed') { $fl++ }
            if ($t.Recommended) { $rec++ }
            if ($t.Incompatible) { $inc++ }
        }
    }

    $hs = $f.Controls.Find('HeroStats', $true)
    if ($hs -and $hs.Count -gt 0) { $hs[0].Text = "$total tweaks - $sel selected - $app applied" }
    $ha = $f.Controls.Find('HeroAdmin', $true)
    if ($ha -and $ha.Count -gt 0) {
        if ($script:State.Gui.IsAdmin) { $ha[0].Text = 'Elevated'; $ha[0].ForeColor = $script:Theme.Success }
        else { $ha[0].Text = 'Limited'; $ha[0].ForeColor = $script:Theme.Warning }
    }

    $h = Compute-HealthScore
    $ring = $f.Controls.Find('HRing', $true)
    if ($ring -and $ring.Count -gt 0) { Set-RingGauge $ring[0] $h.Overall "Grade $($h.Grade)" }
    $sm = $f.Controls.Find('HSum', $true)
    if ($sm -and $sm.Count -gt 0) { $sm[0].Text = $h.Summary }
    $fv = @($h.Coverage, $h.Security, $h.Stability, $h.Performance)
    for ($i = 0; $i -lt 4; $i++) {
        $bar = $f.Controls.Find("HBar$i", $true)
        if ($bar -and $bar.Count -gt 0) { Set-ProgBar $bar[0] $fv[$i] }
        $vl = $f.Controls.Find("HVal$i", $true)
        if ($vl -and $vl.Count -gt 0) { $vl[0].Text = "$($fv[$i])/100" }
    }

    $sv = @($total, $rec, $sel, $app, $fl, $inc)
    for ($i = 0; $i -lt 6; $i++) {
        $card = $f.Controls.Find("Stat$i", $true)
        if ($card -and $card.Count -gt 0) {
            $v = $card[0].Controls.Find('SVal', $true)
            if ($v -and $v.Count -gt 0) { $v[0].Text = "$($sv[$i])" }
        }
    }

    for ($i = 0; $i -lt 7; $i++) {
        $tk = $script:SidebarItems[$i + 1].Key
        $tc = 0
        foreach ($cat in $script:TweakCatalog.Keys) {
            foreach ($t in $script:TweakCatalog[$cat]) { if ($t.Tabs -contains $tk) { $tc++ } }
        }
        $bar = $f.Controls.Find("DBar$i", $true)
        if ($bar -and $bar.Count -gt 0) { Set-ProgBar $bar[0] $tc }
        $cnt = $f.Controls.Find("DCnt$i", $true)
        if ($cnt -and $cnt.Count -gt 0) { $cnt[0].Text = "$tc" }
    }

    # System information cards
    $m = $script:State.Machine
    $cpuTxt = Shorten-Text $m.CPU 26
    $gpuTxt = Shorten-Text $m.GPU 26
    $stoTxt = 'Scanning...'
    if ($m.StorageTotal -gt 0) { $stoTxt = "$($m.StorageType) $($m.StorageFree)/$($m.StorageTotal) GB" }
    $secTxt = "BitLocker: $($m.BitLockerEnabled)"
    if ($null -eq $m.BitLockerEnabled) { $secTxt = 'BitLocker: Unknown' }
    $coresTxt='Unknown';if($m.Cores -gt 0){$coresTxt="$($m.Cores) threads"}
    $ramTxt='Unknown';if($m.RAM -gt 0){$ramTxt="$($m.RAM) GB RAM"}
    $vals = @($cpuTxt, $coresTxt, $ramTxt, $gpuTxt, $stoTxt, "Build $($m.Build)", "$($m.DeviceType) / $($m.PowerPlan)", $secTxt)
    for ($i = 0; $i -lt 8; $i++) {
        $c2 = $f.Controls.Find("InfoLbl$i", $true)
        if ($c2 -and $c2.Count -gt 0) { $c2[0].Text = $vals[$i] }
    }
}

function Shorten-Text { param([string]$s, [int]$Max)
    if ([string]::IsNullOrEmpty($s)) { return 'Unknown' }
    if ($s.Length -le $Max) { return $s }
    return ($s.Substring(0, [Math]::Max(1, $Max - 3)) + '...')
}

#region --- Health score computation ---

function Get-CatalogCounts { param([string[]]$AssumeApplied = @())
    $rec = 0; $recApp = 0; $applied = 0; $hr = 0; $ir = 0; $hs = 0
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            $isRec = [bool]$t.Recommended
            if ($isRec) { $rec++ }
            $isApplied = ($t.Status -eq 'Applied') -or (@($AssumeApplied) -contains $t.Name)
            if ($isApplied) {
                $applied++
                if ($isRec) { $recApp++ }
                if ($t.Risk -eq 'High') { $hr++ }
                if (-not $t.CanAutoRestore) { $ir++ }
                if ($t.SecurityImpact -eq 'High') { $hs++ }
            }
        }
    }
    return @{ Rec = $rec; RecApplied = $recApp; Applied = $applied; HighRisk = $hr; Irreversible = $ir; HighSec = $hs }
}

function Get-HealthFromCounts {
    param([int]$Rec, [int]$RecApplied, [int]$Applied, [int]$HighRisk, [int]$Irreversible, [int]$HighSec)
    $cov = 0
    if ($Rec -gt 0) { $cov = [int][Math]::Round(($RecApplied / $Rec) * 100) }
    $sec = [Math]::Max(0, 100 - $HighSec * 18 - $HighRisk * 5)
    $sta = [Math]::Max(0, 100 - $Irreversible * 12 - $HighRisk * 8)
    $perf = [int][Math]::Min(100, [Math]::Round($Applied * 1.5))
    $ov = [int][Math]::Round($cov * 0.35 + $sec * 0.25 + $sta * 0.2 + $perf * 0.2)
    return @{ Overall = $ov; Coverage = $cov; Security = $sec; Stability = $sta; Performance = $perf; Grade = (Get-Grade $ov) }
}

function Compute-HealthScore {
    $c = Get-CatalogCounts
    $s = Get-HealthFromCounts -Rec $c.Rec -RecApplied $c.RecApplied -Applied $c.Applied -HighRisk $c.HighRisk -Irreversible $c.Irreversible -HighSec $c.HighSec
    $smry = 'No tweaks applied yet.'
    if ($c.Applied -gt 0) {
        if ($s.Overall -ge 90) { $smry = "Excellent - $($c.Applied) applied." }
        elseif ($s.Overall -ge 75) { $smry = "Good - $($c.Applied) applied." }
        elseif ($s.Overall -ge 60) { $smry = "Fair - $($c.Applied) applied." }
        else { $smry = "Poor - $($c.Applied) applied." }
    }
    $s.Summary = "$($c.Applied) configured. Performance, security and stability have not been measured by this score."
    return $s
}

function Get-ProjectedScore { param([string]$Scenario)
    $ids = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            $take = $false
            switch ($Scenario) {
                'Current'      { $take = ($t.Status -eq 'Applied') }
                'Recommended'  { $take = [bool]$t.Recommended }
                'Conservative' { $take = ([bool]$t.Recommended -and $t.Risk -eq 'Low' -and $t.SecurityImpact -ne 'High') }
                'Gaming'       { $take = ($t.Contains('RecommendedFor') -and @($t.RecommendedFor) -contains 'Gaming') }
                'Maximum'      { $take = $true }
                'Cleared'      { $take = $false }
            }
            if ($take) { $ids += $t.Name }
        }
    }
    $c = Get-CatalogCounts -AssumeApplied $ids
    return Get-HealthFromCounts -Rec $c.Rec -RecApplied $c.RecApplied -Applied $c.Applied -HighRisk $c.HighRisk -Irreversible $c.Irreversible -HighSec $c.HighSec
}

#endregion

#endregion
