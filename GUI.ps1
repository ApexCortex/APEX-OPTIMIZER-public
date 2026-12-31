#region --- GUI.ps1 - Main Cyber Shell (v24.1 Clean + Watermarked) ---
# APEX-OPTIMIZER - Simple, clean, watermark-branded dark cyber GUI.
# Uses standard WinForms controls + Paint event handlers (no custom classes).

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:GuiControls = @{ TabCache = @{}; TabDirty = @{} }
$script:GuiDashboard = $null
# v24.5: per-tab panel cache (see Switch-Tab). TabCache[tabKey] holds each tab's
# built content panel alive for instant re-attachment; TabDirty[tabKey] forces a
# rebuild on next visit after a global state change.

# Native API metadata is declared in PowerShell; no C# compiler or source is used.
function Initialize-NfbNative {
    $existing='NfbNative' -as [type]
    if ($existing) { return $existing }
    $name=New-Object Reflection.AssemblyName('Nfb.WindowsInterop')
    if ($PSVersionTable.PSVersion.Major -le 5) {
        $assembly=[AppDomain]::CurrentDomain.DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    } else {
        $assembly=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    }
    $module=$assembly.DefineDynamicModule('Nfb.WindowsInterop')
    $type=$module.DefineType('NfbNative',[Reflection.TypeAttributes]'Public, Abstract, Sealed')
    $systemDirectory=[Environment]::GetFolderPath([Environment+SpecialFolder]::System)
    $definitions=@(
        @{ Name='DwmSetWindowAttribute'; Entry='DwmSetWindowAttribute'; Library='dwmapi.dll'; Result=[int]; Parameters=[type[]]@([IntPtr],[int],[int].MakeByRefType(),[int]) },
        @{ Name='SetProcessDPIAware'; Entry='SetProcessDPIAware'; Library='user32.dll'; Result=[bool]; Parameters=[type[]]@() },
        @{ Name='SendMessage'; Entry='SendMessageW'; Library='user32.dll'; Result=[IntPtr]; Parameters=[type[]]@([IntPtr],[int],[IntPtr],[string]) }
    )
    foreach ($definition in $definitions) {
        $method=$type.DefinePInvokeMethod($definition.Name,(Join-Path $systemDirectory $definition.Library),$definition.Entry,[Reflection.MethodAttributes]'Public, Static, PinvokeImpl',[Reflection.CallingConventions]::Standard,$definition.Result,$definition.Parameters,[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode)
        $method.SetImplementationFlags([Reflection.MethodImplAttributes]::PreserveSig)
    }
    return $type.CreateType()
}
$script:NfbNative=$null
try { $script:NfbNative=Initialize-NfbNative } catch { Write-Log ('Native GUI helpers unavailable: '+$_.Exception.Message) 'WARN' 'GUI' }
function Set-NfbCueBanner {
    param($TextBox, [string]$Text)
    if ($script:NfbNative -and $TextBox) {
        try { [void][NfbNative]::SendMessage($TextBox.Handle, 0x1501, [IntPtr]1, $Text) } catch { }
    }
}

# -- Action Toolbar --
function New-ActionToolbar { param($OnDryRun, $OnPreApply)
    $p = New-Object System.Windows.Forms.FlowLayoutPanel
    $p.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight; $p.WrapContents = $true
    $p.AutoSize = $true; $p.BackColor = [System.Drawing.Color]::Transparent
    $p.Margin = New-Object System.Windows.Forms.Padding(0)
    $btns = @(
        @('Apply', 'Apply', $true, $script:Theme.Accent),
        @('Dry Run', 'DryRun', $false, $script:Theme.Accent),
        @('Recommended', 'Rec', $false, $script:Theme.Success),
        @('Reset', 'Reset', $false, $script:Theme.SubText),
        @('Restore', 'Restore', $false, $script:Theme.Warning),
        @('Export', 'Export', $false, $script:Theme.SubText),
        @('Import', 'Import', $false, $script:Theme.SubText),
        @('Logs', 'ViewLog', $false, $script:Theme.SubText),
        @('Report', 'Report', $false, $script:Theme.SubText),
        @('Verify', 'Verify', $false, $script:Theme.Success)
    )
    foreach ($b in $btns) {
        $btn = New-Btn $b[0] 72 24 $b[3] $b[2] 7.5
        $btn.Tag = $b[1]; $btn.Name = "TB_$($b[1])"
        # 5.1 event handlers cannot see function locals - pass callbacks via NoteProperties.
        Add-Member -InputObject $btn -NotePropertyMembers @{ OnPreApply = $OnPreApply; OnDryRun = $OnDryRun } -Force
        $btn.Add_Click({
            switch ($this.Tag) {
                'Apply'   { if ($this.OnPreApply) { & $this.OnPreApply } }
                'DryRun'  { if ($this.OnDryRun) { & $this.OnDryRun } }
                'Rec'     { Select-AllRecommended }
                'Reset'   { Clear-Selection }
                'Restore' { Restore-AllTweaks }
                'Export'  { Export-Configuration }
                'Import'  { Import-Configuration }
                'ViewLog' { Switch-Tab 'Logs' }
                'Report'  { Generate-Report }
                'Verify'  { Invoke-VerifyResults }
            }
        })
        $p.Controls.Add($btn)
    }
    return $p
}

# -- Sidebar --
function New-Sidebar {
    $sb = New-Object System.Windows.Forms.Panel
    $sb.Dock = [System.Windows.Forms.DockStyle]::Left; $sb.Width = 190; $sb.BackColor = $script:Theme.BgDeep
    Enable-DoubleBuffer $sb
    $sb.Add_Paint({
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $r = New-Object System.Drawing.Rectangle(8, 8, 28, 28)
        $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, ([System.Drawing.Color]::FromArgb(25, 0, 212, 255)), $script:Theme.BgDeep, [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
        $path = Draw-RPath $r.X $r.Y $r.Width $r.Height 7; $g.FillPath($gb, $path); $gb.Dispose()
        $pn = New-Object System.Drawing.Pen(([System.Drawing.Color]::FromArgb(40, 0, 212, 255)), 1); $g.DrawPath($pn, $path); $pn.Dispose(); $path.Dispose()
        Draw-TxtC $g '>' (New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)) $script:Theme.Accent $r.X $r.Y $r.Width $r.Height
        Draw-Txt $g $script:Const.AppName $script:Fonts.Bold $script:Theme.Text 44 8 140 16 ([System.Drawing.StringAlignment]::Near)
        Draw-Txt $g "v$($script:Const.Version)" $script:Fonts.Tiny $script:Theme.Accent 44 24 140 12 ([System.Drawing.StringAlignment]::Near)
        $bp = New-Object System.Drawing.Pen(([System.Drawing.Color]::FromArgb(15, 0, 212, 255)), 1); $g.DrawLine($bp, 0, 44, 190, 44); $bp.Dispose()
        Draw-Txt $g 'NAVIGATION' $script:Fonts.Tiny ([System.Drawing.Color]::FromArgb(70, 176, 196, 222)) 10 50 170 10 ([System.Drawing.StringAlignment]::Near)
    })
    for ($i = 0; $i -lt $script:SidebarItems.Count; $i++) {
        $item = $script:SidebarItems[$i]
        $btn = New-Btn $item.Label 180 28 $script:Theme.Accent $false 8
        $btn.Location = New-Object System.Drawing.Point(4, (66 + ($i * 30)))
        $btn.Tag = $item.Key; $btn.Name = "Nav_$($item.Key)"
        $btn.Add_Click({ Switch-Tab $this.Tag })
        $sb.Controls.Add($btn)
        if ($item.Key -ne 'Dashboard' -and $item.Key -ne 'Logs') {
            $cnt = New-Lbl '0' $script:Fonts.Tiny $script:Theme.Accent 30 14
            $cnt.Location = New-Object System.Drawing.Point(140, 7)
            $cnt.Name = "Cnt_$($item.Key)"
            $cnt.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
            $btn.Controls.Add($cnt)
        }
    }
    $mp = New-Object System.Windows.Forms.Panel
    $mp.Location = New-Object System.Drawing.Point(4, 342); $mp.Size = New-Object System.Drawing.Size(182, 36)
    $mp.BackColor = [System.Drawing.Color]::Transparent; $mp.Name = 'ModePanel'
    Enable-DoubleBuffer $mp
    $mp.Add_Paint({
        $g = $_.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $c = $script:Theme.Accent
        if ($script:State.Gui.SafeMode) { $c = $script:Theme.Success }
        Draw-RRect $g 0 0 180 34 5 ([System.Drawing.Color]::FromArgb(8, $c.R, $c.G, $c.B)) ([System.Drawing.Color]::FromArgb(25, $c.R, $c.G, $c.B)) 1
        $mt = 'ADVANCED MODE'
        if ($script:State.Gui.SafeMode) { $mt = 'SAFE MODE' }
        Draw-Txt $g $mt $script:Fonts.Bold $c 8 4 120 14 ([System.Drawing.StringAlignment]::Near)
        $db = New-Object System.Drawing.SolidBrush($c); $g.FillEllipse($db, 160, 6, 6, 6); $db.Dispose()
    })
    $sb.Controls.Add($mp)
    $set = New-Btn 'Settings' 182 24 $script:Theme.Accent $false 7.5
    $set.Location = New-Object System.Drawing.Point(4, 386)
    $set.Add_Click({ Invoke-ShowSettings })
    $sb.Controls.Add($set)
    $act = New-Btn 'Activity' 182 24 $script:Theme.Accent $false 7.5
    $act.Location = New-Object System.Drawing.Point(4, 414)
    $act.Name = 'ActivitySideBtn'
    $act.Add_Click({ Invoke-ShowActivity })
    $sb.Controls.Add($act)
    $wm = New-Lbl 'APEX Optimizer' $script:Fonts.Tiny ([System.Drawing.Color]::FromArgb(50, 176, 196, 222))
    $wm.Location = New-Object System.Drawing.Point(4, 446); $wm.Size = New-Object System.Drawing.Size(182, 12)
    $wm.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $sb.Controls.Add($wm)
    return $sb
}

function Set-NavActive { param([string]$Tab)
    foreach ($item in $script:SidebarItems) {
        $b = $script:GuiControls.MainForm.Controls.Find("Nav_$($item.Key)", $true)
        if ($b -and $b.Count -gt 0) {
            $btn = $b[0]
            $st = $btn.NfbState
            $isActive = ($item.Key -eq $Tab)
            if ($st) { $st.Active = $isActive }
            if ($isActive) {
                $btn.BackColor = [System.Drawing.Color]::FromArgb(14, 34, 44)
                $btn.ForeColor = $script:Theme.Accent
            } else {
                $btn.BackColor = [System.Drawing.Color]::FromArgb(24, 30, 40)
                $btn.ForeColor = $script:Theme.SubText
            }
            $btn.Invalidate()
        }
    }
}

# -- Topbar --
function New-Topbar {
    $tb = New-Object System.Windows.Forms.Panel
    $tb.Dock = [System.Windows.Forms.DockStyle]::Top; $tb.Height = 44
    $tb.BackColor = [System.Drawing.Color]::FromArgb(200, 10, 10, 10)
    Enable-DoubleBuffer $tb
    $t = New-Lbl 'Dashboard' $script:Fonts.Title $script:Theme.Text 240 20
    $t.Location = New-Object System.Drawing.Point(12, 4); $t.Name = 'TopTitle'
    $tb.Controls.Add($t)
    $s = New-Lbl '' $script:Fonts.Tiny $script:Theme.SubDim 260 12
    $s.Location = New-Object System.Drawing.Point(12, 26); $s.Name = 'TopSub'
    $tb.Controls.Add($s)
    $se = New-Object System.Windows.Forms.TextBox
    $se.Location = New-Object System.Drawing.Point(270, 10); $se.Size = New-Object System.Drawing.Size(300, 24)
    $se.BackColor = $script:Theme.Panel; $se.ForeColor = $script:Theme.Text
    $se.Font = $script:Fonts.Small; $se.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $se.Name = 'SearchBox'
    # v24.5: debounce the live search - one card-grid rebuild ~250ms after typing
    # stops, instead of a full rebuild for every keystroke.
    $deb = New-Object System.Windows.Forms.Timer
    $deb.Interval = 250
    $deb.Add_Tick({
        $this.Stop()
        if ($script:State.Gui.ActiveTab -ne 'Dashboard' -and $script:State.Gui.ActiveTab -ne 'Logs') { Refresh-TweakBrowser }
    })
    $script:GuiControls.SearchDebounce = $deb
    $se.Add_TextChanged({
        $script:State.Gui.Search = $this.Text
        $d = $script:GuiControls.SearchDebounce
        if ($d) { try { $d.Stop(); $d.Start() } catch { } }
    })
    $tb.Controls.Add($se)
    $sc = New-Btn 'Scan' 60 24 $script:Theme.Accent $false 7.5
    $sc.Location = New-Object System.Drawing.Point(580, 9)
    $sc.Add_Click({ Invoke-QuickAction 'Scan System' })
    $tb.Controls.Add($sc)
    $accessLabel = 'User'
    if ($script:State.Gui.IsAdmin) { $accessLabel = 'Elevated' }
    $ad = New-Lbl $accessLabel $script:Fonts.Small $script:Theme.SubText 60 16
    $ad.Location = New-Object System.Drawing.Point(648, 12); $ad.Name = 'TopAdmin'
    $ad.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $tb.Controls.Add($ad)
    $sm = New-Btn 'Advanced' 84 24 $script:Theme.Warning $false 7.5
    $sm.Location = New-Object System.Drawing.Point(712, 9); $sm.Name = 'SafeBtn'
    $sm.Add_Click({
        $script:State.Gui.SafeMode = -not $script:State.Gui.SafeMode
        $this.Text = 'Advanced'
        if ($script:State.Gui.SafeMode) { $this.Text = 'Safe' }
        $mp = $script:GuiControls.MainForm.Controls.Find('ModePanel', $true)
        if ($mp -and $mp.Count -gt 0) { $mp[0].Invalidate() }
        Refresh-TweakBrowser
    })
    $tb.Controls.Add($sm)
    $ab = New-Btn 'Activity' 92 24 $script:Theme.Accent $false 7.5
    $ab.Location = New-Object System.Drawing.Point(802, 9); $ab.Name = 'ActivityBtn'
    $ab.Add_Click({ Invoke-ShowActivity })
    $tb.Controls.Add($ab)
    return $tb
}

# -- Status Bar (with live metric chips) --
function New-StatusBar {
    $b = New-Object System.Windows.Forms.Panel
    $b.Dock = [System.Windows.Forms.DockStyle]::Bottom; $b.Height = 26; $b.BackColor = $script:Theme.BgDeep
    $l = New-Lbl 'Idle  |  APEX-OPTIMIZER  |  Total: 0  Applied: 0  Selected: 0' $script:Fonts.Tiny $script:Theme.SubText
    $l.Dock = [System.Windows.Forms.DockStyle]::Fill
    $l.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $l.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
    $l.Name = 'StatusInfo'
    $b.Controls.Add($l)
    $chips = New-Object System.Windows.Forms.Panel
    $chips.Dock = [System.Windows.Forms.DockStyle]::Right; $chips.Width = 320; $chips.BackColor = $script:Theme.BgDeep
    $cpu = New-Lbl 'CPU --%' $script:Fonts.Tiny $script:Theme.Accent 70 16
    $cpu.Location = New-Object System.Drawing.Point(10, 5); $cpu.Name = 'CpuChip'
    $chips.Controls.Add($cpu)
    $ram = New-Lbl 'RAM --%' $script:Fonts.Tiny $script:Theme.SubText 80 16
    $ram.Location = New-Object System.Drawing.Point(84, 5); $ram.Name = 'RamChip'
    $chips.Controls.Add($ram)
    $spark = New-Sparkline 200 16 $script:Theme.Accent2 100
    $spark.Location = New-Object System.Drawing.Point(112, 5); $spark.Name = 'CpuSpark'
    $chips.Controls.Add($spark)
    $b.Controls.Add($chips)
    return $b
}

# -- Footer --
function New-Footer {
    $f = New-Object System.Windows.Forms.Panel
    $f.Dock = [System.Windows.Forms.DockStyle]::Bottom; $f.Height = 20; $f.BackColor = $script:Theme.BgDeep
    $l = New-Lbl "APEX-OPTIMIZER v$($script:Const.Version)  |  Ctrl+A apply  Ctrl+R reset  Ctrl+F search  F5 scan  Ctrl+B baseline  ? help" $script:Fonts.Tiny ([System.Drawing.Color]::FromArgb(50, 176, 196, 222))
    $l.Dock = [System.Windows.Forms.DockStyle]::Fill
    $l.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $l.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
    $f.Controls.Add($l)
    $h = New-Object System.Windows.Forms.Button
    $h.Dock = [System.Windows.Forms.DockStyle]::Right; $h.Width = 20
    $h.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $h.FlatAppearance.BorderSize = 0; $h.BackColor = $script:Theme.BgDeep
    $h.ForeColor = $script:Theme.Accent; $h.Font = $script:Fonts.Bold; $h.Text = '?'
    $h.Cursor = [System.Windows.Forms.Cursors]::Hand
    $h.Add_Click({ Show-ShortcutHelpDialog })
    $f.Controls.Add($h)
    return $f
}

# -- Tweak Browser --
function New-TweakBrowser { param([string]$Tab)
    $p = New-Object System.Windows.Forms.Panel
    $p.Dock = [System.Windows.Forms.DockStyle]::Fill; $p.BackColor = $script:Theme.Bg; $p.AutoScroll = $true
    Enable-DoubleBuffer $p
    $p.Add_Paint({
        $g = $_.Graphics
        Draw-Watermark $g $this.Width $this.Height
        if ($script:State.Settings.AmbientOrbs) { Draw-AmbientOrbs $g $this.Width $this.Height }
        Draw-SwitchFx $g $this.Width
    })
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.Dock = [System.Windows.Forms.DockStyle]::Fill; $f.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $f.WrapContents = $false; $f.AutoScroll = $true; $f.BackColor = [System.Drawing.Color]::Transparent
    $f.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 12)
    Enable-DoubleBuffer $f
    $p.Controls.Add($f)

    $tweaks = @(Get-TweaksByTab -Tab $Tab)
    if ($script:State.Gui.SafeMode) {
        $tweaks = @($tweaks | Where-Object { $_.Risk -ne 'High' -and $_.SecurityImpact -ne 'High' })
    }
    $q = $script:State.Gui.Search.Trim().ToLower()
    if ($q) {
        $tweaks = @($tweaks | Where-Object { $_.Name.ToLower().Contains($q) -or $_.Desc.ToLower().Contains($q) })
    }

    $cardH = 90; $stride = 98
    if ($script:State.Settings.CompactMode) { $cardH = 84; $stride = 90 }

    $catMap = @{}
    foreach ($cat in $script:TweakCatalog.Keys) {
        $list = @()
        foreach ($t in $script:TweakCatalog[$cat]) { if ($tweaks -contains $t) { $list += $t } }
        if ($list.Count -gt 0) { $catMap[$cat] = $list }
    }
    foreach ($cat in $catMap.Keys) {
        $list = $catMap[$cat]
        $rows = [Math]::Ceiling($list.Count / 3)
        $cp = New-Panel 830 (32 + ($rows * $stride))
        $cp.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
        $cl = New-Lbl "$cat ($($list.Count))" $script:Fonts.Bold $script:Theme.Text 400 18
        $cl.Location = New-Object System.Drawing.Point(12, 6)
        $cp.Controls.Add($cl)
        for ($i = 0; $i -lt $list.Count; $i++) {
            $t = $list[$i]
            $col = $i % 3; $row = [Math]::Floor($i / 3)
            $card = New-TweakCard $t $cardH
            $card.Location = New-Object System.Drawing.Point((12 + ($col * 268)), (30 + ($row * $stride)))
            $cp.Controls.Add($card)
        }
        $f.Controls.Add($cp)
    }
    if ($tweaks.Count -eq 0) {
        $e = New-Lbl 'No tweaks match the current filters.' $script:Fonts.Reg $script:Theme.SubDim 400 60
        $e.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $f.Controls.Add($e)
    }
    return $p
}

