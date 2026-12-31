#region --- Dialogs.ps1 - All Dialogs (v24.1 PS5.1+ Compatible) ---

function New-WmForm {
    param([string]$Title, [int]$W, [int]$H)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title; $f.Size = New-Object System.Drawing.Size($W, $H)
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $f.BackColor = $script:Theme.Panel; $f.Font = $script:Fonts.Reg
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog; $f.MaximizeBox = $false
    $f.KeyPreview = $true
    $f.Add_Paint({ $g = $_.Graphics; Draw-Watermark $g $this.Width $this.Height })
    $f.Add_KeyDown({ if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) { $this.Close() } })
    return $f
}

function Show-PreApplyDialog {
    param([string[]]$Ids)
    $f = New-WmForm 'Pre-Apply Review' 620 520
    $title = New-Lbl 'Pre-Apply Review' $script:Fonts.Title $script:Theme.Text 500 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $sub = New-Lbl "Review $(@($Ids).Count) tweak(s) before applying. Current values are backed up automatically." $script:Fonts.Small $script:Theme.SubText 560 16
    $sub.Location = New-Object System.Drawing.Point(16, 38)
    $f.Controls.Add($sub)

    $counts = @{ Low = 0; Medium = 0; High = 0 }
    foreach ($id in @($Ids)) { $t = Find-TweakById $id; if ($t) { $counts[$t.Risk]++ } }
    $stats = @(
        @('Total', @($Ids).Count, $script:Theme.Text),
        @('Low', $counts.Low, $script:Theme.Success),
        @('Medium', $counts.Medium, $script:Theme.Warning),
        @('High', $counts.High, $script:Theme.Danger)
    )
    for ($i = 0; $i -lt 4; $i++) {
        $s = $stats[$i]
        $card = New-Panel 135 40 6
        $card.Location = New-Object System.Drawing.Point((16 + ($i * 140)), 62)
        $vLbl = New-Lbl "$($s[1])" $script:Fonts.Big $s[2] 127 22
        $vLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $vLbl.Location = New-Object System.Drawing.Point(4, 4)
        $card.Controls.Add($vLbl)
        $lLbl = New-Lbl $s[0].ToUpper() $script:Fonts.Tiny $script:Theme.SubDim 127 10
        $lLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $lLbl.Location = New-Object System.Drawing.Point(4, 26)
        $card.Controls.Add($lLbl)
        $f.Controls.Add($card)
    }

    $lp = New-Object System.Windows.Forms.Panel
    $lp.Location = New-Object System.Drawing.Point(16, 112); $lp.Size = New-Object System.Drawing.Size(580, 340)
    $lp.BackColor = $script:Theme.BgDeep; $lp.AutoScroll = $true
    $f.Controls.Add($lp)
    $lf = New-Object System.Windows.Forms.FlowLayoutPanel
    $lf.Dock = [System.Windows.Forms.DockStyle]::Fill; $lf.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $lf.WrapContents = $false; $lf.AutoScroll = $true; $lf.BackColor = [System.Drawing.Color]::Transparent
    $lp.Controls.Add($lf)
    foreach ($id in @($Ids)) {
        $t = Find-TweakById $id
        if (-not $t) { continue }
        $row = New-Panel 560 26 5
        $nameLbl = New-Lbl $t.Name $script:Fonts.Small $script:Theme.Text 170 16
        $nameLbl.Location = New-Object System.Drawing.Point(8, 5)
        $row.Controls.Add($nameLbl)
        $unapplied = @()
        foreach ($dep in @($t.Dependencies)) {
            $d = Find-TweakById $dep
            if ($d -and $d.Status -ne 'Applied') { $unapplied += $dep }
        }
        if ($unapplied.Count -gt 0) {
            $depLbl = New-Lbl "needs: $($unapplied -join ', ')" $script:Fonts.Tiny $script:Theme.Warning 170 16
            $depLbl.Location = New-Object System.Drawing.Point(185, 7)
            $row.Controls.Add($depLbl)
        } else {
            $tipLbl = New-Lbl ($t.Desc) $script:Fonts.Tiny $script:Theme.SubDim 170 16
            $tipLbl.Location = New-Object System.Drawing.Point(185, 7)
            $row.Controls.Add($tipLbl)
        }
        $rb = New-RiskBadge $t.Risk $t.RiskScore 60 16
        $rb.Location = New-Object System.Drawing.Point(490, 5)
        $row.Controls.Add($rb)
        $lf.Controls.Add($row)
    }

    $dr = New-Btn 'Dry Run' 110 30 $script:Theme.Accent $false 8
    $dr.Location = New-Object System.Drawing.Point(16, 466)
    $dr.Add_Click({ $this.FindForm().Tag = 'dryrun'; $this.FindForm().Close() })
    $f.Controls.Add($dr)
    $ca = New-Btn 'Cancel' 100 30 $script:Theme.SubText $false 8
    $ca.Location = New-Object System.Drawing.Point(340, 466)
    $ca.Add_Click({ $this.FindForm().Tag = 'cancel'; $this.FindForm().Close() })
    $f.Controls.Add($ca)
    $ap = New-Btn "Apply $(@($Ids).Count)" 130 30 $script:Theme.Accent $true 8
    $ap.Location = New-Object System.Drawing.Point(450, 466)
    $ap.Add_Click({ $this.FindForm().Tag = 'apply'; $this.FindForm().Close() })
    $f.Controls.Add($ap)
    $f.ShowDialog() | Out-Null
    return $f.Tag
}

