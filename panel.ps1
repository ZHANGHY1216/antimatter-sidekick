#requires -Version 5.1
# single instance guard (named mutex)
$script:PanelMutex = New-Object System.Threading.Mutex($false, 'Local\ADPanelMutex')
if (-not $script:PanelMutex.WaitOne(0)) { exit }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 必须在创建任何窗口之前设置：按钮回调里的异常走 ThreadException，弹提示而不是把面板卡死
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
[System.Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    try { [System.Windows.Forms.MessageBox]::Show('操作失败：' + $e.Exception.Message, '助手提示', 'OK', 'Warning') | Out-Null } catch { }
})

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class AdWin32 {
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ReleaseCapture();
    [DllImport("user32.dll")] public static extern int SendMessage(IntPtr h, int msg, int wParam, int lParam);
    public struct RECT { public int L, T, R, B; }
}
"@

$ErrorActionPreference = 'Stop'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$StatusPath = Join-Path $Dir 'status.json'
$ControlPath = Join-Path $Dir 'control.json'
$Daemon = Join-Path $Dir 'agent-daemon.js'
$ConfigPath = Join-Path $Dir 'config.json'

# ---------- portable config (everything lives next to this script) ----------
$script:Config = @{ gamePath = ''; nodePath = '' }
try {
    $cf = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($cf.gamePath) { $script:Config.gamePath = [string]$cf.gamePath }
    if ($cf.nodePath) { $script:Config.nodePath = [string]$cf.nodePath }
} catch { }