# -- Tweak Card --
function New-TweakCard { param($Tweak, [int]$H = 90)
    $card = New-Panel 255 $H 6
    $isSelected = $Tweak.Selected
    $status = $Tweak.Status
    $card.BackColor = $script:Theme.Panel
    if ($isSelected) { $card.BackColor = [System.Drawing.Color]::FromArgb(15, 0, 212, 255) }
    elseif ($status -eq 'Applied') { $card.BackColor = [System.Drawing.Color]::FromArgb(8, 0, 255, 140) }
    elseif ($Tweak.Incompatible) { $card.BackColor = [System.Drawing.Color]::FromArgb(12, 26, 20, 10) }

    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Location = New-Object System.Drawing.Point(6, 4); $cb.Size = New-Object System.Drawing.Size(18, 18)
    $cb.Checked = [bool]$isSelected; $cb.Tag = $Tweak.Name
    $cb.Name='Select_'+$Tweak.Name
    $cb.Enabled=(-not $Tweak.Incompatible -and (Get-NfbEligibility $Tweak.Name).Eligible -and $Tweak.Status -ne 'Applied')
    $cb.BackColor = [System.Drawing.Color]::Transparent
    $cb.Add_CheckedChanged({
        $t = Find-TweakById $this.Tag
        if ($t) {
            if($this.Checked -and ($t.Incompatible -or -not (Get-NfbEligibility $t.Name).Eligible)){$this.Checked=$false;return}
            $t.Selected = $this.Checked
            $t.Status = 'Idle'
            if ($this.Checked) { $t.Status = 'Selected' }
            Update-All
        }
    })
    $card.Controls.Add($cb)

    $tl = New-Lbl $Tweak.Name $script:Fonts.Bold $script:Theme.Text 145 16
    $tl.Location = New-Object System.Drawing.Point(28, 4)
    $tl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tl.Tag = $Tweak.Name
    $tl.Add_Click({ Show-TweakDetail $this.Tag })
    $card.Controls.Add($tl)

    $slTxt = $status
    if ($Tweak.Incompatible -and $status -eq 'Idle') { $slTxt = 'Unavailable' }
    $sl = New-Lbl $slTxt $script:Fonts.Tiny (Get-StatusColor $slTxt) 70 14
    $sl.Location = New-Object System.Drawing.Point(175, 5)
    $sl.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $card.Controls.Add($sl)

    $dl = New-Lbl $Tweak.Desc $script:Fonts.Tiny $script:Theme.SubDim 225 20
    $dl.Location = New-Object System.Drawing.Point(28, 22)
    $card.Controls.Add($dl)

    $rb = New-RiskBadge $Tweak.Risk $Tweak.RiskScore 50 14
    $rb.Location = New-Object System.Drawing.Point(8, 46)
    $card.Controls.Add($rb)

    $imps = @(
        @('P', $Tweak.PerformanceBenefit, $false),
        @('L', $Tweak.LatencyBenefit, $false),
        @('B', $Tweak.BatteryImpact, $true)
    )
    for ($i = 0; $i -lt 3; $i++) {
        $m = New-Impact $imps[$i][0] $imps[$i][1] $imps[$i][2] 58 20
        $m.Location = New-Object System.Drawing.Point((62 + ($i * 62)), 46)
        $card.Controls.Add($m)
    }
    if ($status -eq 'Applied' -and $Tweak.CanAutoRestore) {
        $rb2 = New-Btn 'Restore' 65 16 $script:Theme.Success $false 7
        $rb2.Location = New-Object System.Drawing.Point(180, 70)
        $rb2.Tag = $Tweak.Name
        $rb2.Add_Click({ Restore-Tweak $this.Tag })
        $card.Controls.Add($rb2)
    }
    return $card
}