function Show-DryRunDialog {
    param($Result,[switch]$BuildOnly)
    $f = New-WmForm 'Dry Run Preview' 720 500
    $title = New-Lbl 'Dry Run Preview' $script:Fonts.Title $script:Theme.Text 600 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $sub = New-Lbl "Read-only preview of $($Result.TotalCount) option(s). Applying rechecks these exact originals." $script:Fonts.Small $script:Theme.SubText 660 16
    $sub.Location = New-Object System.Drawing.Point(16, 38)
    $f.Controls.Add($sub)

    $lp = New-Object System.Windows.Forms.Panel
    $lp.Location = New-Object System.Drawing.Point(16, 62); $lp.Size = New-Object System.Drawing.Size(680, 360)
    $lp.BackColor = $script:Theme.BgDeep; $lp.AutoScroll = $true
    $f.Controls.Add($lp)
    $lf = New-Object System.Windows.Forms.FlowLayoutPanel
    $lf.Dock = [System.Windows.Forms.DockStyle]::Fill; $lf.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $lf.WrapContents = $false; $lf.AutoScroll = $true; $lf.BackColor = [System.Drawing.Color]::Transparent
    $lp.Controls.Add($lf)
    foreach ($item in $Result.Items) {
        $row = New-Panel 660 26 5
        $nLbl = New-Lbl $item.Title $script:Fonts.Bold $script:Theme.Text 175 16
        $nLbl.Location = New-Object System.Drawing.Point(8, 5)
        $row.Controls.Add($nLbl)
        $cLbl = New-Lbl $item.CurrentValue $script:Fonts.Mono $script:Theme.SubText 80 16
        $cLbl.Location = New-Object System.Drawing.Point(190, 5)
        $row.Controls.Add($cLbl)
        $aLbl = New-Lbl '->' $script:Fonts.Bold $script:Theme.Accent 24 16
        $aLbl.Location = New-Object System.Drawing.Point(275, 5)
        $row.Controls.Add($aLbl)
        $pTxt = $item.ProposedValue
        if ($item.RequiresReboot) { $pTxt = "$pTxt *" }
        $pColor = $script:Theme.Danger
        if ($item.Reversible) { $pColor = $script:Theme.Success }
        $pLbl = New-Lbl $pTxt $script:Fonts.Mono $pColor 110 16
        $pLbl.Location = New-Object System.Drawing.Point(305, 5)
        $row.Controls.Add($pLbl)
        $rb = New-RiskBadge $item.Risk $item.RiskScore 60 16
        $rb.Location = New-Object System.Drawing.Point(560, 5)
        $row.Controls.Add($rb)
        $lf.Controls.Add($row)
    }
    $cl = New-Btn 'Close' 100 30 $script:Theme.SubText $false 8
    $cl.Location = New-Object System.Drawing.Point(290, 440)
    $cl.Add_Click({ $this.FindForm().Tag = 'close'; $this.FindForm().Close() })
    $f.Controls.Add($cl)
    $available=@($Result.Items | Where-Object Available).Count
    $ap = New-Btn "Apply ($available)" 150 30 $script:Theme.Accent $true 8
    $ap.Name='PreviewApply';$ap.Enabled=($available -gt 0)
    $ap.Location = New-Object System.Drawing.Point(530, 440)
    $ap.Add_Click({ $this.FindForm().Tag = 'apply'; $this.FindForm().Close() })
    $f.Controls.Add($ap)
    if($BuildOnly){return $f}
    $f.ShowDialog() | Out-Null
    return $f.Tag
}

