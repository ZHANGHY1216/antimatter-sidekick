param(
    [switch]$Restore
)
# Enables the CDP debugging port in the Electron game by patching resources/app.asar.
# A backup (app.asar.bak) is created; -Restore puts it back.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$CfgPath = Join-Path $Root 'config.json'

function Find-Node {
    $cmd = Get-Command node.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in @("$env:ProgramFiles\nodejs\node.exe", "$env:LOCALAPPDATA\Programs\rea\node-v24.23.0-win-x64\node.exe")) {
        if (Test-Path $p) { return $p }
    }
    throw 'Node.js not found. Install Node 16+ or put node.exe on PATH.'
}

function Find-GameDir {
    if (Test-Path $CfgPath) {
        try {
            $c = Get-Content $CfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($c.gamePath -and (Test-Path $c.gamePath)) { return Split-Path -Parent $c.gamePath }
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
        $d = Join-Path $lib 'steamapps\common\Antimatter Dimensions'
        if (Test-Path (Join-Path $d 'Antimatter Dimensions.exe')) { return $d }
    }
    throw 'Game folder not found. Launch the assistant once (it writes config.json) or edit config.json manually.'
}

$gameDir = Find-GameDir
$res = Join-Path $gameDir 'resources'
$asar = Join-Path $res 'app.asar'
$bak = Join-Path $res 'app.asar.bak'
if (-not (Test-Path $asar)) { throw "app.asar not found: $asar" }

if ($Restore) {
    if (-not (Test-Path $bak)) { throw "backup not found: $bak" }
    Copy-Item $bak $asar -Force
    Write-Host '[OK] restored original app.asar'
    exit 0
}

if (Get-Process -Name 'Antimatter Dimensions' -ErrorAction SilentlyContinue) {
    throw 'Please close the game first.'
}

if (-not (Test-Path $bak)) { Copy-Item $asar $bak -Force; Write-Host "[OK] backup: $bak" }

$node = Find-Node
$tmp = Join-Path $env:TEMP ('ad-sidekick-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
try {
    & $node (Join-Path $PSScriptRoot 'asar-extract.js') $asar $tmp | Out-Null
    $mainPath = Join-Path $tmp 'main.js'
    if (-not (Test-Path $mainPath)) { throw 'main.js not found inside app.asar' }
    $main = [System.IO.File]::ReadAllText($mainPath, [System.Text.Encoding]::UTF8)
    if ($main -notmatch 'remote-debugging-port') {
        $anchor = "const {app, Menu, BrowserWindow, globalShortcut} = require('electron')"
        $inject = $anchor + "`n`napp.commandLine.appendSwitch('remote-debugging-port', '9333')`napp.commandLine.appendSwitch('remote-allow-origins', '*')`n"
        $main = $main.Replace($anchor, $inject)
        [System.IO.File]::WriteAllText($mainPath, $main, (New-Object System.Text.UTF8Encoding($false)))
    }
    $out = Join-Path $tmp 'app.asar.new'
    $map = '{"main.js":"' + ($mainPath -replace '\\', '/') + '"}'
    & $node (Join-Path $PSScriptRoot 'asar-patch.js') $asar $out $map | Out-Null
    Copy-Item $out $asar -Force
    Write-Host '[OK] CDP enabled on port 9333. Start the game again.'
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