function Save-Config {
    try {
        $json = $script:Config | ConvertTo-Json -Compress
        [System.IO.File]::WriteAllText($ConfigPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

function Find-Node {
    if ($script:Config.nodePath -and (Test-Path $script:Config.nodePath)) { return $script:Config.nodePath }
    $cmd = Get-Command node.exe -ErrorAction SilentlyContinue
    if ($cmd) { $script:Config.nodePath = $cmd.Source; Save-Config; return $cmd.Source }
    $cands = @(
        "$env:ProgramFiles\nodejs\node.exe",
        "$env:LOCALAPPDATA\Programs\rea\node-v24.23.0-win-x64\node.exe",
        "$env:LOCALAPPDATA\Programs\nodejs\node.exe"
    )
    foreach ($p in $cands) { if (Test-Path $p) { $script:Config.nodePath = $p; Save-Config; return $p } }
    return $null
}

function Find-Game {
    if ($script:Config.gamePath -and (Test-Path $script:Config.gamePath)) { return $script:Config.gamePath }
    $name = 'Antimatter Dimensions'
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    $libs = @()
    if ($steam) {
        $libs += $steam
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            Select-String -Path $vdf -Pattern '"path"\s+"(.+?)"' | ForEach-Object {
                $libs += ($_.Matches[0].Groups[1].Value -replace '\\\\', '\')
            }
        }
    }
    $libs += 'C:\Program Files (x86)\Steam'
    foreach ($lib in $libs) {
        $exe = Join-Path $lib "steamapps\common\$name\$name.exe"
        if (Test-Path $exe) { $script:Config.gamePath = $exe; Save-Config; return $exe }
    }
    return $null
}

function C([int]$r, [int]$g, [int]$b) { [System.Drawing.Color]::FromArgb($r, $g, $b) }
$Bg = C 17 19 24
$Card = C 28 32 39
$CardHi = C 36 41 50
$Line = C 46 52 62
$Text = C 232 234 238
$Muted = C 145 153 165
$Accent = C 61 214 140
$AccentDim = C 24 62 45
$Danger = C 255 97 97
$Warn = C 240 180 80

$script:Auto = $true
$script:Buy = $true
$script:Boost = $true
$script:Galaxy = $true
$script:Sac = $true
$script:Crunch = $false
$script:Order = 'high'
$script:Interval = 400
$script:Cmd = ''
$script:CmdId = 0
$script:Priority = 'galaxy'
$script:SacThreshold = 1.8
$script:BoostLimit = 0
$script:GalaxyLimit = 0
$script:AutoTicks = $true
$script:SaveMode = $false
$script:SaveFactor = 3
$script:AbMode = 'on'
$script:ChKind = 'normal'
$script:ChId = 1
$script:ChAction = 'start'
$script:InfBuy = $true
$script:IdBuy = $true
$script:AutoBreak = $true
$script:CrunchMode = 'smart'
$script:CrunchRatio = 1
$script:CrunchTarget = 0
$script:AbAuto = $true
$script:AbCap = 100
$script:BupAuto = $true
$script:LastStatus = $null
try {
    $c0 = Get-Content $ControlPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -ne $c0.cmdId) { $script:CmdId = [int]$c0.cmdId }
    if ($c0.priority) { $script:Priority = [string]$c0.priority }
    if ($null -ne $c0.sacThreshold) { $script:SacThreshold = [double]$c0.sacThreshold }
    if ($null -ne $c0.boostLimit) { $script:BoostLimit = [int]$c0.boostLimit }
    if ($null -ne $c0.galaxyLimit) { $script:GalaxyLimit = [int]$c0.galaxyLimit }
    if ($null -ne $c0.autoTickspeed) { $script:AutoTicks = [bool]$c0.autoTickspeed }
    if ($null -ne $c0.saveMode) { $script:SaveMode = [bool]$c0.saveMode }
    if ($null -ne $c0.saveFactor) { $script:SaveFactor = [double]$c0.saveFactor }
    if ($c0.abMode) { $script:AbMode = [string]$c0.abMode }
    if ($c0.chKind) { $script:ChKind = [string]$c0.chKind }
    if ($null -ne $c0.chId) { $script:ChId = [int]$c0.chId }
    if ($c0.chAction) { $script:ChAction = [string]$c0.chAction }
    if ($null -ne $c0.infBuy) { $script:InfBuy = [bool]$c0.infBuy }
    if ($null -ne $c0.idBuy) { $script:IdBuy = [bool]$c0.idBuy }
    if ($null -ne $c0.autoBreak) { $script:AutoBreak = [bool]$c0.autoBreak }
    if ($c0.crunchMode) { $script:CrunchMode = [string]$c0.crunchMode }
    elseif ($null -ne $c0.crunch -and [bool]$c0.crunch) { $script:CrunchMode = 'smart' }
    if ($null -ne $c0.crunchRatio) { $script:CrunchRatio = [double]$c0.crunchRatio }
    if ($null -ne $c0.crunchTarget) { $script:CrunchTarget = [double]$c0.crunchTarget }
    if ($null -ne $c0.abAuto) { $script:AbAuto = [bool]$c0.abAuto }
    if ($null -ne $c0.abCap) { $script:AbCap = [double]$c0.abCap }
    if ($null -ne $c0.bupAuto) { $script:BupAuto = [bool]$c0.bupAuto }
    $script:Crunch = ($script:CrunchMode -ne 'off')
} catch { }
$script:GoalPct = 0.0
$script:Tick = 0

function Write-Control {
    try {
        $obj = [ordered]@{
            auto = [bool]$script:Auto; buy = [bool]$script:Buy; boost = [bool]$script:Boost
            galaxy = [bool]$script:Galaxy; sacrifice = [bool]$script:Sac; crunch = [bool]$script:Crunch
            interval = [int]$script:Interval; order = [string]$script:Order
            priority = [string]$script:Priority; sacThreshold = [double]$script:SacThreshold
            boostLimit = [int]$script:BoostLimit; galaxyLimit = [int]$script:GalaxyLimit
            autoTickspeed = [bool]$script:AutoTicks; saveMode = [bool]$script:SaveMode
            saveFactor = [double]$script:SaveFactor
            abMode = [string]$script:AbMode
            infBuy = [bool]$script:InfBuy; idBuy = [bool]$script:IdBuy; autoBreak = [bool]$script:AutoBreak
            crunchMode = [string]$script:CrunchMode; crunchRatio = [double]$script:CrunchRatio
            crunchTarget = [double]$script:CrunchTarget
            abAuto = [bool]$script:AbAuto; abCap = [double]$script:AbCap; bupAuto = [bool]$script:BupAuto
            chKind = [string]$script:ChKind; chId = [int]$script:ChId; chAction = [string]$script:ChAction
            cmd = [string]$script:Cmd; cmdId = [int]$script:CmdId
        }
        $json = $obj | ConvertTo-Json -Compress
        [System.IO.File]::WriteAllText($ControlPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

function Send-Command([string]$name) {
    $script:Cmd = $name
    $script:CmdId = $script:CmdId + 1
    Write-Control
}

# 挑战命令是异步的：发完等 daemon 的回执（比对 cmdId），再弹结果给用户。
# 这两个必须是脚本级函数：按钮的 GetNewClosure() 闭包里的 $script: 是它自己的假作用域，
# 在闭包里直接写 $script:ChId 不会改到真面板的变量（这就是点 C2 实际发出 C1 的原因）。
function Show-CmdFeedback([string]$title, [int]$expectId) {
    $msg = $null
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 150
        try {
            $s2 = [System.IO.File]::ReadAllText($StatusPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($s2.cmdResult -and [int]$s2.cmdResult.id -eq $expectId) { $msg = [string]$s2.cmdResult.msg; break }
        } catch { }
    }
    if (-not $msg) { $msg = '命令已发送，但 4 秒内没看到回执，详情看面板日志' }
    [System.Windows.Forms.MessageBox]::Show($msg, $title, 'OK', 'Information') | Out-Null
}

function Send-ChallengeStart([string]$kind, [int]$id) {
    $script:ChKind = $kind
    $script:ChId = $id
    $script:ChAction = 'start'
    Send-Command 'challenge'
    $label = if ($kind -eq 'infinity') { "IC$id" } else { "C$id" }
    Show-CmdFeedback $label $script:CmdId
}

function Send-ChallengeExit {
    $script:ChAction = 'exit'
    Send-Command 'challenge'
    Show-CmdFeedback '退出挑战' $script:CmdId
}

function Style-Toggle($btn, [bool]$on) {
    if ($on) { $btn.BackColor = $AccentDim; $btn.ForeColor = $Accent; $btn.FlatAppearance.BorderColor = $Accent }
    else { $btn.BackColor = $Card; $btn.ForeColor = $Muted; $btn.FlatAppearance.BorderColor = $Line }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = '反物质维度 · 助手'
$form.FormBorderStyle = 'None'
$form.StartPosition = 'Manual'
$form.Size = New-Object System.Drawing.Size(470, 872)
$form.BackColor = $Bg
$form.TopMost = $false
$form.ShowInTaskbar = $true
$form.Padding = New-Object System.Windows.Forms.Padding(1)
$form.Location = New-Object System.Drawing.Point(200, 60)
$form.MinimumSize = New-Object System.Drawing.Size(470, 826)

$gameExe = Find-Game
if ($gameExe -and (Test-Path $gameExe)) { try { $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($gameExe) } catch { } }

$border = New-Object System.Windows.Forms.Panel
$border.Dock = 'Fill'
$border.BackColor = $Bg
$border.Add_Paint({
    param($s, $e)
    $pen = New-Object System.Drawing.Pen $Line, 1
    $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - 1, $s.Height - 1)
    $pen.Dispose()
})
$form.Controls.Add($border)

# ---------- header ----------
$header = New-Object System.Windows.Forms.Panel
$header.Location = New-Object System.Drawing.Point(1, 1)
$header.Size = New-Object System.Drawing.Size(468, 56)
$header.BackColor = $Card
$header.Anchor = 'Top,Left,Right'
$border.Controls.Add($header)

$title = New-Object System.Windows.Forms.Label
$title.Text = '反物质维度 · 助手'
$title.Font = New-Object System.Drawing.Font('Microsoft YaHei', 13, [System.Drawing.FontStyle]::Bold)
$title.ForeColor = $Text
$title.AutoSize = $false
$title.Location = New-Object System.Drawing.Point(16, 16)
$title.Size = New-Object System.Drawing.Size(200, 26)
$header.Controls.Add($title)

$statusDot = New-Object System.Windows.Forms.Label
$statusDot.Text = '●'
$statusDot.Font = New-Object System.Drawing.Font('Microsoft YaHei', 11)
$statusDot.ForeColor = $Warn
$statusDot.AutoSize = $true
$statusDot.Location = New-Object System.Drawing.Point(232, 17)
$header.Controls.Add($statusDot)

$statusText = New-Object System.Windows.Forms.Label
$statusText.Text = '连接中'
$statusText.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$statusText.ForeColor = $Muted
$statusText.AutoSize = $true
$statusText.Location = New-Object System.Drawing.Point(250, 19)
$header.Controls.Add($statusText)

$btnMin = New-Object System.Windows.Forms.Button
$btnMin.Text = '—'
$btnMin.Font = New-Object System.Drawing.Font('Microsoft YaHei', 11)
$btnMin.FlatStyle = 'Flat'
$btnMin.FlatAppearance.BorderSize = 0
$btnMin.BackColor = $Card
$btnMin.ForeColor = $Muted
$btnMin.Location = New-Object System.Drawing.Point(392, 12)
$btnMin.Size = New-Object System.Drawing.Size(32, 32)
$btnMin.Anchor = 'Top,Right'
$btnMin.Cursor = 'Hand'
$btnMin.Add_Click({ $form.WindowState = 'Minimized' })
$header.Controls.Add($btnMin)

$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = '✕'
$btnClose.Font = New-Object System.Drawing.Font('Microsoft YaHei', 11)
$btnClose.FlatStyle = 'Flat'
$btnClose.FlatAppearance.BorderSize = 0
$btnClose.BackColor = $Card
$btnClose.ForeColor = $Muted
$btnClose.Location = New-Object System.Drawing.Point(426, 12)
$btnClose.Size = New-Object System.Drawing.Size(32, 32)
$btnClose.Anchor = 'Top,Right'
$btnClose.Cursor = 'Hand'
$btnClose.Add_Click({ $form.Close() })
$header.Controls.Add($btnClose)

$dragHandler = {
    param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        [AdWin32]::ReleaseCapture() | Out-Null
        [AdWin32]::SendMessage($form.Handle, 0xA1, 0x2, 0) | Out-Null
    }
}
$header.Add_MouseDown($dragHandler)
$title.Add_MouseDown($dragHandler)

# ---------- am card ----------
$cardAm = New-Object System.Windows.Forms.Panel
$cardAm.Location = New-Object System.Drawing.Point(14, 70)
$cardAm.Size = New-Object System.Drawing.Size(440, 116)
$cardAm.BackColor = $Card
$cardAm.Anchor = 'Top,Left,Right'
$border.Controls.Add($cardAm)

$lblAmCap = New-Object System.Windows.Forms.Label
$lblAmCap.Text = '反物质'
$lblAmCap.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$lblAmCap.ForeColor = $Muted
$lblAmCap.AutoSize = $true
$lblAmCap.Location = New-Object System.Drawing.Point(18, 12)
$cardAm.Controls.Add($lblAmCap)

$lblAm = New-Object System.Windows.Forms.Label
$lblAm.Text = '—'
$lblAm.Font = New-Object System.Drawing.Font('Consolas', 28, [System.Drawing.FontStyle]::Bold)
$lblAm.ForeColor = $Accent
$lblAm.AutoSize = $false
$lblAm.Location = New-Object System.Drawing.Point(16, 34)
$lblAm.Size = New-Object System.Drawing.Size(410, 46)
$cardAm.Controls.Add($lblAm)

$lblRate = New-Object System.Windows.Forms.Label
$lblRate.Text = '产量 —'
$lblRate.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$lblRate.ForeColor = $Muted
$lblRate.AutoSize = $false
$lblRate.Location = New-Object System.Drawing.Point(18, 86)
$lblRate.Size = New-Object System.Drawing.Size(410, 20)
$cardAm.Controls.Add($lblRate)

# ---------- mini cards ----------
$cardBoost = New-Object System.Windows.Forms.Panel
$cardBoost.Location = New-Object System.Drawing.Point(14, 196)
$cardBoost.Size = New-Object System.Drawing.Size(214, 68)
$cardBoost.BackColor = $Card
$cardBoost.Anchor = 'Top,Left'
$border.Controls.Add($cardBoost)

$lblBoostCap = New-Object System.Windows.Forms.Label
$lblBoostCap.Text = '维度提升'
$lblBoostCap.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
$lblBoostCap.ForeColor = $Muted
$lblBoostCap.AutoSize = $true
$lblBoostCap.Location = New-Object System.Drawing.Point(16, 9)
$cardBoost.Controls.Add($lblBoostCap)

$lblBoost = New-Object System.Windows.Forms.Label
$lblBoost.Text = '0'
$lblBoost.Font = New-Object System.Drawing.Font('Consolas', 19, [System.Drawing.FontStyle]::Bold)
$lblBoost.ForeColor = $Text
$lblBoost.AutoSize = $true
$lblBoost.Location = New-Object System.Drawing.Point(16, 28)
$cardBoost.Controls.Add($lblBoost)

$cardGal = New-Object System.Windows.Forms.Panel
$cardGal.Location = New-Object System.Drawing.Point(240, 196)
$cardGal.Size = New-Object System.Drawing.Size(214, 68)
$cardGal.BackColor = $Card
$cardGal.Anchor = 'Top,Right'
$border.Controls.Add($cardGal)

$lblGalCap = New-Object System.Windows.Forms.Label
$lblGalCap.Text = '反物质星系'
$lblGalCap.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
$lblGalCap.ForeColor = $Muted
$lblGalCap.AutoSize = $true
$lblGalCap.Location = New-Object System.Drawing.Point(16, 9)
$cardGal.Controls.Add($lblGalCap)

$lblGal = New-Object System.Windows.Forms.Label
$lblGal.Text = '0'
$lblGal.Font = New-Object System.Drawing.Font('Consolas', 19, [System.Drawing.FontStyle]::Bold)
$lblGal.ForeColor = $Text
$lblGal.AutoSize = $true
$lblGal.Location = New-Object System.Drawing.Point(16, 28)
$cardGal.Controls.Add($lblGal)

# ---------- goal ----------
$cardGoal = New-Object System.Windows.Forms.Panel
$cardGoal.Location = New-Object System.Drawing.Point(14, 274)
$cardGoal.Size = New-Object System.Drawing.Size(440, 92)
$cardGoal.BackColor = $Card
$cardGoal.Anchor = 'Top,Left,Right'
$border.Controls.Add($cardGoal)

$lblGoal = New-Object System.Windows.Forms.Label
$lblGoal.Text = '当前目标：—'
$lblGoal.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10.5)
$lblGoal.ForeColor = $Text
$lblGoal.AutoSize = $false
$lblGoal.Location = New-Object System.Drawing.Point(18, 10)
$lblGoal.Size = New-Object System.Drawing.Size(404, 20)
$cardGoal.Controls.Add($lblGoal)

$barBg = New-Object System.Windows.Forms.Panel
$barBg.Location = New-Object System.Drawing.Point(18, 36)
$barBg.Size = New-Object System.Drawing.Size(404, 14)
$barBg.BackColor = $CardHi
$barBg.Add_Paint({
    param($s, $e)
    if ($script:GoalPct -gt 0) {
        $w = [int]($s.Width * $script:GoalPct)
        if ($w -gt 0) {
            $brush = New-Object System.Drawing.SolidBrush $Accent
            $e.Graphics.FillRectangle($brush, 0, 0, $w, $s.Height)
            $brush.Dispose()
        }
    }
})
$cardGoal.Controls.Add($barBg)

$lblAdvice = New-Object System.Windows.Forms.Label
$lblAdvice.Text = '建议：—'
$lblAdvice.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
$lblAdvice.ForeColor = $Accent
$lblAdvice.AutoSize = $false
$lblAdvice.Location = New-Object System.Drawing.Point(18, 56)
$lblAdvice.Size = New-Object System.Drawing.Size(404, 20)
$cardGoal.Controls.Add($lblAdvice)

# ---------- primary ----------
$btnAuto = New-Object System.Windows.Forms.Button
$btnAuto.Text = '⏸  暂停自动'
$btnAuto.Font = New-Object System.Drawing.Font('Microsoft YaHei', 12, [System.Drawing.FontStyle]::Bold)
$btnAuto.FlatStyle = 'Flat'
$btnAuto.FlatAppearance.BorderSize = 0
$btnAuto.BackColor = $AccentDim
$btnAuto.ForeColor = $Accent
$btnAuto.Location = New-Object System.Drawing.Point(14, 376)
$btnAuto.Size = New-Object System.Drawing.Size(440, 50)
$btnAuto.Anchor = 'Top,Left,Right'
$btnAuto.Cursor = 'Hand'
$btnAuto.Add_Click({
    $script:Auto = -not $script:Auto
    if ($script:Auto) { $btnAuto.Text = '⏸  暂停自动'; $btnAuto.BackColor = $AccentDim; $btnAuto.ForeColor = $Accent }
    else { $btnAuto.Text = '▶  开始自动'; $btnAuto.BackColor = $Card; $btnAuto.ForeColor = $Muted }
    Write-Control
})
$border.Controls.Add($btnAuto)

# ---------- toggles ----------
function New-Toggle([string]$caption, [int]$x, [scriptblock]$onClick) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $caption
    $b.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.Location = New-Object System.Drawing.Point($x, 436)
    $b.Size = New-Object System.Drawing.Size(82, 38)
    $b.Anchor = 'Top,Left'
    $b.Cursor = 'Hand'
    $b.Add_Click($onClick)
    $border.Controls.Add($b)
    return $b
}

$btnBuy = New-Toggle '买维度' 14 {
    $script:Buy = -not $script:Buy; Style-Toggle $btnBuy $script:Buy; Write-Control
}
$btnBoost = New-Toggle '提升' 102 {
    $script:Boost = -not $script:Boost; Style-Toggle $btnBoost $script:Boost; Write-Control
}
$btnGal = New-Toggle '星系' 190 {
    $script:Galaxy = -not $script:Galaxy; Style-Toggle $btnGal $script:Galaxy; Write-Control
}
$btnSac = New-Toggle '献祭' 278 {
    $script:Sac = -not $script:Sac; Style-Toggle $btnSac $script:Sac; Write-Control
}
$btnCrunch = New-Toggle '大坍缩' 366 {
    # 大坍缩总开关：开 = 智能策略（无限前能坍就坍，断无限后按倍数/目标 IP）
    $script:Crunch = -not $script:Crunch
    $script:CrunchMode = if ($script:Crunch) { 'smart' } else { 'off' }
    Style-Toggle $btnCrunch $script:Crunch; Write-Control
}

# ---------- settings ----------
$lblInt = New-Object System.Windows.Forms.Label
$lblInt.Text = '轮询间隔'
$lblInt.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
$lblInt.ForeColor = $Muted
$lblInt.AutoSize = $true
$lblInt.Location = New-Object System.Drawing.Point(16, 486)
$border.Controls.Add($lblInt)

$numInterval = New-Object System.Windows.Forms.NumericUpDown
$numInterval.Minimum = 150
$numInterval.Maximum = 5000
$numInterval.Increment = 50
$numInterval.Value = 400
$numInterval.Font = New-Object System.Drawing.Font('Consolas', 11)
$numInterval.BackColor = $Card
$numInterval.ForeColor = $Text
$numInterval.BorderStyle = 'FixedSingle'
$numInterval.Location = New-Object System.Drawing.Point(92, 482)
$numInterval.Size = New-Object System.Drawing.Size(86, 26)
$numInterval.Add_ValueChanged({ $script:Interval = [int]$numInterval.Value; Write-Control })
$border.Controls.Add($numInterval)

$lblOrder = New-Object System.Windows.Forms.Label
$lblOrder.Text = '购买顺序'
$lblOrder.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
$lblOrder.ForeColor = $Muted
$lblOrder.AutoSize = $true
$lblOrder.Location = New-Object System.Drawing.Point(200, 486)
$border.Controls.Add($lblOrder)

$cmbOrder = New-Object System.Windows.Forms.ComboBox
$cmbOrder.DropDownStyle = 'DropDownList'
$cmbOrder.FlatStyle = 'Flat'
$cmbOrder.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$cmbOrder.BackColor = $Card
$cmbOrder.ForeColor = $Text
$cmbOrder.Items.AddRange(@('高维优先', '低维优先'))
$cmbOrder.SelectedIndex = 0
$cmbOrder.Location = New-Object System.Drawing.Point(268, 482)
$cmbOrder.Size = New-Object System.Drawing.Size(140, 26)
$cmbOrder.Add_SelectedIndexChanged({ $script:Order = if ($cmbOrder.SelectedIndex -eq 1) { 'low' } else { 'high' }; Write-Control })
$border.Controls.Add($cmbOrder)

$btnParams = New-Object System.Windows.Forms.Button
$btnParams.Text = '⚙ 参数'
$btnParams.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
$btnParams.FlatStyle = 'Flat'
$btnParams.FlatAppearance.BorderSize = 1
$btnParams.FlatAppearance.BorderColor = $Line
$btnParams.BackColor = $Card
$btnParams.ForeColor = $Accent
$btnParams.Location = New-Object System.Drawing.Point(414, 482)
$btnParams.Size = New-Object System.Drawing.Size(40, 26)
$btnParams.Anchor = 'Top,Right'
$btnParams.Cursor = 'Hand'
$btnParams.Add_Click({ try { Show-Params } catch { try { [System.IO.File]::AppendAllText((Join-Path $Dir "logs\panel-error.log"), (Get-Date).ToString() + " " + $_.Exception.ToString() + "`n") } catch { } } })
$border.Controls.Add($btnParams)

# ---------- tools ----------
function New-Tool([string]$caption, [int]$x, [scriptblock]$onClick) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $caption
    $b.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = $Line
    $b.BackColor = $Card
    $b.ForeColor = $Text
    $b.Location = New-Object System.Drawing.Point($x, 526)
    $b.Size = New-Object System.Drawing.Size(104, 38)
    $b.Anchor = 'Top,Left'
    $b.Cursor = 'Hand'
    $b.Add_Click($onClick)
    $border.Controls.Add($b)
    return $b
}

$btnBackup = New-Tool '备份存档' 14 {
    Send-Command 'backup'
}
$btnRestore = New-Tool '恢复备份' 126 {
    $ans = [System.Windows.Forms.MessageBox]::Show('确定用最新备份覆盖当前存档吗？', '恢复存档', 'YesNo', 'Warning')
    if ($ans -eq 'Yes') { Send-Command 'restore' }
}
$btnGuide = New-Tool '资料' 238 {
    Show-Info
}
$btnClean = New-Tool '清理缓存' 350 {
    Send-Command 'clean'
}

# ---------- game patch (联动 + 汉化) ----------
$cardPatch = New-Object System.Windows.Forms.Panel
$cardPatch.Location = New-Object System.Drawing.Point(14, 574)
$cardPatch.Size = New-Object System.Drawing.Size(440, 74)
$cardPatch.BackColor = $Card
$cardPatch.Anchor = 'Top,Left,Right'
$border.Controls.Add($cardPatch)

$lblPatchCap = New-Object System.Windows.Forms.Label
$lblPatchCap.Text = '游戏补丁'
$lblPatchCap.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$lblPatchCap.ForeColor = $Muted
$lblPatchCap.AutoSize = $true
$lblPatchCap.Location = New-Object System.Drawing.Point(16, 9)
$cardPatch.Controls.Add($lblPatchCap)

$lblPatchState = New-Object System.Windows.Forms.Label
$lblPatchState.Text = '● 检测中'
$lblPatchState.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
$lblPatchState.ForeColor = $Muted
$lblPatchState.AutoSize = $false
$lblPatchState.TextAlign = 'MiddleRight'
$lblPatchState.Location = New-Object System.Drawing.Point(180, 7)
$lblPatchState.Size = New-Object System.Drawing.Size(244, 22)
$lblPatchState.Anchor = 'Top,Right'
$cardPatch.Controls.Add($lblPatchState)

function New-PatchBtn([string]$caption, [int]$x, [int]$w, [scriptblock]$onClick) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $caption
    $b.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = $Line
    $b.BackColor = $Card
    $b.ForeColor = $Text
    $b.Location = New-Object System.Drawing.Point($x, 33)
    $b.Size = New-Object System.Drawing.Size($w, 32)
    $b.Cursor = 'Hand'
    $b.Add_Click($onClick)
    $cardPatch.Controls.Add($b)
    return $b
}