# -- Logs Tab --
function New-LogsTab {
    $p = New-Object System.Windows.Forms.Panel
    $p.Dock = [System.Windows.Forms.DockStyle]::Fill; $p.BackColor = $script:Theme.Bg; $p.AutoScroll = $true
    Enable-DoubleBuffer $p
    $p.Add_Paint({
        $g = $_.Graphics
        Draw-Watermark $g $this.Width $this.Height
        if ($script:State.Settings.AmbientOrbs) { Draw-AmbientOrbs $g $this.Width $this.Height }
        Draw-SwitchFx $g $this.Width
    })
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.Dock = [System.Windows.Forms.DockStyle]::Fill; $f.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
    $f.WrapContents = $false; $f.AutoScroll = $true; $f.BackColor = [System.Drawing.Color]::Transparent
    $f.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 12)
    Enable-DoubleBuffer $f
    $p.Controls.Add($f)

    $title = New-Lbl 'Logs, History & Profiles' $script:Fonts.Title $script:Theme.Text 400 24
    $title.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
    $f.Controls.Add($title)

    $tp = New-Object System.Windows.Forms.FlowLayoutPanel
    $tp.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight; $tp.WrapContents = $false
    $tp.AutoSize = $true; $tp.BackColor = [System.Drawing.Color]::Transparent
    $tp.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
    $f.Controls.Add($tp)

    $workloadRow=New-Object Windows.Forms.FlowLayoutPanel
    $workloadRow.AutoSize=$true;$workloadRow.WrapContents=$false;$workloadRow.BackColor=[Drawing.Color]::Transparent
    $workloadRow.Controls.Add((New-Lbl 'Workload intent' $script:Fonts.Small $script:Theme.SubText 110 20))
    $workload=New-Object Windows.Forms.ComboBox
    $workload.Name='WorkloadIntent';$workload.DropDownStyle=[Windows.Forms.ComboBoxStyle]::DropDownList;$workload.Width=210
    $workload.BackColor=$script:Theme.BgDeep;$workload.ForeColor=$script:Theme.Text;$workload.FlatStyle=[Windows.Forms.FlatStyle]::Flat;$workload.Font=$script:Fonts.Small
    $workload.Tag=@{Everyday='Everyday';Gaming='Gaming';'Maximum sustainable'='Sustainable';'Latency sensitive'='Latency'}
    foreach($name in @('Everyday','Gaming','Maximum sustainable','Latency sensitive')){[void]$workload.Items.Add($name)}
    $workload.SelectedIndex=0
    if($script:State.Gui.ContainsKey('WorkloadIntent')){foreach($name in $workload.Items){if($workload.Tag[$name] -ceq $script:State.Gui.WorkloadIntent){$workload.SelectedItem=$name}}}
    $workload.Add_SelectedIndexChanged({$script:State.Gui['WorkloadIntent']=$this.Tag[[string]$this.SelectedItem];& $script:GuiControls.LogsSetContent 'Profiles'})
    $workloadRow.Controls.Add($workload);$f.Controls.Add($workloadRow)

    $lp = New-Panel 830 360 8
    $lh = New-Lbl 'LOG STREAM - APEX-OPTIMIZER' $script:Fonts.Bold $script:Theme.Accent 400 16
    $lh.Location = New-Object System.Drawing.Point(12, 8); $lh.Name = 'LogHeader'
    $lp.Controls.Add($lh)
    $lb = New-Object System.Windows.Forms.RichTextBox
    $lb.Location = New-Object System.Drawing.Point(12, 28); $lb.Size = New-Object System.Drawing.Size(806, 320)
    $lb.BackColor = $script:Theme.BgDeep; $lb.ForeColor = $script:Theme.SubText
    $lb.Font = $script:Fonts.Mono; $lb.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $lb.ReadOnly = $true; $lb.Name = 'LogBox'
    $lp.Controls.Add($lb)
    # Registry pattern: $setContent is invoked from button handlers after this function
    # has returned (its local scope is gone), so the controls it touches live in the
    # script-level GuiControls registry instead of closure-captured locals.
    $script:GuiControls.LogsHeader = $lh
    $script:GuiControls.LogsBox = $lb
    $f.Controls.Add($lp)

    $setContent = {
        param([string]$Mode)
        $lh = $script:GuiControls.LogsHeader
        $lb = $script:GuiControls.LogsBox
        $text = ''
        $header = 'LOG STREAM - APEX-OPTIMIZER'
        if ($Mode -eq 'Logs') {
            $header = 'LOG STREAM - APEX-OPTIMIZER'
            if ($script:State.Paths.LogPath -and (Test-Path $script:State.Paths.LogPath)) {
                $text = (Get-Content $script:State.Paths.LogPath -Tail 300 -ErrorAction SilentlyContinue) -join "`r`n"
            } else { $text = 'No log file available yet.' }
        } elseif ($Mode -eq 'History') {
            $header = 'ACTIVITY HISTORY - APEX-OPTIMIZER'
            $lines = @()
            foreach ($e in @($script:State.Gui.Activity)) {
                $ts = $e.Timestamp
                try { $ts = ([datetime]$e.Timestamp).ToString('MM-dd HH:mm') } catch { }
                $lines += ("[{0}] {1}  {2}  {3}" -f $ts, $e.Kind, $e.Title, $e.Detail)
            }
            if ($lines.Count -eq 0) { $text = 'No activity recorded yet.' } else { $text = $lines -join "`r`n" }
        } elseif($Mode -eq 'Diagnostics' -or $Mode -eq 'Startup') {
            $header='CAPABILITY STATUS - APEX-OPTIMIZER'
            $text=Get-NfbApplicationDiagnostics
        } elseif($Mode -eq 'Profiles') {
            $header='SELECTION PROFILES - APEX-OPTIMIZER'
            $text='Use Export to save the reviewed selection and Import to load a profile. Loading selects options only; it never applies settings or approves startup.'+"`r`n`r`n"+'Selected: '+(@(Get-SelectedTweakIds) -join ', ')+"`r`n"+'Recovery originals belong to recorded transactions; imported Applied fields cannot establish ownership.'
            $intent='Everyday';if($script:State.Gui.ContainsKey('WorkloadIntent')){$intent=$script:State.Gui.WorkloadIntent}
            $hardware=$null;if($script:State.Runtime.ContainsKey('HardwareSnapshot')){$hardware=$script:State.Runtime.HardwareSnapshot}
            $plan=Get-NfbWorkloadPlan $intent $hardware @(Get-SelectedTweakIds)
            $text+="`r`n`r`nWorkload: $intent. This changes measurement intent only; settings still require individual review. Benefits are unmeasured."
            $text+="`r`nMeasurements to compare: "+($plan.Metrics -join ', ')+"`r`nAutomatic selection: disabled."
        } else {
            $header = 'RECOVERY RECORDS - APEX-OPTIMIZER'
            $lines = @('Recovery records (eligibility is validated before restoration):', '')
            $dir = Get-NfbRecoveryRoot
            if (Test-Path $dir) {
                $files = @(Get-ChildItem $dir -Filter '*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 80)
                foreach ($file in $files) { $lines += ("{0}  {1}" -f $file.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $file.Name) }
            } else { $lines += 'No backups yet.' }
            $lines += ''
            $lines += 'Tip: use Restore / Restore All to roll back applied tweaks.'
            $text = $lines -join "`r`n"
        }
        $lh.Text = $header
        $lb.Text = $text
    }

    foreach ($s in @('Logs', 'History', 'Profiles','Recovery','Diagnostics','Startup')) {
        $b = New-Btn $s 74 22 $script:Theme.Accent $false 7.5
        $b.Add_Click({ & $script:GuiControls.LogsSetContent $this.Text })
        $tp.Controls.Add($b)
    }

    $rb = New-Btn 'Refresh' 90 24 $script:Theme.Accent $false 7.5
    $rb.Add_Click({ & $script:GuiControls.LogsSetContent 'Logs' })
    $f.Controls.Add($rb)

    $script:GuiControls.LogsSetContent = $setContent
    & $setContent 'Logs'
    return $p
}