function Show-SettingsDialog {
    param($OnChanged = $null)
    $f = New-WmForm 'Settings' 460 470
    $title = New-Lbl 'Settings' $script:Fonts.Title $script:Theme.Text 400 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $sub = New-Lbl 'Customize the control panel behavior.' $script:Fonts.Small $script:Theme.SubText 400 16
    $sub.Location = New-Object System.Drawing.Point(16, 38)
    $f.Controls.Add($sub)

    $settings = @(
        @('Ambient orbs', 'Animated background orbs', 'AmbientOrbs'),
        @('Scroll animations', 'Accent sweep on tab switch', 'ScrollAnimations'),
        @('Auto-mark read', 'Mark activity read on open', 'AutoMarkRead'),
        @('Compact mode', 'Denser card spacing', 'CompactMode'),
        @('Risk scores', 'Show numerical risk score', 'ShowRiskScores')
    )
    for ($i = 0; $i -lt $settings.Count; $i++) {
        $s = $settings[$i]
        $y = 64 + ($i * 52)
        $card = New-Panel 420 44 6
        $card.Location = New-Object System.Drawing.Point(16, $y)
        $tLbl = New-Lbl $s[0] $script:Fonts.Bold $script:Theme.Text 330 14
        $tLbl.Location = New-Object System.Drawing.Point(12, 5)
        $card.Controls.Add($tLbl)
        $dLbl = New-Lbl $s[1] $script:Fonts.Tiny $script:Theme.SubDim 330 12
        $dLbl.Location = New-Object System.Drawing.Point(12, 22)
        $card.Controls.Add($dLbl)
        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.Location = New-Object System.Drawing.Point(378, 12)
        $cb.Size = New-Object System.Drawing.Size(20, 20)
        $cb.Checked = [bool]$script:State.Settings[$s[2]]
        $cb.Tag = $s[2]
        $cb.BackColor = [System.Drawing.Color]::Transparent
        $cb.Add_CheckedChanged({ $script:State.Settings[$this.Tag] = $this.Checked; Save-Settings })
        $card.Controls.Add($cb)
        $f.Controls.Add($card)
    }

    $y2 = 64 + ($settings.Count * 52)
    $card2 = New-Panel 420 44 6
    $card2.Location = New-Object System.Drawing.Point(16, $y2)
    $t2 = New-Lbl 'Live metrics interval' $script:Fonts.Bold $script:Theme.Text 250 14
    $t2.Location = New-Object System.Drawing.Point(12, 5)
    $card2.Controls.Add($t2)
    $d2 = New-Lbl 'How often CPU / RAM widgets refresh' $script:Fonts.Tiny $script:Theme.SubDim 250 12
    $d2.Location = New-Object System.Drawing.Point(12, 22)
    $card2.Controls.Add($d2)
    $combo = New-Object System.Windows.Forms.ComboBox
    $combo.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $combo.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $combo.BackColor = $script:Theme.BgDeep
    $combo.ForeColor = $script:Theme.Text
    $combo.Location = New-Object System.Drawing.Point(270, 11)
    $combo.Size = New-Object System.Drawing.Size(130, 22)
    $combo.Items.Add('Fast (1s)') | Out-Null
    $combo.Items.Add('Normal (2.2s)') | Out-Null
    $combo.Items.Add('Slow (5s)') | Out-Null
    $intervalVals = @(1000, 2200, 5000)
    $selIdx = 1
    for ($i = 0; $i -lt 3; $i++) { if ($intervalVals[$i] -eq [int]$script:State.Settings.MetricsIntervalMs) { $selIdx = $i } }
    $combo.SelectedIndex = $selIdx
    Add-Member -InputObject $combo -NotePropertyMembers @{ IntervalVals = $intervalVals } -Force
    $combo.Add_SelectedIndexChanged({
        $script:State.Settings.MetricsIntervalMs = $this.IntervalVals[$this.SelectedIndex]
        Save-Settings
    })
    $card2.Controls.Add($combo)
    $f.Controls.Add($card2)

    $dn = New-Btn 'Done' 100 28 $script:Theme.Accent $true 8
    $dn.Location = New-Object System.Drawing.Point(330, 392)
    $dn.Add_Click({ $this.FindForm().Close() })
    $f.Controls.Add($dn)
    $f.ShowDialog() | Out-Null
    if ($OnChanged) { & $OnChanged }
}