$btnZh = New-PatchBtn '汉化游戏' 16 150 { try { Invoke-Patch 'zh' } catch { Show-PatchError $_ } }
$btnEn = New-PatchBtn '还原英文' 174 118 { try { Invoke-Patch 'en' } catch { Show-PatchError $_ } }
$btnRepair = New-PatchBtn '重装补丁' 300 110 { try { Invoke-Patch '' } catch { Show-PatchError $_ } }

$btnZh.FlatAppearance.BorderColor = $Accent
$btnZh.ForeColor = $Accent
$btnZh.BackColor = $AccentDim

# ---------- log ----------
$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.ScrollBars = 'Vertical'
$logBox.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$logBox.BackColor = C 12 14 18
$logBox.ForeColor = C 150 158 170
$logBox.BorderStyle = 'FixedSingle'
$logBox.Location = New-Object System.Drawing.Point(14, 658)
$logBox.Size = New-Object System.Drawing.Size(440, 158)
$logBox.Anchor = 'Top,Left,Right'
$border.Controls.Add($logBox)

# ---------- footer ----------
$btnSnap = New-Object System.Windows.Forms.Button
$btnSnap.Text = '⇥  吸附到游戏窗口'
$btnSnap.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$btnSnap.FlatStyle = 'Flat'
$btnSnap.FlatAppearance.BorderSize = 1
$btnSnap.FlatAppearance.BorderColor = $Line
$btnSnap.BackColor = $Bg
$btnSnap.ForeColor = $Text
$btnSnap.Location = New-Object System.Drawing.Point(14, 828)
$btnSnap.Size = New-Object System.Drawing.Size(196, 34)
$btnSnap.Anchor = 'Top,Left'
$btnSnap.Cursor = 'Hand'
$btnSnap.Add_Click({ Snap-ToGame })
$border.Controls.Add($btnSnap)