# -- Tab Switching --

# v24.5: atomic content swap. The new panel is attached while the ContentHost is
# layout-suspended AND redraw-locked (WM_SETREDRAW), so WinForms performs exactly
# ONE layout pass and ONE repaint per tab switch. Previously the host stayed
# visible while Controls.Clear() + re-add ran, so every child was laid out and
# painted incrementally - the tab visually "grew" from its top-left corner.
# WM_SETREDRAW (0x000B) goes through the existing NfbNative SendMessage; if no
# native helper or handle is available (first build happens before Show), the
# plain Suspend/Resume path runs - same end state, just not paint-locked.
function Set-ContentHostPanel { param($Panel)
    $ch = $script:GuiControls.ContentHost
    if (-not $ch) { return }
    $locked = $false
    if ($script:NfbNative -and $ch.IsHandleCreated) {
        try { [void][NfbNative]::SendMessage($ch.Handle, 0x000B, [IntPtr]::Zero, [NullString]::Value); $locked = $true } catch { $locked = $false }
    }
    $ch.SuspendLayout()
    try {
        $ch.Controls.Clear()
        if ($Panel) { $ch.Controls.Add($Panel) }
    } finally {
        $ch.ResumeLayout($true)
    }
    if ($locked) {
        try { [void][NfbNative]::SendMessage($ch.Handle, 0x000B, [IntPtr]1, [NullString]::Value) } catch { }
    }
    if ($Panel) { $ch.Invalidate($true); $ch.Update() }
}