function Show-ShortcutHelpDialog {
    $f = New-WmForm 'Keyboard Shortcuts' 420 420
    $title = New-Lbl 'Keyboard Shortcuts' $script:Fonts.Title $script:Theme.Text 380 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $sc = @(
        @('Ctrl+K', 'Command palette'),
        @('Ctrl+F', 'Focus search'),
        @('Ctrl+A', 'Apply selected'),
        @('Ctrl+R', 'Reset selection'),
        @('Ctrl+Shift+R', 'Restore all'),
        @('Ctrl+B', 'Apply core baseline'),
        @('Ctrl+J', 'Activity feed'),
        @('F5', 'Scan system'),
        @('?', 'This help'),
        @('Esc', 'Close dialogs')
    )
    for ($i = 0; $i -lt $sc.Count; $i++) {
        $y = 46 + ($i * 30)
        $row = New-Object System.Windows.Forms.Panel
        $row.Location = New-Object System.Drawing.Point(16, $y)
        $row.Size = New-Object System.Drawing.Size(380, 26)
        $row.BackColor = [System.Drawing.Color]::FromArgb(10, 255, 255, 255)
        $dLbl = New-Lbl $sc[$i][1] $script:Fonts.Small $script:Theme.SubText 240 16
        $dLbl.Location = New-Object System.Drawing.Point(8, 5)
        $row.Controls.Add($dLbl)
        $kLbl = New-Lbl $sc[$i][0] $script:Fonts.Mono $script:Theme.Accent 120 16
        $kLbl.Location = New-Object System.Drawing.Point(255, 5)
        $kLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $row.Controls.Add($kLbl)
        $f.Controls.Add($row)
    }
    $cl = New-Btn 'Close' 90 28 $script:Theme.Accent $true 8
    $cl.Location = New-Object System.Drawing.Point(158, 356)
    $cl.Add_Click({ $this.FindForm().Close() })
    $f.Controls.Add($cl)
    $f.ShowDialog() | Out-Null
}

function Show-OnboardingDialog {
    $f = New-WmForm 'Welcome' 560 440
    $title = New-Lbl "$($script:Const.AppName) v$($script:Const.Version)" $script:Fonts.Title $script:Theme.Text 400 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $sub = New-Lbl 'Windows optimization control panel.' $script:Fonts.Small $script:Theme.SubText 500 16
    $sub.Location = New-Object System.Drawing.Point(16, 38)
    $f.Controls.Add($sub)
    $feats = @(
        @('Health Score', 'Composite 0-100 score with ring gauge'),
        @('Safe Mode', 'Hide high-risk tweaks'),
        @('Backup & Restore', 'Qualified actions require verified recovery records'),
        @('What-If Simulator', 'Project score before applying'),
        @('Shortcuts', 'Ctrl+K palette, ? for help'),
        @('Live Metrics', 'CPU / RAM sparkline in status bar')
    )
    for ($i = 0; $i -lt 6; $i++) {
        $col = $i % 2; $row = [Math]::Floor($i / 2)
        $card = New-Panel 255 48 6
        $card.Location = New-Object System.Drawing.Point((16 + ($col * 265)), (64 + ($row * 56)))
        $tLbl = New-Lbl $feats[$i][0] $script:Fonts.Bold $script:Theme.Text 231 14
        $tLbl.Location = New-Object System.Drawing.Point(12, 5)
        $card.Controls.Add($tLbl)
        $dLbl = New-Lbl $feats[$i][1] $script:Fonts.Tiny $script:Theme.SubDim 231 22
        $dLbl.Location = New-Object System.Drawing.Point(12, 22)
        $card.Controls.Add($dLbl)
        $f.Controls.Add($card)
    }
    $jl = New-Btn 'Just looking' 120 30 $script:Theme.SubText $false 8
    $jl.Location = New-Object System.Drawing.Point(16, 390)
    $jl.Add_Click({ $this.FindForm().Tag = 'dismiss'; $this.FindForm().Close() })
    $f.Controls.Add($jl)
    $lr = New-Btn 'Load recommended' 140 30 $script:Theme.Success $false 8
    $lr.Location = New-Object System.Drawing.Point(200, 390)
    $lr.Add_Click({ $this.FindForm().Tag = 'recommended'; $this.FindForm().Close() })
    $f.Controls.Add($lr)
    $ex = New-Btn 'Explore' 110 30 $script:Theme.Accent $true 8
    $ex.Location = New-Object System.Drawing.Point(420, 390)
    $ex.Add_Click({ $this.FindForm().Tag = 'explore'; $this.FindForm().Close() })
    $f.Controls.Add($ex)
    $f.ShowDialog() | Out-Null
    return $f.Tag
}