$btnExit = New-Object System.Windows.Forms.Button
$btnExit.Text = '退出助手'
$btnExit.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
$btnExit.FlatStyle = 'Flat'
$btnExit.FlatAppearance.BorderSize = 1
$btnExit.FlatAppearance.BorderColor = $Line
$btnExit.BackColor = $Bg
$btnExit.ForeColor = $Muted
$btnExit.Location = New-Object System.Drawing.Point(330, 828)
$btnExit.Size = New-Object System.Drawing.Size(124, 34)
$btnExit.Anchor = 'Top,Right'
$btnExit.Cursor = 'Hand'
$btnExit.Add_Click({ $form.Close() })
$border.Controls.Add($btnExit)

Style-Toggle $btnBuy $script:Buy
Style-Toggle $btnBoost $script:Boost
Style-Toggle $btnGal $script:Galaxy
Style-Toggle $btnSac $script:Sac
Style-Toggle $btnCrunch $script:Crunch

# ---------- game window ----------
function Get-GameWindow {
    Get-Process -Name 'Antimatter Dimensions' -ErrorAction SilentlyContinue |
        Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
}

function Snap-ToGame {
    $gp = Get-GameWindow
    if (-not $gp) { [System.Windows.Forms.MessageBox]::Show('没找到游戏窗口，请先启动游戏。') | Out-Null; return }
    if ([AdWin32]::IsIconic($gp.MainWindowHandle)) { [System.Windows.Forms.MessageBox]::Show('游戏窗口最小化了。') | Out-Null; return }
    $r = New-Object AdWin32+RECT
    if (-not [AdWin32]::GetWindowRect($gp.MainWindowHandle, [ref]$r)) { return }
    $gw = $r.R - $r.L; $gh = $r.B - $r.T
    if ($gw -le 0 -or $gh -le 0) { return }
    $scr = [System.Windows.Forms.Screen]::FromHandle($gp.MainWindowHandle).WorkingArea
    $x = $r.R
    if ($x + $form.Width -gt $scr.Right) { $x = $r.L - $form.Width }
    if ($x -lt $scr.Left) { $x = $scr.Left }
    $y = $r.T
    if ($y + $form.Height -gt $scr.Bottom) { $y = [Math]::Max($scr.Top, $scr.Bottom - $form.Height) }
    $form.Location = New-Object System.Drawing.Point([int]$x, [int]$y)
}

# ---------- game patch: state / actions ----------
$script:PatchState = $null
$script:PatchBusy = $false

function Get-PatchState {
    $st = @{ ok = $false; zh = $false; cdp = $false; port = 0; orig = $false; asar = ''; bytes = [long]0 }
    $exe = Find-Game
    if (-not $exe) { return $st }
    $res = Join-Path (Split-Path -Parent $exe) 'resources'
    $asar = Join-Path $res 'app.asar'
    $st.asar = $asar
    if (-not (Test-Path $asar)) { return $st }
    $st.orig = Test-Path (Join-Path $res 'app.asar.orig')
    try { $st.bytes = (Get-Item $asar).Length } catch { }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($asar, 'Open', 'Read', 'ReadWrite')
        $b8 = New-Object byte[] 8
        if ($fs.Read($b8, 0, 8) -ne 8) { return $st }
        $size = [BitConverter]::ToUInt32($b8, 4)
        if ($size -le 0 -or $size -gt 67108864) { return $st }
        $hb = New-Object byte[] $size
        $got = 0
        while ($got -lt $size) {
            $n = $fs.Read($hb, $got, $size - $got)
            if ($n -le 0) { break }
            $got += $n
        }
        if ($got -ne $size) { return $st }
        $jsonLen = [BitConverter]::ToUInt32($hb, 4)
        $json = [System.Text.Encoding]::UTF8.GetString($hb, 8, $jsonLen)
        $h = $json | ConvertFrom-Json
        $st.ok = $true

        $appFiles = $h.files.PSObject.Properties['AppFiles']
        if ($appFiles) {
            $jsDir = $appFiles.Value.files.PSObject.Properties['js']
            if ($jsDir -and $jsDir.Value.files.PSObject.Properties['zh.js']) { $st.zh = $true }
        }
        $mainNode = $h.files.PSObject.Properties['main.js']
        if ($mainNode -and $mainNode.Value -and $mainNode.Value.size -gt 0) {
            $msz = [int]$mainNode.Value.size
            if ($msz -lt 1048576) {
                $mb = New-Object byte[] $msz
                $fs.Position = [long]($size + 8) + [long]$mainNode.Value.offset
                $got2 = 0
                while ($got2 -lt $msz) {
                    $n2 = $fs.Read($mb, $got2, $msz - $got2)
                    if ($n2 -le 0) { break }
                    $got2 += $n2
                }
                if ($got2 -eq $msz) {
                    $mt = [System.Text.Encoding]::UTF8.GetString($mb)
                    if ($mt -match 'remote-debugging-port') { $st.cdp = $true }
                    if ($mt -match 'remote-debugging-port\W+(\d{2,5})') { $st.port = [int]$Matches[1] }
                }
            }
        }
    } catch {
    } finally {
        if ($fs) { $fs.Close() }
    }
    return $st
}

function Update-PatchUI {
    $st = $script:PatchState
    if (-not $st) { return }
    if (-not $st.ok) {
        $lblPatchState.Text = '● 未找到游戏'
        $lblPatchState.ForeColor = $Danger
        $btnZh.Enabled = $false; $btnEn.Enabled = $false; $btnRepair.Enabled = $false
        return
    }
    if ($st.zh -and $st.cdp) { $lblPatchState.Text = '● 汉化 · 联动正常'; $lblPatchState.ForeColor = $Accent }
    elseif ($st.zh) { $lblPatchState.Text = '● 已汉化 · 联动缺失'; $lblPatchState.ForeColor = $Warn }
    elseif ($st.cdp) { $lblPatchState.Text = '● 英文 · 联动正常'; $lblPatchState.ForeColor = $Muted }
    else { $lblPatchState.Text = '● 原版 · 未启用联动'; $lblPatchState.ForeColor = $Warn }
    # 按钮始终可点：重复点会给提示，不靠置灰表达状态（置灰字太暗看不清）
    $btnZh.Enabled = $true; $btnEn.Enabled = $true; $btnRepair.Enabled = $true
}