# v24.5 instant navigation: every tab's content panel is built ONCE and cached.
# Revisits re-attach the cached panel in a single frame with zero construction.
# Cached browser panels are rebuilt only when a global state change (selection,
# apply/restore status, safe mode, search, settings) marked them dirty via
# Refresh-TweakBrowser. Dashboard/Logs panels hold no build-time tweak state -
# their content refreshes live (Update-DashboardWidgets / LogsSetContent), so
# they are built once and never invalidated.
function Switch-Tab { param([string]$Tab)
    $script:State.Gui.ActiveTab = $Tab
    Set-NavActive -Tab $Tab
    $item = $script:SidebarItems | Where-Object { $_.Key -eq $Tab }
    $tl = $script:GuiControls.MainForm.Controls.Find('TopTitle', $true)
    $sl = $script:GuiControls.MainForm.Controls.Find('TopSub', $true)
    if ($item) {
        if ($tl -and $tl.Count -gt 0) { $tl[0].Text = $item.Label }
        if ($sl -and $sl.Count -gt 0) { $sl[0].Text = $item.Desc }
    }
    $cache = $script:GuiControls.TabCache
    $dirty = $script:GuiControls.TabDirty
    $panel = $cache[$Tab]
    if ($Tab -eq 'Dashboard') {
        if (-not $panel) { $panel = New-DashboardPanel { Invoke-DryRun } { Invoke-PreApply }; $cache[$Tab] = $panel }
    } elseif ($Tab -eq 'Logs') {
        if (-not $panel) { $panel = New-LogsTab; $cache[$Tab] = $panel }
        try { & $script:GuiControls.LogsSetContent 'Logs' } catch { }
    } else {
        if (-not $panel -or $dirty[$Tab]) { $panel = New-TweakBrowser $Tab; $cache[$Tab] = $panel; $dirty[$Tab] = $false }
    }
    Set-ContentHostPanel $panel
    if ($script:State.Settings.ScrollAnimations) { $script:State.Gui.FxTick = $script:State.Gui.OrbTick }
    Update-StatusBar
}

# v24.5: single global-invalidation choke point. Every mutation path (selection,
# apply/restore, safe mode, search, import, settings) already calls this after
# changing state, so one call marks every cached browser tab dirty and rebuilds
# the visible browser in place via the atomic swap.
function Refresh-TweakBrowser {
    $active = $script:State.Gui.ActiveTab
    foreach ($k in @($script:GuiControls.TabDirty.Keys)) { $script:GuiControls.TabDirty[$k] = $true }
    if ($active -ne 'Dashboard' -and $active -ne 'Logs') {
        $panel = New-TweakBrowser $active
        $script:GuiControls.TabCache[$active] = $panel
        $script:GuiControls.TabDirty[$active] = $false
        Set-ContentHostPanel $panel
    }
}

function Update-All {
    Update-StatusBar
    Update-SidebarCounts
    Update-DashboardWidgets
    Update-ActivityBadge
}

function Update-SidebarCounts {
    foreach ($item in $script:SidebarItems) {
        if ($item.Key -eq 'Dashboard' -or $item.Key -eq 'Logs') { continue }
        $matched = @(Get-TweaksByTab -Tab $item.Key | Where-Object { $_.Selected }).Count
        $ctrl = $script:GuiControls.MainForm.Controls.Find("Cnt_$($item.Key)", $true)
        if ($ctrl -and $ctrl.Count -gt 0) {
            $ctrl[0].Text = "$matched"
            $ctrl[0].Visible = ($matched -gt 0)
        }
    }
}

function Update-StatusBar {
    $t = 0; $s = 0; $a = 0; $fl = 0
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($tw in $script:TweakCatalog[$cat]) {
            $t++
            if ($tw.Selected) { $s++ }
            if ($tw.Status -eq 'Applied') { $a++ }
            if ($tw.Status -eq 'Failed') { $fl++ }
        }
    }
    $st = 'Idle'
    if ($script:State.Runtime.InParallelMode) { $st = 'Applying' }
    $si = $script:GuiControls.MainForm.Controls.Find('StatusInfo', $true)
    if ($si -and $si.Count -gt 0) {
        $si[0].Text = "$st  |  APEX-OPTIMIZER  |  Total: $t  Applied: $a  Selected: $s  Failed: $fl"
    }
}

function Update-ActivityBadge {
    $n = Get-UnreadActivityCount
    $ab = $script:GuiControls.MainForm.Controls.Find('ActivityBtn', $true)
    if ($ab -and $ab.Count -gt 0) {
        if ($n -gt 0) { $ab[0].Text = "Activity ($n)" } else { $ab[0].Text = 'Activity' }
    }
    $sb2 = $script:GuiControls.MainForm.Controls.Find('ActivitySideBtn', $true)
    if ($sb2 -and $sb2.Count -gt 0) {
        if ($n -gt 0) { $sb2[0].Text = "Activity ($n)" } else { $sb2[0].Text = 'Activity' }
    }
}

# -- Actions --
function Select-AllRecommended {
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            if (-not $t.Recommended) { continue }
            if ($t.Incompatible) { continue }
            if ($script:State.Gui.SafeMode -and ($t.Risk -eq 'High' -or $t.SecurityImpact -eq 'High')) { continue }
            if ($t.Status -ne 'Applied') {
                $t.Selected = $true
                $t.Status = 'Selected'
            }
        }
    }
    Push-Activity 'Select' 'Recommended tweaks selected' ''
    Refresh-TweakBrowser
    Update-All
}

function Clear-Selection {
    $tab = $script:State.Gui.ActiveTab
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            $t.Selected = $false
            if ($t.Status -eq 'Selected') { $t.Status = 'Idle' }
        }
    }
    Refresh-TweakBrowser
    Update-All
}