function Show-CommandPalette {
    $f = New-WmForm 'Command Palette' 600 420
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $f.TopMost = $true

    $se = New-Object System.Windows.Forms.TextBox
    $se.Location = New-Object System.Drawing.Point(12, 12); $se.Size = New-Object System.Drawing.Size(576, 26)
    $se.BackColor = $script:Theme.BgDeep; $se.ForeColor = $script:Theme.Text
    $se.Font = $script:Fonts.Reg; $se.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $f.Controls.Add($se)

    $rp = New-Object System.Windows.Forms.Panel
    $rp.Location = New-Object System.Drawing.Point(12, 44); $rp.Size = New-Object System.Drawing.Size(576, 360)
    $rp.BackColor = $script:Theme.BgDeep; $rp.AutoScroll = $true
    $f.Controls.Add($rp)
    $rf = New-Object System.Windows.Forms.FlowLayoutPanel
    $rf.Dock = [System.Windows.Forms.DockStyle]::Fill; $rf.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $rf.WrapContents = $false; $rf.AutoScroll = $true; $rf.BackColor = [System.Drawing.Color]::Transparent
    $rp.Controls.Add($rf)

    $allItems = @()
    foreach ($item in $script:SidebarItems) { $allItems += @{ Type = 'Nav'; Label = $item.Label; Desc = $item.Desc; Action = $item.Key; Risk = '' } }
    $allItems += @{ Type = 'Action'; Label = 'Apply Selected'; Desc = 'Apply all selected'; Action = 'Apply'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Select Recommended'; Desc = 'Select all recommended'; Action = 'Rec'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Clear Selection'; Desc = 'Deselect all'; Action = 'Clear'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Restore All'; Desc = 'Restore from backups'; Action = 'Restore'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Toggle Safe Mode'; Desc = 'Switch safe/advanced'; Action = 'SafeMode'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Scan System'; Desc = 'Detect hardware and profile'; Action = 'Scan'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Core Baseline'; Desc = 'Apply core optimization set'; Action = 'Baseline'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Activity Feed'; Desc = 'Recent actions and results'; Action = 'Activity'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Settings'; Desc = 'Panel behavior options'; Action = 'Settings'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Export Config'; Desc = 'Save selection to JSON'; Action = 'Export'; Risk = '' }
    $allItems += @{ Type = 'Action'; Label = 'Generate Report'; Desc = 'Markdown summary report'; Action = 'Report'; Risk = '' }
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) { $allItems += @{ Type = 'Tweak'; Label = $t.Name; Desc = $t.Desc; Action = $t.Name; Risk = $t.Risk } }
    }

    # 5.1: the search box carries its result panel + item list as NoteProperties so
    # event handlers (which cannot see function locals) can rebuild the result rows.
    Add-Member -InputObject $se -NotePropertyMembers @{ ResultsPanel = $rf; AllItems = $allItems } -Force

    $updateResults = {
        param($Sender)
        $se = $Sender
        $rf = $Sender.ResultsPanel
        $allItems = $Sender.AllItems
        $q = $se.Text.ToLower().Trim()
        $rf.Controls.Clear()
        $filtered = @($allItems | Where-Object { $_.Label.ToLower().Contains($q) -or $_.Desc.ToLower().Contains($q) -or $_.Action.ToLower().Contains($q) } | Select-Object -First 20)
        foreach ($item in $filtered) {
            $row = New-Panel 566 26 5
            $tc = $script:Theme.SubText
            switch ($item.Type) { 'Nav' { $tc = $script:Theme.Accent } 'Action' { $tc = $script:Theme.Success } 'Tweak' { $tc = Get-RiskColor $item.Risk } }
            $tLbl = New-Lbl $item.Type.ToUpper() $script:Fonts.Tiny $tc 50 16
            $tLbl.Location = New-Object System.Drawing.Point(8, 5)
            $row.Controls.Add($tLbl)
            $nLbl = New-Lbl $item.Label $script:Fonts.Bold $script:Theme.Text 280 16
            $nLbl.Location = New-Object System.Drawing.Point(65, 5)
            $row.Controls.Add($nLbl)
            $dLbl = New-Lbl $item.Desc $script:Fonts.Tiny $script:Theme.SubDim 210 16
            $dLbl.Location = New-Object System.Drawing.Point(350, 5)
            $row.Controls.Add($dLbl)
            $row.Tag = $item
            $row.Cursor = [System.Windows.Forms.Cursors]::Hand
            $row.Add_Click({ $this.FindForm().Tag = $this.Tag; $this.FindForm().Close() })
            $rf.Controls.Add($row)
        }
    }

    $se.Add_TextChanged($updateResults)
    $se.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) { $this.FindForm().Close() }
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter -and $this.ResultsPanel.Controls.Count -gt 0) { $this.FindForm().Tag = $this.ResultsPanel.Controls[0].Tag; $this.FindForm().Close() }
    })
    & $updateResults $se
    $se.Focus() | Out-Null
    $f.ShowDialog() | Out-Null
    return $f.Tag
}