function Show-PatchError($err) {
    $msg = [string]$err
    if ($err -and $err.Exception) { $msg = $err.Exception.Message }
    [System.Windows.Forms.MessageBox]::Show("写入补丁失败：`r`n$msg", '游戏补丁', 'OK', 'Error') | Out-Null
}

function Invoke-Patch([string]$locale) {
    $exe = Find-Game
    if (-not $exe) {
        [System.Windows.Forms.MessageBox]::Show('没找到游戏安装位置，请先启动一次游戏。', '游戏补丁', 'OK', 'Warning') | Out-Null
        return
    }
    $st = Get-PatchState
    $script:PatchState = $st
    if (-not $locale) { $locale = if ($st.zh) { 'zh' } else { 'en' } }
    if ($locale -eq 'zh' -and $st.zh -and $st.cdp) {
        [System.Windows.Forms.MessageBox]::Show('游戏已经是「汉化 + 联动」状态，不用重复写入。', '游戏补丁', 'OK', 'Information') | Out-Null
        return
    }
    if ($locale -eq 'en' -and -not $st.zh) {
        [System.Windows.Forms.MessageBox]::Show('当前已经是英文界面。', '游戏补丁', 'OK', 'Information') | Out-Null
        return
    }
    $node = Find-Node
    if (-not $node) {
        [System.Windows.Forms.MessageBox]::Show('找不到 Node.js（需要 Node 16 以上）。', '游戏补丁', 'OK', 'Error') | Out-Null
        return
    }

    $gp = Get-GameWindow
    if ($gp) {
        $ans = [System.Windows.Forms.MessageBox]::Show("写入补丁需要先退出游戏（游戏关闭时会自动存档）。`r`n现在自动退出并继续吗？", '游戏补丁', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
        try { $gp.CloseMainWindow() | Out-Null } catch { }
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            try { $gp.Refresh() } catch { }
            if ($gp.HasExited) { break }
        }
        if (-not $gp.HasExited) {
            try { Stop-Process -Id $gp.Id -Force -ErrorAction SilentlyContinue } catch { }
            Start-Sleep -Seconds 1
        }
    }

    $lblPatchState.Text = '● 写入中…'
    $lblPatchState.ForeColor = $Warn
    $lblPatchState.Refresh()
    [System.Windows.Forms.Application]::DoEvents()

    $script:PatchBusy = $true
    $raw = ''
    try {
        $raw = (& $node (Join-Path $Dir 'tools\game-patch.js') 'install' '--game' $exe '--locale' $locale 2>&1 | Out-String)
    } finally {
        $script:PatchBusy = $false
    }

    $r = $null
    try {
        $line = $raw -split "`r?`n" | Where-Object { $_.Trim().StartsWith('{') } | Select-Object -Last 1
        if ($line) { $r = $line | ConvertFrom-Json }
    } catch { }

    $script:PatchState = Get-PatchState
    Update-PatchUI

    if (-not $r -or -not $r.ok) {
        $msg = '未知错误'
        if ($r -and $r.error) { $msg = [string]$r.error }
        elseif ($raw.Trim()) { $msg = $raw.Trim() }
        [System.Windows.Forms.MessageBox]::Show("写入补丁失败：`r`n$msg", '游戏补丁', 'OK', 'Error') | Out-Null
        return
    }

    if ((Get-DaemonPid) -eq 0) { Start-Daemon }

    $head = if ($locale -eq 'zh') { '汉化完成 ✔' } else { '已切回英文界面 ✔' }
    $msg = $head + "`r`n`r`n重启游戏后生效。现在启动游戏吗？"
    if ($r.warning) { $msg = $head + "`r`n`r`n注意：" + [string]$r.warning + "`r`n`r`n现在启动游戏吗？" }
    $ans = [System.Windows.Forms.MessageBox]::Show($msg, '游戏补丁', 'YesNo', 'Information')
    if ($ans -eq 'Yes') {
        try { Start-Process 'steam://rungameid/1399720' } catch {
            [System.Windows.Forms.MessageBox]::Show('启动游戏失败，请从 Steam 手动启动。', '游戏补丁', 'OK', 'Warning') | Out-Null
        }
    }
}

# ---------- daemon ----------
function Get-DaemonPid {
    try {
        $lock = Join-Path $Dir 'daemon.lock'
        if (-not (Test-Path $lock)) { return 0 }
        $p = [int](Get-Content $lock -Raw -ErrorAction Stop)
        if ($p -le 0) { return 0 }
        $proc = Get-Process -Id $p -ErrorAction SilentlyContinue
        if ($proc -and $proc.ProcessName -eq 'node') { return $p }
    } catch { }
    return 0
}

function Start-Daemon {
    if ((Get-DaemonPid) -gt 0) { return }
    $node = Find-Node
    if (-not $node) { $node = 'node.exe' }
    Start-Process -FilePath $node -ArgumentList 'agent-daemon.js' -WorkingDirectory $Dir -WindowStyle Hidden | Out-Null
}