function Invoke-QuickAction { param([string]$Tag)
    switch ($Tag) {
        'Scan System'  { Start-NfbGuiScan }
        'Recommended'  { Select-AllRecommended }
        'Dry Run'      { Invoke-DryRun }
        'Core Baseline'{ Invoke-CoreBaseline }
        'Restore All'  { Restore-AllTweaks }
        'View Logs'    { Switch-Tab 'Logs' }
    }
}

function Invoke-ShowActivity {
    Show-ActivityDialog | Out-Null
    Update-ActivityBadge
}

function Invoke-ShowSettings {
    $onChanged = {
        Start-LiveMetrics
        Refresh-TweakBrowser
        if ($script:State.Gui.ActiveTab -eq 'Dashboard') { Switch-Tab 'Dashboard' }
    }
    Show-SettingsDialog -OnChanged $onChanged
    Refresh-TweakBrowser
    Update-All
}

function Invoke-PreApply {
    $ids = @(Get-SelectedTweakIds)
    if ($ids.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('No tweaks selected.', $script:Const.AppName, 0, 64)
        return
    }
    if ($script:State.Gui.SafeMode) {
        $filtered = @()
        foreach ($id in $ids) {
            $t = Find-TweakById $id
            if ($t -and ($t.Risk -eq 'High' -or $t.SecurityImpact -eq 'High')) { continue }
            $filtered += $id
        }
        if ($filtered.Count -lt $ids.Count) {
            [void][System.Windows.Forms.MessageBox]::Show("Safe Mode: $(($ids.Count - $filtered.Count)) high-risk tweak(s) excluded from this run.", $script:Const.AppName, 0, 48)
        }
        $ids = $filtered
        if ($ids.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show('No tweaks remaining after Safe Mode filtering.', $script:Const.AppName, 0, 64)
            return
        }
    }
    $r = Show-PreApplyDialog $ids
    if ($r -eq 'apply') { Invoke-ReviewedApply $ids }
    elseif ($r -eq 'dryrun') { Invoke-DryRun }
}

function Invoke-DryRun {
    $ids = @(Get-SelectedTweakIds)
    if ($ids.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('No tweaks selected.', $script:Const.AppName, 0, 64)
        return
    }
    Invoke-ReviewedApply $ids
}

function Invoke-ReviewedApply { param([string[]]$Ids)
    $items = @(Get-DryRunItems -Ids $Ids)
    $r = Show-DryRunDialog @{ TotalCount = $items.Count; Items = $items }
    if ($r -eq 'apply') {
        $baselines=@{};$approved=@()
        foreach($item in $items){if($item.Available){$baselines[$item.Title]=$item.Baseline;$approved+=$item.Title}}
        if($approved.Count){Invoke-Apply $approved -ReviewedBaselines $baselines}
    }
}

function Invoke-Apply { param([string[]]$Ids,[Collections.IDictionary]$ReviewedBaselines)
    $ids = @($Ids)
    if ($ids.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('No tweaks selected.', $script:Const.AppName, 0, 64)
        return
    }
    if($null -eq $ReviewedBaselines){Invoke-ReviewedApply $ids;return}
    $main = $script:GuiControls.MainForm
    $script:State.Runtime.InParallelMode = $true
    if ($main) { $main.Enabled = $false }
    Write-Log "Apply started: $($ids.Count) tweak(s)" 'HEADER' 'Engine'

    $pf = New-Object System.Windows.Forms.Form
    $pf.Text = 'Applying tweaks'
    $pf.Size = New-Object System.Drawing.Size(470, 160)
    $pf.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $pf.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $pf.BackColor = $script:Theme.Panel
    $pf.ControlBox = $false
    $pf.TopMost = $true
    $pf.Font = $script:Fonts.Reg
    $lbl = New-Lbl 'Preparing...' $script:Fonts.Bold $script:Theme.Text 420 16
    $lbl.Location = New-Object System.Drawing.Point(16, 14)
    $pf.Controls.Add($lbl)
    $det = New-Lbl '' $script:Fonts.Small $script:Theme.SubText 424 30
    $det.Location = New-Object System.Drawing.Point(16, 36)
    $pf.Controls.Add($det)
    $bar = New-ProgBar 420 8 $script:Theme.Accent $ids.Count 0
    $bar.Location = New-Object System.Drawing.Point(16, 82)
    $pf.Controls.Add($bar)
    $cnt = New-Lbl "0 / $($ids.Count)" $script:Fonts.Mono $script:Theme.Accent 420 16
    $cnt.Location = New-Object System.Drawing.Point(16, 104)
    $pf.Controls.Add($cnt)
    $pf.Show()
    [System.Windows.Forms.Application]::DoEvents()

    $result = @{ Applied = 0; Failed = 0; Skipped = 0 }
    try {
        $result = Invoke-ApplyCore -Ids $ids -ReviewedBaselines $ReviewedBaselines -OnProgress {
            param($Index, $Total, $Id, $Res)
            $t = Find-TweakById $Id
            $name = $Id
            if ($t) { $name = $t.Name }
            $lbl.Text = "[$($Index + 1) / $Total]  $name"
            $det.Text = "$($Res.Status): $($Res.Message)"
            $cnt.Text = "$($Index + 1) / $Total"
            Set-ProgBar $bar ($Index + 1) ""
            [System.Windows.Forms.Application]::DoEvents()
        }
    } finally {
        $pf.Close()
        if ($main) { $main.Enabled = $true }
        $script:State.Runtime.InParallelMode = $false
    }
    Push-Activity 'Apply' "Applied $($result.Applied), failed $($result.Failed), skipped $($result.Skipped)" ''
    Refresh-TweakBrowser
    Update-All
    $icon = 64
    if ($result.Failed -gt 0) { $icon = 48 }
    [void][System.Windows.Forms.MessageBox]::Show("Applied: $($result.Applied)`nFailed: $($result.Failed)`nSkipped: $($result.Skipped)`n`nBackups saved to: $(Get-NfbRecoveryRoot)", "$($script:Const.AppName) - Apply Complete", 0, $icon)
}

function Restore-AllTweaks {
    $targets = @(Get-NfbRecoverableIds)
    if ($targets.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('No applied tweaks with backups to restore.', 'Restore All', 0, 64)
        return
    }
    $r = [System.Windows.Forms.MessageBox]::Show("Restore $($targets.Count) applied tweak(s) from backups?", 'Restore All', 4, 48)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $ok = 0; $fail = 0; $nobackup = 0
    foreach ($id in $targets) {
        $res = Restore-TweakCore -Id $id
        if ($res.Status -eq 'Restored') { $ok++ }
        elseif ($res.Status -eq 'NoBackup') { $nobackup++ }
        else { $fail++ }
    }
    Push-Activity 'Restore' "Restored $ok tweak(s)" ''
    Refresh-TweakBrowser
    Update-All
    [void][System.Windows.Forms.MessageBox]::Show("Restored: $ok`nNo backup found: $nobackup`nFailed: $fail", 'Restore Complete', 0, 64)
}

function Restore-Tweak { param($Id)
    $res = Restore-TweakCore -Id $Id
    if ($res.Status -eq 'Failed') {
        [void][System.Windows.Forms.MessageBox]::Show("Restore failed: $($res.Message)", 'Restore', 0, 16)
    }
    Push-Activity 'Restore' "$($res.Status): $Id" $res.Message
    Refresh-TweakBrowser
    Update-All
}

function Invoke-VerifyResults { param([switch]$Quiet)
    $results=@(foreach($id in @($script:NfbContracts.Keys | Sort-Object)){Test-NfbManualResult $id})
    $script:GuiControls['LastVerification']=$results
    Sync-NfbManualCatalogState
    foreach($result in $results){Write-Log ($result.Id+': '+$result.Status+' - '+$result.Message) 'INFO' 'Verification'}
    Refresh-TweakBrowser;Update-All
    if(-not $Quiet){[void][System.Windows.Forms.MessageBox]::Show((@($results | ForEach-Object {$_.Id+': '+$_.Status+' - '+$_.Message}) -join "`r`n"),'Read-back verification',0,64)}
}

