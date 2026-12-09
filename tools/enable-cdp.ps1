param(
    [switch]$Restore,          # 完全还原原版（去掉联动 + 汉化）
    [switch]$Chinese,          # 联动 + 简体中文
    [string]$Game = ''         # 游戏目录或 exe，留空则读 config.json / Steam 库
)
# 兼容旧命令行用法；真正的补丁逻辑在 tools/game-patch.js（面板里点按钮效果相同）。
#   不带参数   → 只开联动（CDP 端口 9333），界面保持英文
#   -Chinese   → 联动 + 简体中文
#   -Restore   → 完全还原原版 app.asar
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$CfgPath = Join-Path $Root 'config.json'

function Find-Node {
    $cmd = Get-Command node.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in @("$env:ProgramFiles\nodejs\node.exe", "$env:LOCALAPPDATA\Programs\rea\node-v24.23.0-win-x64\node.exe", "$env:LOCALAPPDATA\Programs\nodejs\node.exe")) {
        if (Test-Path $p) { return $p }
    }
    throw 'Node.js not found. Install Node 16+ or put node.exe on PATH.'
}

function Get-GameArg {
    if ($Game) { return $Game }
    if (Test-Path $CfgPath) {
        try {
            $c = Get-Content $CfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($c.gamePath -and (Test-Path $c.gamePath)) { return [string]$c.gamePath }
        } catch { }
    }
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
        $dir = Join-Path $lib 'steamapps\common\Antimatter Dimensions'
        if (Test-Path (Join-Path $dir 'Antimatter Dimensions.exe')) { return $dir }
    }
    throw 'Game folder not found. Launch the assistant once (it writes config.json) or pass -Game <path>.'
}

if (Get-Process -Name 'Antimatter Dimensions' -ErrorAction SilentlyContinue) {
    throw 'Please close the game first.'
}

$node = Find-Node
$tool = Join-Path $PSScriptRoot 'game-patch.js'
$gameArg = Get-GameArg

if ($Restore) {
    $out = & $node $tool 'restore' '--game' $gameArg 2>&1 | Out-String
} else {
    $locale = if ($Chinese) { 'zh' } else { 'en' }
    $out = & $node $tool 'install' '--game' $gameArg '--locale' $locale 2>&1 | Out-String
}

$line = $out -split "`r?`n" | Where-Object { $_.Trim().StartsWith('{') } | Select-Object -Last 1
if (-not $line) { throw "patch failed: $out" }
$r = $line | ConvertFrom-Json
if (-not $r.ok) { throw "patch failed: $($r.error)" }

if ($Restore) {
    Write-Host '[OK] 已还原原版 app.asar（联动与汉化都已移除）'
} elseif ($Chinese) {
    Write-Host '[OK] 联动 + 简体中文已写入。重启游戏生效。'
} else {
    Write-Host '[OK] 联动已写入（界面保持英文）。重启游戏生效。'
}
if ($r.warning) { Write-Host "[!] $($r.warning)" }