function Stop-Daemon {
    $pid2 = Get-DaemonPid
    if ($pid2 -gt 0) { Stop-Process -Id $pid2 -Force -ErrorAction SilentlyContinue; return }
    Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*agent-daemon.js*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

# launch game if needed, then daemon
if (-not (Get-GameWindow)) {
    Start-Process 'steam://rungameid/1399720'
}
Start-Daemon
Write-Control

# watchdog: if the daemon dies (crash / killed), bring it back
$watchdog = New-Object System.Windows.Forms.Timer
$watchdog.Interval = 5000
$watchdog.Add_Tick({
    try {
        if ((Get-DaemonPid) -eq 0) { Start-Daemon }
    } catch { }
})
$watchdog.Start()

# ---------- info window (challenges / achievements / guide) ----------
function Show-Info {
    $g = New-Object System.Windows.Forms.Form
    $g.Text = '反物质维度 · 资料'
    $g.Size = New-Object System.Drawing.Size(640, 660)
    $g.BackColor = $Bg
    $g.ForeColor = $Text
    $g.StartPosition = 'CenterParent'
    $g.FormBorderStyle = 'FixedToolWindow'
    $g.TopMost = $false
    $g.ShowInTaskbar = $false

    $nav = @{}
    $panels = @{}
    $navDefs = @(@('挑战', 0), @('成就', 1), @('攻略', 2))

    $content = New-Object System.Windows.Forms.Panel
    $content.Location = New-Object System.Drawing.Point(112, 12)
    $content.Size = New-Object System.Drawing.Size(510, 556)
    $content.BackColor = $Bg
    $g.Controls.Add($content)



    foreach ($d in $navDefs) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $d[0]
        $b.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
        $b.FlatStyle = 'Flat'
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.BorderColor = $Line
        $b.BackColor = $Card
        $b.ForeColor = $Muted
        $b.Location = New-Object System.Drawing.Point(12, (12 + $d[1] * 46))
        $b.Size = New-Object System.Drawing.Size(90, 40)
        $b.Cursor = 'Hand'
        $b.Tag = $d[1]
        $g.Controls.Add($b)
        $nav[$d[1]] = $b

        $p = New-Object System.Windows.Forms.Panel
        $p.Location = New-Object System.Drawing.Point(0, 0)
        $p.Size = New-Object System.Drawing.Size(510, 556)
        $p.BackColor = $Bg
        $p.Visible = $false
        $content.Controls.Add($p)
        $panels[$d[1]] = $p
    }

    # ---- challenges ----
    $pChal = $panels[0]
    $st = $script:LastStatus
    $curN = 0; $curI = 0
    $nStates = @(); $iStates = @()
    if ($st) {
        if ($null -ne $st.challenge) { $curN = [int]$st.challenge.normal; $curI = [int]$st.challenge.infinity }
        if ($st.chN) { $nStates = @($st.chN) }
        if ($st.chI) { $iStates = @($st.chI) }
    }

    $lblCur = New-Object System.Windows.Forms.Label
    $lblCur.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
    $lblCur.ForeColor = $Text
    $lblCur.AutoSize = $false
    $lblCur.Location = New-Object System.Drawing.Point(4, 4)
    $lblCur.Size = New-Object System.Drawing.Size(500, 24)
    $curText = '当前：无挑战'
    if ($curN -gt 0) { $curText = "当前：普通挑战 $curN" }
    if ($curI -gt 0) { $curText = "当前：无限挑战 $curI" }
    $lblCur.Text = $curText
    $pChal.Controls.Add($lblCur)

    $capN = New-Object System.Windows.Forms.Label
    $capN.Text = '普通挑战（C1–C12）'
    $capN.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
    $capN.ForeColor = $Muted
    $capN.AutoSize = $true
    $capN.Location = New-Object System.Drawing.Point(4, 40)
    $pChal.Controls.Add($capN)

    for ($i = 1; $i -le 12; $i++) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = "C$i"
        $b.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
        $b.FlatStyle = 'Flat'
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.BorderColor = $Line
        $b.BackColor = $Card
        $b.ForeColor = $Text
        $unlocked = $true; $done = $false
        if ($nStates.Count -ge $i) { $unlocked = [bool]$nStates[$i - 1].u; $done = [bool]$nStates[$i - 1].c }
        if ($i -eq 1) {
            # C1 是“第 1 维度自动购买器”，首次无限自动完成，游戏源码里 start() 直接 return，进不去
            $b.Text = 'C1·自动'
            $b.Enabled = $false
            $b.ForeColor = $Muted
        }
        elseif (-not $unlocked) { $b.Enabled = $false; $b.ForeColor = $Muted }
        elseif ($done) { $b.ForeColor = $Accent }
        $col = ($i - 1) % 4; $row = [math]::Floor(($i - 1) / 4)
        $b.Location = New-Object System.Drawing.Point((4 + $col * 124), (64 + $row * 42))
        $b.Size = New-Object System.Drawing.Size(116, 34)
        $b.Cursor = 'Hand'
        $id = $i
        $b.Add_Click({
            $ans = [System.Windows.Forms.MessageBox]::Show("进入普通挑战 C$id？会立即重置当前进度，建议先备份。", "确认进入挑战", "YesNo", "Warning")
            if ($ans -eq "Yes") { Send-ChallengeStart 'normal' $id }
        }.GetNewClosure())
        $pChal.Controls.Add($b)
    }

    $capI = New-Object System.Windows.Forms.Label
    $capI.Text = '无限挑战（IC1–IC8）'
    $capI.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
    $capI.ForeColor = $Muted
    $capI.AutoSize = $true
    $capI.Location = New-Object System.Drawing.Point(4, 200)
    $pChal.Controls.Add($capI)

    for ($i = 1; $i -le 8; $i++) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = "IC$i"
        $b.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
        $b.FlatStyle = 'Flat'
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.BorderColor = $Line
        $b.BackColor = $Card
        $b.ForeColor = $Text
        $unlocked = $true; $done = $false
        if ($iStates.Count -ge $i) { $unlocked = [bool]$iStates[$i - 1].u; $done = [bool]$iStates[$i - 1].c }
        if (-not $unlocked) { $b.Enabled = $false; $b.ForeColor = $Muted }
        elseif ($done) { $b.ForeColor = $Accent }
        $col = ($i - 1) % 4; $row = [math]::Floor(($i - 1) / 4)
        $b.Location = New-Object System.Drawing.Point((4 + $col * 124), (224 + $row * 42))
        $b.Size = New-Object System.Drawing.Size(116, 34)
        $b.Cursor = 'Hand'
        $id = $i
        $b.Add_Click({
            $ans = [System.Windows.Forms.MessageBox]::Show("进入无限挑战 IC$id？会立即重置当前进度。", "确认进入挑战", "YesNo", "Warning")
            if ($ans -eq "Yes") { Send-ChallengeStart 'infinity' $id }
        }.GetNewClosure())
        $pChal.Controls.Add($b)
    }

    $btnExit = New-Object System.Windows.Forms.Button
    $btnExit.Text = '退出当前挑战'
    $btnExit.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $btnExit.FlatStyle = 'Flat'
    $btnExit.FlatAppearance.BorderSize = 1
    $btnExit.FlatAppearance.BorderColor = $Warn
    $btnExit.BackColor = $Card
    $btnExit.ForeColor = $Warn
    $btnExit.Location = New-Object System.Drawing.Point(4, 330)
    $btnExit.Size = New-Object System.Drawing.Size(160, 36)
    $btnExit.Cursor = 'Hand'
    # 窗口打开后挑战状态可能变化，按钮保持可点，由 daemon 回报“当前没有在挑战里”
    $btnExit.Enabled = $true
    $btnExit.Add_Click({ Send-ChallengeExit })
    $pChal.Controls.Add($btnExit)

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = '绿字 = 已完成，灰字 = 未解锁。进入挑战会立即重置当前进度，建议先备份。'
    $hint.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
    $hint.ForeColor = $Muted
    $hint.AutoSize = $false
    $hint.Location = New-Object System.Drawing.Point(4, 378)
    $hint.Size = New-Object System.Drawing.Size(500, 40)
    $pChal.Controls.Add($hint)

    # ---- achievements ----
    $pAch = $panels[1]
    $achText = '（暂无数据）'
    if ($st -and $st.ach -and $st.ach.Count -gt 0) {
        $lines = @()
        foreach ($a in $st.ach) {
            $lines += ("• " + $a.name + "`r`n   " + $a.desc)
        }
        $achText = $lines -join "`r`n`r`n"
    }
    $tbAch = New-Object System.Windows.Forms.TextBox
    $tbAch.Multiline = $true
    $tbAch.ReadOnly = $true
    $tbAch.ScrollBars = 'Vertical'
    $tbAch.BorderStyle = 'None'
    $tbAch.BackColor = $Bg
    $tbAch.ForeColor = $Text
    $tbAch.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
    $tbAch.Dock = 'Fill'
    $tbAch.Text = $achText
    $pAch.Controls.Add($tbAch)

    # ---- guide ----
    $pGuide = $panels[2]
    $tbGuide = New-Object System.Windows.Forms.TextBox
    $tbGuide.Multiline = $true
    $tbGuide.ReadOnly = $true
    $tbGuide.ScrollBars = 'Vertical'
    $tbGuide.BorderStyle = 'None'
    $tbGuide.BackColor = $Bg
    $tbGuide.ForeColor = $Text
    $tbGuide.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
    $tbGuide.Dock = 'Fill'
    $tbGuide.Text = @"
【无限之前】
1. 买维度、计数频率；产量卡住就买维度提升（20 个当前最高维度）。
2. 能买星系先买星系（它会重置维度提升）。
3. 献祭在 5 次提升后解锁，倍率高时再献，别卡在提升/星系前。
4. 反物质到 1.8e308 大坍缩拿第一个无限点数。

【无限阶段】
1. IP 先买无限升级，再解锁自动购买器。
2. 自动购买器：维度设购买最大，间隔能升就升。
3. 打破无限后 IP 按 log 计算，可反复大坍缩刷 IP。

【永恒阶段】
1. 时间研究优先 TS11/21/22/31/32/41/42。
2. 永恒挑战 EC1→EC12，打不过先刷 EP。
3. 自动机在现实阶段解锁。

【通用技巧】
- 按住数字键买维度；按住按钮再按 H 可以「卡键」。
- 备份按钮在面板工具区，重置前先备一份。
"@
    $pGuide.Controls.Add($tbGuide)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = '关闭'
    $btnClose.FlatStyle = 'Flat'
    $btnClose.FlatAppearance.BorderSize = 1
    $btnClose.FlatAppearance.BorderColor = $Line
    $btnClose.BackColor = $Card
    $btnClose.ForeColor = $Text
    $btnClose.Location = New-Object System.Drawing.Point(500, 580)
    $btnClose.Size = New-Object System.Drawing.Size(112, 34)
    $btnClose.Cursor = 'Hand'
    $btnClose.Add_Click({ $g.Close() })
    $g.Controls.Add($btnClose)

    for ($i = 0; $i -lt 3; $i++) {
        $idx = $i
        $nav[$i].Add_Click({
            for ($k = 0; $k -lt 3; $k++) { $panels[$k].Visible = ($k -eq $idx) }
            for ($k = 0; $k -lt 3; $k++) {
                if ($k -eq $idx) { $nav[$k].BackColor = $AccentDim; $nav[$k].ForeColor = $Accent }
                else { $nav[$k].BackColor = $Card; $nav[$k].ForeColor = $Muted }
            }
        }.GetNewClosure())
    }
    for ($k = 0; $k -lt 3; $k++) { $panels[$k].Visible = ($k -eq 0) }
    $nav[0].BackColor = $AccentDim; $nav[0].ForeColor = $Accent
    $g.ShowDialog($form) | Out-Null
}

# ---------- strategy params dialog ----------