function Invoke-CoreBaseline {
    [void][System.Windows.Forms.MessageBox]::Show('The legacy bulk baseline is unavailable while its backup, compatibility and restoration defects are corrected. Select individually qualified options instead.', 'Safety qualification required', 0, 48)
    return
    $r = [System.Windows.Forms.MessageBox]::Show("Apply the CORE BASELINE optimization set?`n`nThis applies CPU/memory scheduling, SSD, network, visual, telemetry, background, services, gaming and Windows Update baseline optimizations.`n`nCurrent values are backed up and can be restored.", 'Core Baseline', 4, 48)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $keys = @($script:CoreSectionMap.Keys)
    $ok = 0; $fail = 0; $msgs = @()
    foreach ($k in $keys) {
        $res = Invoke-CoreSection -Key $k
        if ($res.Status -eq 'Applied') { $ok++ }
        else { $fail++; $msgs += "$k : $($res.Message)" }
        [System.Windows.Forms.Application]::DoEvents()
    }
    Push-Activity 'Apply' "Core baseline: $ok/$($keys.Count) sections applied" ''
    Refresh-TweakBrowser
    Update-All
    $icon = 64
    if ($fail -gt 0) { $icon = 48 }
    $detail = ''
    if ($msgs.Count -gt 0) { $detail = "`n`n" + ($msgs -join "`n") }
    [void][System.Windows.Forms.MessageBox]::Show("Core baseline complete: $ok applied, $fail failed.$detail", 'Core Baseline', 0, $icon)
}

function Export-Configuration {
    $sel = @(Get-SelectedTweakIds)
    $app = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) { if ($t.Status -eq 'Applied') { $app += $t.Name } }
    }
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'JSON|*.json'
    $dlg.FileName = "nfb-config-$(Get-Date -Format 'yyyyMMdd-HHmmss').json"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        try {$data=New-NfbSelectionProfile;if(-not (Write-AtomicJson $dlg.FileName $data)){throw 'Profile could not be saved.'}}
        catch {[void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message,'Export failed',0,16);return}
        Push-Activity 'Export' 'Configuration exported' ''
        [void][System.Windows.Forms.MessageBox]::Show("Exported to $($dlg.FileName)", $script:Const.AppName, 0, 64)
    }
}

function Import-Configuration {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'JSON|*.json'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            $d = Read-NfbBoundedJson $dlg.FileName 65536
            $result=Import-NfbSelectionProfile $d
            Push-Activity 'Import' "Selection profile imported ($($result.Selected) selected)" 'No settings applied or startup authorization granted.'
            Refresh-TweakBrowser
            Update-All
            [void][System.Windows.Forms.MessageBox]::Show("Imported $($result.Selected) selected tweak(s). Review before applying; no settings were changed.", $script:Const.AppName, 0, 64)
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show("Import failed: $($_.Exception.Message)", $script:Const.AppName, 0, 16)
        }
    }
}

function Generate-Report {
    $sel = @(Get-SelectedTweakIds)
    $app = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) { if ($t.Status -eq 'Applied') { $app += $t.Name } }
    }
    $h = Compute-HealthScore
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'Markdown|*.md'
    $dlg.FileName = "nfb-report-$(Get-Date -Format 'yyyyMMdd-HHmmss').md"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $l = @()
        $l += "# $($script:Const.AppName) v$($script:Const.Version) - Optimization Report"
        $l += ""
        $l += "> $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
        $l += "> Machine: $($script:State.Machine.CPU) | $($script:State.Machine.RAM) GB RAM | $($script:State.Machine.GPU)"
        $l += "> Illustrative configuration score: $($h.Overall)/100. This is not measured performance, security or stability."
        $l += "> Selected: $($sel.Count) | Applied: $($app.Count)"
        $l += ''
        $l += '## Observations and capability status'
        $l += (Get-NfbApplicationDiagnostics)
        $l += ""
        $l += "## Selected"
        $l += "| # | ID | Risk |"
        $l += "|---|-----|------|"
        $i = 1
        foreach ($id in $sel) {
            $t = Find-TweakById $id
            if ($t) { $l += "| $i | $($t.Name) | $($t.Risk) |"; $i++ }
        }
        $l += ""
        $l += "## Applied"
        $l += "| # | ID |"
        $l += "|---|-----|"
        $i = 1
        foreach ($id in $app) { $l += "| $i | $id |"; $i++ }
        $l -join "`r`n" | Out-File -FilePath $dlg.FileName -Encoding UTF8 -Force
        Push-Activity 'Export' 'Report generated' ''
        [void][System.Windows.Forms.MessageBox]::Show("Report saved to $($dlg.FileName)", $script:Const.AppName, 0, 64)
    }
}

function Show-TweakDetail { param($Id)
    $t = Find-TweakById $Id
    if (-not $t) { return }
    $r = Show-TweakDetailDialog -Tweak $t
    if ($r -eq 'toggle') {
        if($t.Incompatible -or -not (Get-NfbEligibility $Id).Eligible){return}
        $t.Selected = -not $t.Selected
        $t.Status = 'Idle'
        if ($t.Selected) { $t.Status = 'Selected' }
        Refresh-TweakBrowser
        Update-All
    } elseif ($r -eq 'apply') {
        Invoke-ReviewedApply @($t.Name)
    }
}

# -- Keyboard Shortcuts --
function Register-Shortcuts { param([System.Windows.Forms.Form]$Form)
    $Form.KeyPreview = $true
    $Form.Add_KeyDown({
        $ctrl = ($_.Modifiers -band [System.Windows.Forms.Keys]::Control) -ne 0
        $shift = ($_.Modifiers -band [System.Windows.Forms.Keys]::Shift) -ne 0
        if ($ctrl -and $_.KeyCode -eq [System.Windows.Forms.Keys]::K) {
            $_.SuppressKeyPress = $true
            $r = Show-CommandPalette
            if ($r) {
                switch ($r.Type) {
                    'Nav' { Switch-Tab $r.Action }
                    'Action' {
                        switch ($r.Action) {
                            'Apply'    { Invoke-PreApply }
                            'Rec'      { Select-AllRecommended }
                            'Clear'    { Clear-Selection }
                            'Restore'  { Restore-AllTweaks }
                            'SafeMode' {
                                $script:State.Gui.SafeMode = -not $script:State.Gui.SafeMode
                                $mp = $script:GuiControls.MainForm.Controls.Find('ModePanel', $true)
                                if ($mp -and $mp.Count -gt 0) { $mp[0].Invalidate() }
                                $sb = $script:GuiControls.MainForm.Controls.Find('SafeBtn', $true)
                                if ($sb -and $sb.Count -gt 0) {
                                    $sb[0].Text = 'Advanced'
                                    if ($script:State.Gui.SafeMode) { $sb[0].Text = 'Safe' }
                                }
                                Refresh-TweakBrowser
                            }
                            'Scan'     { Start-NfbGuiScan }
                            'Baseline' { Invoke-CoreBaseline }
                            'Activity' { Invoke-ShowActivity }
                            'Settings' { Invoke-ShowSettings }
                            'Export'   { Export-Configuration }
                            'Report'   { Generate-Report }
                        }
                    }
                    'Tweak' {
                        $t = Find-TweakById $r.Action
                        if ($t) {
                            $t.Selected = -not $t.Selected
                            $t.Status = 'Idle'
                            if ($t.Selected) { $t.Status = 'Selected' }
                            Refresh-TweakBrowser
                            Update-All
                        }
                    }
                }
            }
        }
        if ($ctrl -and $_.KeyCode -eq [System.Windows.Forms.Keys]::F) { $_.SuppressKeyPress = $true; $sb = $script:GuiControls.MainForm.Controls.Find('SearchBox', $true); if ($sb -and $sb.Count -gt 0) { $sb[0].Focus() } }
        if ($ctrl -and $_.KeyCode -eq [System.Windows.Forms.Keys]::A) { $_.SuppressKeyPress = $true; Invoke-PreApply }
        if ($ctrl -and (-not $shift) -and $_.KeyCode -eq [System.Windows.Forms.Keys]::R) { $_.SuppressKeyPress = $true; Clear-Selection }
        if ($ctrl -and $shift -and $_.KeyCode -eq [System.Windows.Forms.Keys]::R) { $_.SuppressKeyPress = $true; Restore-AllTweaks }
        if ($ctrl -and $_.KeyCode -eq [System.Windows.Forms.Keys]::B) { $_.SuppressKeyPress = $true; Invoke-CoreBaseline }
        if ($ctrl -and $_.KeyCode -eq [System.Windows.Forms.Keys]::J) { $_.SuppressKeyPress = $true; Invoke-ShowActivity }
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::F5) { $_.SuppressKeyPress = $true; Invoke-QuickAction 'Scan System' }
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::OemQuestion -or ($shift -and $_.KeyCode -eq [System.Windows.Forms.Keys]::Oem2)) { Show-ShortcutHelpDialog }
    })
}