function Show-ActivityDialog {
    $f = New-WmForm 'Activity Feed' 560 460
    $title = New-Lbl 'Activity Feed' $script:Fonts.Title $script:Theme.Text 400 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $sub = New-Lbl 'Recent actions, scans, applies and restores.' $script:Fonts.Small $script:Theme.SubText 500 16
    $sub.Location = New-Object System.Drawing.Point(16, 38)
    $f.Controls.Add($sub)

    $lp = New-Object System.Windows.Forms.Panel
    $lp.Location = New-Object System.Drawing.Point(16, 62); $lp.Size = New-Object System.Drawing.Size(520, 330)
    $lp.BackColor = $script:Theme.BgDeep; $lp.AutoScroll = $true
    $f.Controls.Add($lp)
    $lf = New-Object System.Windows.Forms.FlowLayoutPanel
    $lf.Dock = [System.Windows.Forms.DockStyle]::Fill; $lf.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $lf.WrapContents = $false; $lf.AutoScroll = $true; $lf.BackColor = [System.Drawing.Color]::Transparent
    $lp.Controls.Add($lf)

    $rebuild = {
        param($Form)
        $lf = $Form.ActivityList
        $lf.Controls.Clear()
        $entries = @($script:State.Gui.Activity)
        if ($entries.Count -eq 0) {
            $empty = New-Lbl 'No activity yet - apply a tweak or run a scan.' $script:Fonts.Small $script:Theme.SubDim 480 30
            $empty.Location = New-Object System.Drawing.Point(10, 10)
            $lf.Controls.Add($empty)
            return
        }
        foreach ($e in $entries) {
            $row = New-Panel 500 34 5
            $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 4)
            $kc = $script:Theme.SubText
            switch ($e.Kind) {
                'Apply'   { $kc = $script:Theme.Success }
                'Restore' { $kc = $script:Theme.Warning }
                'Scan'    { $kc = $script:Theme.Accent }
                'Select'  { $kc = $script:Theme.Accent2 }
                'Export'  { $kc = $script:Theme.Purple }
                default   { $kc = $script:Theme.SubText }
            }
            $dot = New-Object System.Windows.Forms.Label
            $dot.BackColor = $kc
            $dot.Size = New-Object System.Drawing.Size(8, 8)
            $dot.Location = New-Object System.Drawing.Point(10, 13)
            $row.Controls.Add($dot)
            $tLbl = New-Lbl $e.Title $script:Fonts.Bold $script:Theme.Text 330 14
            $tLbl.Location = New-Object System.Drawing.Point(26, 3)
            $row.Controls.Add($tLbl)
            $dLbl = New-Lbl $e.Detail $script:Fonts.Tiny $script:Theme.SubDim 330 12
            $dLbl.Location = New-Object System.Drawing.Point(26, 17)
            $row.Controls.Add($dLbl)
            $ts = $e.Timestamp
            try { $ts = ([datetime]$e.Timestamp).ToString('MM-dd HH:mm') } catch { }
            $dotColor = [System.Drawing.Color]::FromArgb(40, 255, 255, 255)
            if (-not $e.Read) { $dotColor = $kc }
            $dot.BackColor = $dotColor
            $tmLbl = New-Lbl $ts $script:Fonts.Mono ([System.Drawing.Color]::FromArgb(140, 176, 196, 222)) 100 14
            $tmLbl.Location = New-Object System.Drawing.Point(388, 9)
            $tmLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
            $row.Controls.Add($tmLbl)
            $lf.Controls.Add($row)
        }
    }
    # 5.1: handlers fire after this function's scope is gone - the rebuild scriptblock
    # and its list panel travel on the form as NoteProperties instead of closures.
    Add-Member -InputObject $f -NotePropertyMembers @{ ActivityList = $lf; Rebuild = $rebuild } -Force

    $mr = New-Btn 'Mark all read' 110 28 $script:Theme.SubText $false 7.5
    $mr.Location = New-Object System.Drawing.Point(16, 404)
    $mr.Add_Click({ Mark-ActivityRead; & $this.FindForm().Rebuild $this.FindForm() })
    $f.Controls.Add($mr)
    $cl = New-Btn 'Close' 90 28 $script:Theme.Accent $true 8
    $cl.Location = New-Object System.Drawing.Point(446, 404)
    $cl.Add_Click({ $this.FindForm().Close() })
    $f.Controls.Add($cl)

    if ($script:State.Settings.AutoMarkRead) { Mark-ActivityRead }
    & $rebuild $f
    $f.ShowDialog() | Out-Null
    return $f.Tag
}