function Show-Params {
        $f = New-Object System.Windows.Forms.Form
    $f.Text = '策略参数'
    $f.Size = New-Object System.Drawing.Size(400, 788)
    $f.BackColor = $Bg
    $f.ForeColor = $Text
    $f.FormBorderStyle = 'FixedToolWindow'
    $f.StartPosition = 'CenterParent'
    $f.TopMost = $false
    $f.ShowInTaskbar = $false

    function L([string]$t, [int]$x, [int]$y, [int]$w, $color) {
        $lb = New-Object System.Windows.Forms.Label
        $lb.Text = $t
        $lb.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
        $lb.ForeColor = $color
        $lb.AutoSize = $false
        $lb.Location = New-Object System.Drawing.Point($x, $y)
        $lb.Size = New-Object System.Drawing.Size($w, 22)
        $f.Controls.Add($lb)
        return $lb
    }

    L '优先目标' 18 20 80 $Muted | Out-Null
    $cb1 = New-Object System.Windows.Forms.ComboBox
    $cb1.DropDownStyle = 'DropDownList'; $cb1.FlatStyle = 'Flat'
    $cb1.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $cb1.BackColor = $Card; $cb1.ForeColor = $Text
    $cb1.Items.AddRange(@('星系优先（推荐）', '维度提升优先'))
    $cb1.SelectedIndex = if ($script:Priority -eq 'boost') { 1 } else { 0 }
    $cb1.Location = New-Object System.Drawing.Point(140, 18); $cb1.Size = New-Object System.Drawing.Size(230, 26)
    $f.Controls.Add($cb1)

    L '献祭倍率阈值' 18 62 100 $Muted | Out-Null
    $n1 = New-Object System.Windows.Forms.NumericUpDown
    $n1.Minimum = 1; $n1.Maximum = 20; $n1.DecimalPlaces = 1; $n1.Increment = 0.1
    $n1.Value = [decimal][Math]::Min(20, [Math]::Max(1, $script:SacThreshold))
    $n1.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n1.BackColor = $Card; $n1.ForeColor = $Text; $n1.BorderStyle = 'FixedSingle'
    $n1.Location = New-Object System.Drawing.Point(140, 60); $n1.Size = New-Object System.Drawing.Size(90, 26)
    $f.Controls.Add($n1)
    L '倍率 ≥ 该值才献祭' 240 62 140 $Muted | Out-Null

    L '自动提升上限' 18 104 100 $Muted | Out-Null
    $n2 = New-Object System.Windows.Forms.NumericUpDown
    $n2.Minimum = 0; $n2.Maximum = 999
    $n2.Value = [decimal][Math]::Min(999, [Math]::Max(0, $script:BoostLimit))
    $n2.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n2.BackColor = $Card; $n2.ForeColor = $Text; $n2.BorderStyle = 'FixedSingle'
    $n2.Location = New-Object System.Drawing.Point(140, 102); $n2.Size = New-Object System.Drawing.Size(90, 26)
    $f.Controls.Add($n2)
    L '0 = 不限' 240 104 120 $Muted | Out-Null

    L '星系上限' 18 146 100 $Muted | Out-Null
    $n3 = New-Object System.Windows.Forms.NumericUpDown
    $n3.Minimum = 0; $n3.Maximum = 99
    $n3.Value = [decimal][Math]::Min(99, [Math]::Max(0, $script:GalaxyLimit))
    $n3.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n3.BackColor = $Card; $n3.ForeColor = $Text; $n3.BorderStyle = 'FixedSingle'
    $n3.Location = New-Object System.Drawing.Point(140, 144); $n3.Size = New-Object System.Drawing.Size(90, 26)
    $f.Controls.Add($n3)
    L '0 = 不限' 240 146 120 $Muted | Out-Null

    $chk1 = New-Object System.Windows.Forms.CheckBox
    $chk1.Text = '自动购买计数频率'
    $chk1.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chk1.ForeColor = $Text; $chk1.BackColor = $Bg; $chk1.FlatStyle = 'Flat'
    $chk1.Checked = $script:AutoTicks
    $chk1.AutoSize = $true
    $chk1.Location = New-Object System.Drawing.Point(18, 190)
    $f.Controls.Add($chk1)

    $chk2 = New-Object System.Windows.Forms.CheckBox
    $chk2.Text = '攒钱模式（临近维度提升时停止买低维）'
    $chk2.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chk2.ForeColor = $Text; $chk2.BackColor = $Bg; $chk2.FlatStyle = 'Flat'
    $chk2.Checked = $script:SaveMode
    $chk2.AutoSize = $true
    $chk2.Location = New-Object System.Drawing.Point(18, 220)
    $f.Controls.Add($chk2)

    L '攒钱触发倍数' 18 260 100 $Muted | Out-Null
    $n4 = New-Object System.Windows.Forms.NumericUpDown
    $n4.Minimum = 1; $n4.Maximum = 50; $n4.DecimalPlaces = 1; $n4.Increment = 0.5
    $n4.Value = [decimal][Math]::Min(50, [Math]::Max(1, $script:SaveFactor))
    $n4.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n4.BackColor = $Card; $n4.ForeColor = $Text; $n4.BorderStyle = 'FixedSingle'
    $n4.Location = New-Object System.Drawing.Point(140, 258); $n4.Size = New-Object System.Drawing.Size(90, 26)
    $f.Controls.Add($n4)
    L '≤ 当前反物质 × 倍数' 240 260 150 $Muted | Out-Null

    # ---- 无限阶段 ----
    L '—— 无限阶段 ——' 18 296 200 $Accent | Out-Null

    $chkInf = New-Object System.Windows.Forms.CheckBox
    $chkInf.Text = '自动买无限升级（按性价比顺序）'
    $chkInf.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chkInf.ForeColor = $Text; $chkInf.BackColor = $Bg; $chkInf.FlatStyle = 'Flat'
    $chkInf.Checked = $script:InfBuy
    $chkInf.AutoSize = $true
    $chkInf.Location = New-Object System.Drawing.Point(18, 324)
    $f.Controls.Add($chkInf)

    $chkId = New-Object System.Windows.Forms.CheckBox
    $chkId.Text = '自动买无限维度（开一档买满一档）'
    $chkId.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chkId.ForeColor = $Text; $chkId.BackColor = $Bg; $chkId.FlatStyle = 'Flat'
    $chkId.Checked = $script:IdBuy
    $chkId.AutoSize = $true
    $chkId.Location = New-Object System.Drawing.Point(18, 352)
    $f.Controls.Add($chkId)

    $chkBrk = New-Object System.Windows.Forms.CheckBox
    $chkBrk.Text = '自动断无限（顺便升满大坍缩购买器间隔）'
    $chkBrk.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chkBrk.ForeColor = $Text; $chkBrk.BackColor = $Bg; $chkBrk.FlatStyle = 'Flat'
    $chkBrk.Checked = $script:AutoBreak
    $chkBrk.AutoSize = $true
    $chkBrk.Location = New-Object System.Drawing.Point(18, 380)
    $f.Controls.Add($chkBrk)

    L '大坍缩策略' 18 410 100 $Muted | Out-Null
    $cbCr = New-Object System.Windows.Forms.ComboBox
    $cbCr.DropDownStyle = 'DropDownList'; $cbCr.FlatStyle = 'Flat'
    $cbCr.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $cbCr.BackColor = $Card; $cbCr.ForeColor = $Text
    $cbCr.Items.AddRange(@('智能（推荐）', '总是立刻坍缩', '按目标 IP', '关闭'))
    $cbCr.SelectedIndex = switch ($script:CrunchMode) {
        'always' { 1 }
        'target' { 2 }
        'off' { 3 }
        default { 0 }
    }
    $cbCr.Location = New-Object System.Drawing.Point(140, 408); $cbCr.Size = New-Object System.Drawing.Size(230, 26)
    $f.Controls.Add($cbCr)

    L '坍缩倍数阈值' 18 452 100 $Muted | Out-Null
    $n5 = New-Object System.Windows.Forms.NumericUpDown
    $n5.Minimum = 1; $n5.Maximum = 100; $n5.DecimalPlaces = 1; $n5.Increment = 0.5
    $n5.Value = [decimal][Math]::Min(100, [Math]::Max(1, $script:CrunchRatio))
    $n5.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n5.BackColor = $Card; $n5.ForeColor = $Text; $n5.BorderStyle = 'FixedSingle'
    $n5.Location = New-Object System.Drawing.Point(140, 450); $n5.Size = New-Object System.Drawing.Size(90, 26)
    $f.Controls.Add($n5)
    L '收益 ≥ 现有 IP × 倍数' 240 452 150 $Muted | Out-Null

    L '目标 IP' 18 494 100 $Muted | Out-Null
    $n6 = New-Object System.Windows.Forms.NumericUpDown
    $n6.Minimum = 0; $n6.Maximum = 1000000000000000; $n6.DecimalPlaces = 0; $n6.Increment = 1
    $n6.Value = [decimal][Math]::Min(1000000000000000, [Math]::Max(0, $script:CrunchTarget))
    $n6.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n6.BackColor = $Card; $n6.ForeColor = $Text; $n6.BorderStyle = 'FixedSingle'
    $n6.Location = New-Object System.Drawing.Point(140, 492); $n6.Size = New-Object System.Drawing.Size(110, 26)
    $f.Controls.Add($n6)
    L '0 = 只按倍数判断' 258 494 130 $Muted | Out-Null

    $chkAb = New-Object System.Windows.Forms.CheckBox
    $chkAb.Text = '自动升级自动购买器（自动化页的间隔升级）'
    $chkAb.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chkAb.ForeColor = $Text; $chkAb.BackColor = $Bg; $chkAb.FlatStyle = 'Flat'
    $chkAb.Checked = $script:AbAuto
    $chkAb.AutoSize = $true
    $chkAb.Location = New-Object System.Drawing.Point(18, 528)
    $f.Controls.Add($chkAb)

    L '单档花费上限' 18 566 100 $Muted | Out-Null
    $n7 = New-Object System.Windows.Forms.NumericUpDown
    $n7.Minimum = 1; $n7.Maximum = 100000; $n7.DecimalPlaces = 0; $n7.Increment = 10
    $n7.Value = [decimal][Math]::Min(100000, [Math]::Max(1, $script:AbCap))
    $n7.Font = New-Object System.Drawing.Font('Consolas', 10)
    $n7.BackColor = $Card; $n7.ForeColor = $Text; $n7.BorderStyle = 'FixedSingle'
    $n7.Location = New-Object System.Drawing.Point(140, 564); $n7.Size = New-Object System.Drawing.Size(70, 26)
    $f.Controls.Add($n7)
    L 'IP（最便宜优先）' 218 566 170 $Muted | Out-Null
    $chkBup = New-Object System.Windows.Forms.CheckBox
    $chkBup.Text = '自动买断无限升级（按性价比顺序）'
    $chkBup.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $chkBup.ForeColor = $Text; $chkBup.BackColor = $Bg; $chkBup.FlatStyle = 'Flat'
    $chkBup.Checked = $script:BupAuto
    $chkBup.AutoSize = $true
    $chkBup.Location = New-Object System.Drawing.Point(18, 600)
    $f.Controls.Add($chkBup)

    $btnOn = New-Object System.Windows.Forms.Button
    $btnOn.Text = '一键开启'
    $btnOn.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9.5)
    $btnOn.FlatStyle = 'Flat'
    $btnOn.FlatAppearance.BorderSize = 1
    $btnOn.FlatAppearance.BorderColor = $Accent
    $btnOn.BackColor = $AccentDim; $btnOn.ForeColor = $Accent
    $btnOn.Location = New-Object System.Drawing.Point(18, 654); $btnOn.Size = New-Object System.Drawing.Size(120, 34)
    $btnOn.Cursor = 'Hand'
    $btnOn.Add_Click({ $script:AbMode = 'on'; Send-Command 'autobuyers' })
    $f.Controls.Add($btnOn)

    $btnTune = New-Object System.Windows.Forms.Button
    $btnTune.Text = '优化配置（购买最大）'
    $btnTune.Font = New-Object System.Drawing.Font('Microsoft YaHei', 9)
    $btnTune.FlatStyle = 'Flat'
    $btnTune.FlatAppearance.BorderSize = 1
    $btnTune.FlatAppearance.BorderColor = $Accent
    $btnTune.BackColor = $Card; $btnTune.ForeColor = $Accent
    $btnTune.Location = New-Object System.Drawing.Point(146, 654); $btnTune.Size = New-Object System.Drawing.Size(170, 34)
    $btnTune.Cursor = 'Hand'
    $btnTune.Add_Click({ $script:AbMode = 'tune'; Send-Command 'autobuyers' })
    $f.Controls.Add($btnTune)

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text = '保存'
    $btnSave.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10, [System.Drawing.FontStyle]::Bold)
    $btnSave.FlatStyle = 'Flat'
    $btnSave.FlatAppearance.BorderSize = 0
    $btnSave.BackColor = $AccentDim; $btnSave.ForeColor = $Accent
    $btnSave.Location = New-Object System.Drawing.Point(196, 712); $btnSave.Size = New-Object System.Drawing.Size(84, 34)
    $btnSave.Cursor = 'Hand'
    $btnSave.Add_Click({
        $script:Priority = if ($cb1.SelectedIndex -eq 1) { 'boost' } else { 'galaxy' }
        $script:SacThreshold = [double]$n1.Value
        $script:BoostLimit = [int]$n2.Value
        $script:GalaxyLimit = [int]$n3.Value
        $script:AutoTicks = [bool]$chk1.Checked
        $script:SaveMode = [bool]$chk2.Checked
        $script:SaveFactor = [double]$n4.Value
        $script:InfBuy = [bool]$chkInf.Checked
        $script:IdBuy = [bool]$chkId.Checked
        $script:AutoBreak = [bool]$chkBrk.Checked
        $script:CrunchMode = @('smart', 'always', 'target', 'off')[[int]$cbCr.SelectedIndex]
        $script:CrunchRatio = [double]$n5.Value
        $script:CrunchTarget = [double]$n6.Value
        $script:AbAuto = [bool]$chkAb.Checked
        $script:AbCap = [double]$n7.Value
        $script:BupAuto = [bool]$chkBup.Checked
        $script:Crunch = ($script:CrunchMode -ne 'off')
        Write-Control
        $f.Close()
    })
    $f.Controls.Add($btnSave)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'
    $btnCancel.Font = New-Object System.Drawing.Font('Microsoft YaHei', 10)
    $btnCancel.FlatStyle = 'Flat'
    $btnCancel.FlatAppearance.BorderSize = 1
    $btnCancel.FlatAppearance.BorderColor = $Line
    $btnCancel.BackColor = $Card; $btnCancel.ForeColor = $Muted
    $btnCancel.Location = New-Object System.Drawing.Point(290, 712); $btnCancel.Size = New-Object System.Drawing.Size(84, 34)
    $btnCancel.Cursor = 'Hand'
    $btnCancel.Add_Click({ $f.Close() })
    $f.Controls.Add($btnCancel)

    $f.ShowDialog($form) | Out-Null
}

