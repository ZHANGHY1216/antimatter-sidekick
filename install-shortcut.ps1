param(
    [switch]$Remove
)
# Creates (or removes) the desktop shortcut. Everything stays inside this folder:
# deleting the folder is a complete uninstall.
$ErrorActionPreference = 'Stop'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$desktop = [Environment]::GetFolderPath('Desktop')
$lnk = Join-Path $desktop '反物质维度助手.lnk'

if ($Remove) {
    if (Test-Path $lnk) { Remove-Item $lnk -Force; Write-Host '[OK] shortcut removed' }
    else { Write-Host '[i] shortcut not found' }
    exit 0
}

$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnk)
$sc.TargetPath = "$env:SystemRoot\System32\wscript.exe"
$sc.Arguments = '"' + (Join-Path $Dir 'start.vbs') + '"'
$sc.WorkingDirectory = $Dir
$icon = $null
try {
    $cfgPath = Join-Path $Dir 'config.json'
    if (Test-Path $cfgPath) {
        $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg.gamePath -and (Test-Path $cfg.gamePath)) { $icon = $cfg.gamePath }
    }
} catch { }
if ($icon) { $sc.IconLocation = "$icon,0" }
$sc.Description = 'Antimatter Sidekick - 反物质维度助手'
$sc.Save()
Write-Host "[OK] shortcut created: $lnk"