function Show-TweakDetailDialog {
    param($Tweak,[switch]$BuildOnly)
    $t = $Tweak
    $f = New-WmForm $t.Name 560 500

    $title = New-Lbl $t.Name $script:Fonts.Title $script:Theme.Text 500 24
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $f.Controls.Add($title)
    $desc = New-Lbl $t.Desc $script:Fonts.Small $script:Theme.SubText 520 30
    $desc.Location = New-Object System.Drawing.Point(16, 40)
    $f.Controls.Add($desc)

    $tip = $t.Desc
    if ($script:TweakTips[$t.Name]) { $tip = $script:TweakTips[$t.Name] }
    $tip=$t.SafetyClassification+': '+$tip
    $tipBox = New-Object System.Windows.Forms.Panel
    $tipBox.Location = New-Object System.Drawing.Point(16, 72)
    $tipBox.Size = New-Object System.Drawing.Size(520, 66)
    $tipBox.BackColor = $script:Theme.BgDeep
    $tipLbl = New-Lbl $tip $script:Fonts.Small $script:Theme.SubText 496 60
    $tipLbl.Location = New-Object System.Drawing.Point(12, 4)
    $tipBox.Controls.Add($tipLbl)
    $f.Controls.Add($tipBox)

    $y = 148
    $rLbl = New-Lbl 'Risk' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $rLbl.Location = New-Object System.Drawing.Point(16, ($y + 2))
    $f.Controls.Add($rLbl)
    $rBadge = New-RiskBadge $t.Risk $t.RiskScore 90 16
    $rBadge.Location = New-Object System.Drawing.Point(130, $y)
    $f.Controls.Add($rBadge)

    $y += 26
    $sLbl = New-Lbl 'Status' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $sLbl.Location = New-Object System.Drawing.Point(16, $y)
    $f.Controls.Add($sLbl)
    $sVal = New-Lbl $t.Status $script:Fonts.Bold (Get-StatusColor $t.Status) 200 16
    $sVal.Location = New-Object System.Drawing.Point(130, $y)
    $f.Controls.Add($sVal)

    $y += 26
    $rvLbl = New-Lbl 'Reversible' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $rvLbl.Location = New-Object System.Drawing.Point(16, $y)
    $f.Controls.Add($rvLbl)
    $rvTxt = 'Unavailable - no qualified recovery'
    if ($t.CanAutoRestore) { $rvTxt = 'Exact originals; drift blocks restore' }
    $rvVal = New-Lbl $rvTxt $script:Fonts.Small $script:Theme.Text 320 16
    $rvVal.Location = New-Object System.Drawing.Point(130, $y)
    $f.Controls.Add($rvVal)

    $y += 26
    $rbLbl = New-Lbl 'Restart / Logoff' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $rbLbl.Location = New-Object System.Drawing.Point(16, $y)
    $f.Controls.Add($rbLbl)
    $rbTxt = 'Not required'
    if ($t.RequiresReboot -or $t.RequiresLogoff) {
        $rbTxt = 'Restart required'
        if ($t.RequiresLogoff -and -not $t.RequiresReboot) { $rbTxt = 'Logoff required' }
    }
    $rbVal = New-Lbl $rbTxt $script:Fonts.Small $script:Theme.Text 320 16
    $rbVal.Location = New-Object System.Drawing.Point(130, $y)
    $f.Controls.Add($rbVal)

    $y += 26
    $imLbl = New-Lbl 'Impact' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $imLbl.Location = New-Object System.Drawing.Point(16, $y)
    $f.Controls.Add($imLbl)
    $m1 = New-Impact 'PERF' $t.PerformanceBenefit $false 70 22
    $m1.Location = New-Object System.Drawing.Point(130, ($y - 3))
    $f.Controls.Add($m1)
    $m2 = New-Impact 'LAT' $t.LatencyBenefit $false 70 22
    $m2.Location = New-Object System.Drawing.Point(205, ($y - 3))
    $f.Controls.Add($m2)
    $m3 = New-Impact 'BAT' $t.BatteryImpact $true 70 22
    $m3.Location = New-Object System.Drawing.Point(280, ($y - 3))
    $f.Controls.Add($m3)

    $y += 34
    $dpLbl = New-Lbl 'Dependencies' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $dpLbl.Location = New-Object System.Drawing.Point(16, $y)
    $f.Controls.Add($dpLbl)
    $dpTxt = 'None'
    if (@($t.Dependencies).Count -gt 0) { $dpTxt = @($t.Dependencies) -join ', ' }
    $dpVal = New-Lbl $dpTxt $script:Fonts.Small $script:Theme.Text 400 16
    $dpVal.Location = New-Object System.Drawing.Point(130, $y)
    $f.Controls.Add($dpVal)

    $y += 26
    $tgLbl = New-Lbl 'Workloads' $script:Fonts.Bold $script:Theme.SubDim 110 16
    $tgLbl.Location = New-Object System.Drawing.Point(16, $y)
    $f.Controls.Add($tgLbl)
    $tgTxt = 'All'
    if (@($t.Workload).Count -gt 0) { $tgTxt = @($t.Workload) -join ', ' }
    $tgVal = New-Lbl $tgTxt $script:Fonts.Small $script:Theme.Text 400 16
    $tgVal.Location = New-Object System.Drawing.Point(130, $y)
    $f.Controls.Add($tgVal)

    $btnText = 'Select'
    if ($t.Selected) { $btnText = 'Deselect' }
    $tg = New-Btn $btnText 120 30 $script:Theme.Accent $false 8
    $tg.Name='DetailSelect';$tg.Enabled=(-not $t.Incompatible -and (Get-NfbEligibility $t.Name).Eligible -and $t.Status -ne 'Applied')
    $tg.Location = New-Object System.Drawing.Point(16, 430)
    $tg.Add_Click({ $this.FindForm().Tag = 'toggle'; $this.FindForm().Close() })
    $f.Controls.Add($tg)
    $ap = New-Btn 'Apply This' 120 30 $script:Theme.Success $false 8
    $ap.Name='DetailApply';$ap.Enabled=(-not $t.Incompatible -and (Get-NfbEligibility $t.Name).Eligible)
    $ap.Location = New-Object System.Drawing.Point(150, 430)
    $ap.Add_Click({ $this.FindForm().Tag = 'apply'; $this.FindForm().Close() })
    $f.Controls.Add($ap)
    $cl = New-Btn 'Close' 100 30 $script:Theme.SubText $false 8
    $cl.Location = New-Object System.Drawing.Point(440, 430)
    $cl.Add_Click({ $this.FindForm().Tag = ''; $this.FindForm().Close() })
    $f.Controls.Add($cl)

    if($BuildOnly){return $f}
    $f.ShowDialog() | Out-Null
    return $f.Tag
}

#endregion