# -- Live metrics timers --
function Start-LiveMetrics {
    Stop-LiveMetrics -PreserveScan
    $m = New-Object System.Windows.Forms.Timer
    $interval = 2200
    try { $interval = [int]$script:State.Settings.MetricsIntervalMs } catch { }
    if ($interval -lt 1000) { $interval = 2000 }
    $m.Interval = $interval
    $m.Add_Tick({
        try {
            $cpu = Get-CpuUsage
            $ram = Get-RamUsage
            $sp = $script:GuiControls.MainForm.Controls.Find('CpuSpark', $true)
            if ($sp -and $sp.Count -gt 0) { Push-Sparkline $sp[0] $cpu }
            $cl = $script:GuiControls.MainForm.Controls.Find('CpuChip', $true)
            if ($cl -and $cl.Count -gt 0) { $cl[0].Text = "CPU $cpu%" }
            $rl = $script:GuiControls.MainForm.Controls.Find('RamChip', $true)
            if ($rl -and $rl.Count -gt 0) { $rl[0].Text = "RAM $ram%" }
        } catch { }
    })
    $script:GuiControls.MetricsTimer = $m
    $m.Start()

    $orb = New-Object System.Windows.Forms.Timer
    $orb.Interval = 90
    $orb.Add_Tick({
        $script:State.Gui.OrbTick++
        $ch = $script:GuiControls.ContentHost
        if ($ch -and ($script:State.Settings.AmbientOrbs -or $script:State.Settings.ScrollAnimations)) { $ch.Invalidate() }
    })
    $script:GuiControls.OrbTimer = $orb
    $orb.Start()
}

function Stop-LiveMetrics {
    param([switch]$PreserveScan)
    $keys=@('MetricsTimer','OrbTimer')
    if(-not $PreserveScan){Stop-NfbHardwareScan;$keys+='ScanTimer'}
    if(-not $PreserveScan){foreach($name in @('CpuCounter','RamCounter')){$counter=Get-Variable $name -Scope Script -ErrorAction SilentlyContinue;if($counter -and $counter.Value){try{$counter.Value.Dispose()}catch{};Set-Variable $name $null -Scope Script}}}
    foreach ($key in $keys) {
        $t = $script:GuiControls[$key]
        if ($t) {
            try { $t.Stop(); $t.Dispose() } catch { }
            $script:GuiControls[$key] = $null
        }
    }
}

function Start-NfbGuiScan {
    if (-not (Start-NfbHardwareScan)) { return }
    $timer=New-Object Windows.Forms.Timer
    $timer.Interval=200
    $timer.Add_Tick({
        $result=Receive-NfbHardwareScan
        if($result.Status -eq 'Pending'){return}
        $this.Stop();$this.Dispose();$script:GuiControls.ScanTimer=$null
        if($result.Status -eq 'Completed') {
            Invoke-SystemScan -Snapshot $result.Snapshot | Out-Null
            Refresh-TweakBrowser
            Update-All
        } elseif($result.Status -ne 'Idle') {Clear-NfbHardwareObservations;Write-Log $result.Message 'WARN' 'Scan';Update-All}
    })
    $script:GuiControls.ScanTimer=$timer
    $timer.Start()
}

# -- Main Entry --
function Show-GuiMenu {
    param([switch]$BuildOnly)
    [System.Windows.Forms.Application]::EnableVisualStyles()
    Load-Settings
    Sync-NfbManualCatalogState

    $script:State.Gui.IsAdmin = $false
    try {
        $adminPr = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        $script:State.Gui.IsAdmin = $adminPr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { }

    if ($script:NfbNative) { try { [void][NfbNative]::SetProcessDPIAware() } catch { } }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "$($script:Const.AppName) v$($script:Const.Version)"
    $form.Size = New-Object System.Drawing.Size(1220, 780)
    $form.MinimumSize = New-Object System.Drawing.Size(1120, 640)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.BackColor = $script:Theme.Bg
    $form.Font = $script:Fonts.Reg
    try { $form.Icon = [System.Drawing.SystemIcons]::Shield } catch { }
    $form.Add_Paint({ $g = $_.Graphics; Draw-Watermark $g $this.Width $this.Height })

    $form.SuspendLayout()   # v24.5: single layout pass for the whole chrome build
    $form.Controls.Add((New-Sidebar))
    $rp = New-Object System.Windows.Forms.Panel
    $rp.Dock = [System.Windows.Forms.DockStyle]::Fill; $rp.BackColor = [System.Drawing.Color]::Transparent
    $form.Controls.Add($rp); $rp.BringToFront()
    $rp.Controls.Add((New-Topbar))
    $ch = New-Object System.Windows.Forms.Panel
    $ch.Dock = [System.Windows.Forms.DockStyle]::Fill; $ch.BackColor = [System.Drawing.Color]::Transparent
    $ch.Name = 'ContentHost'
    Enable-DoubleBuffer $ch
    $ch.Add_Paint({
        $g = $_.Graphics
        if ($script:State.Settings.AmbientOrbs) { Draw-AmbientOrbs $g $this.Width $this.Height }
        Draw-SwitchFx $g $this.Width
    })
    $rp.Controls.Add($ch); $ch.BringToFront()
    $rp.Controls.Add((New-StatusBar))
    $form.Controls.Add((New-Footer))
    $form.ResumeLayout($false)

    $script:GuiControls.MainForm = $form
    $script:GuiControls.ContentHost = $ch
    Register-Shortcuts $form
    Switch-Tab 'Dashboard'

    if ($script:NfbNative) {
        try { $v = 1; [void][NfbNative]::DwmSetWindowAttribute($form.Handle, 20, [ref]$v, 4) } catch { }
        try { $v = 1; [void][NfbNative]::DwmSetWindowAttribute($form.Handle, 19, [ref]$v, 4) } catch { }
    }
    $sbx = $form.Controls.Find('SearchBox', $true)
    if ($sbx -and $sbx.Count -gt 0) { Set-NfbCueBanner $sbx[0] 'Search tweaks...' }

    $form.Add_FormClosed({ Stop-LiveMetrics })

    # One detached scan after first paint. Only this GUI timer adopts completed data.
    $form.Add_Shown({
        Start-LiveMetrics
        Start-NfbGuiScan
    })

    # Build the actual controls without opening windows or starting timers in regression tests.
    if ($BuildOnly) { return $form }
    $ob = Join-Path $script:Const.BasePath '.onboarding-seen'
    if (-not (Test-Path $ob)) {
        $r = Show-OnboardingDialog
        if ($r -eq 'recommended') { Select-AllRecommended }
        try { New-Item $ob -ItemType File -Force | Out-Null } catch { }
    }
    Update-StatusBar
    Update-SidebarCounts
    Update-ActivityBadge
    Write-Log 'GUI initialized - APEX-OPTIMIZER' 'HEADER' 'GUI'
    [void]$form.ShowDialog()
}

#endregion