# ---------- refresh ----------
function Format-Num($v) {
    $s = [string]$v
    # 超过 double 范围的写法（如 5.48e+869）直接按尾数/指数格式化，别去 Parse（会变 ∞）
    if ($s -match '^([0-9.]+)e\+?([0-9]+)$') {
        $mant = [double]$Matches[1]; $exp = [int]$Matches[2]
        if ($exp -lt 4) { return [string][math]::Round($mant * [math]::Pow(10, $exp)) }
        return ('{0:F2}e{1}' -f $mant, $exp)
    }
    $d = 0.0
    if (-not [double]::TryParse($s, [ref]$d)) { return $s }
    if ($d -lt 10000) { return [string][math]::Round($d) }
    $e = [math]::Floor([math]::Log10($d))
    $m = $d / [math]::Pow(10, $e)
    return ('{0:F2}e{1}' -f $m, $e)
}

function Refresh-UI {
    try {
        if (-not (Test-Path $StatusPath)) { return }
        $json = [System.IO.File]::ReadAllText($StatusPath, [System.Text.Encoding]::UTF8)
        if (-not $json) { return }
        $st = $json | ConvertFrom-Json
        $script:LastStatus = $st
        if ($st.connected) {
            $statusDot.ForeColor = $Accent
            $statusText.Text = if ($st.auto) { '运行中' } else { '仅观察' }
        } else {
            $statusDot.ForeColor = $Danger; $statusText.Text = '未连接'
        }
        $lblAm.Text = Format-Num $st.am
        $rateTxt = '产量 ' + (Format-Num $st.rate) + ' / 秒'
        if ($null -ne $st.ip -and ([string]$st.ip -ne '') -and (($st.infinitied -as [int]) -gt 0 -or $st.broken)) {
            $rateTxt = $rateTxt + '  ·  IP ' + (Format-Num $st.ip)
            if ($null -ne $st.ipGain) { $rateTxt = $rateTxt + ' (+' + (Format-Num $st.ipGain) + ')' }
            if ($st.ipPerHour) { $rateTxt = $rateTxt + ' · ≈' + [string]$st.ipPerHour + '/时' }
            if ($st.broken) { $rateTxt = $rateTxt + ' · 已断' }
        }
        $lblRate.Text = $rateTxt
        $lblBoost.Text = [string]$st.boosts
        $lblGal.Text = [string]$st.galaxies
        if ($st.milestone) {
            $lblGoal.Text = '当前目标：' + [string]$st.milestone.label + '   ' + [string]$st.milestone.have + ' / ' + [string]$st.milestone.need
            $script:GoalPct = [double]$st.milestone.pct
            $barBg.Invalidate()
        } elseif ($null -ne $st.req) {
            $have = [double]$st.req.have
            $need = [double]$st.req.amount
            $lblGoal.Text = "当前目标：第 $($st.req.tier) 维度  " + [math]::Floor($have) + ' / ' + $need
            $pct = 0.0
            if ($need -gt 0) { $pct = [math]::Min(1.0, $have / $need) }
            $script:GoalPct = $pct
            $barBg.Invalidate()
        }
        $adv = [string]$st.advice
        if ($st.eta) { $adv = $adv + ' · 预计 ' + $st.eta }
        elseif ($st.needCost) { $adv = $adv + ' · 还需 ' + $st.needCost + ' 反物质' }
        $lblAdvice.Text = '建议：' + $adv
        if ($st.log) { $logBox.Text = ($st.log -join "`r`n"); $logBox.SelectionStart = $logBox.Text.Length; $logBox.ScrollToCaret() }
    } catch { }
    # 补丁状态 4 秒刷一次（读 asar 头，开销很小）
    try {
        $script:Tick = ($script:Tick + 1) % 8
        if ($script:Tick -eq 0 -and -not $script:PatchBusy) {
            $script:PatchState = Get-PatchState
            Update-PatchUI
        }
    } catch { }
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({ Refresh-UI })
$timer.Start()

$form.Add_FormClosing({
    $timer.Stop()
    $watchdog.Stop()
    Write-Control
    Stop-Daemon
})

function Update-Layout {
    $footerTop = $form.Height - 44
    $logBox.Top = 658
    $logBox.Height = [int][Math]::Max(80, $footerTop - 8 - 658)
    $btnSnap.Top = [int]$footerTop
    $btnExit.Top = [int]$footerTop
    $btnSnap.BringToFront()
    $btnExit.BringToFront()
}
$form.Add_Resize({ Update-Layout })
$form.Add_Shown({ Refresh-UI; Update-Layout; $script:PatchState = Get-PatchState; Update-PatchUI })
[System.Windows.Forms.Application]::Run($form)
