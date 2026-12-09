# 给仓库里的 .ps1 补 UTF-8 BOM（PowerShell 5.1 只有看到 BOM 才会按 UTF-8 读脚本）
# 在 VS Code / 记事本里改过脚本后如果面板乱码或报「意外的标记」，跑一次这个就好。
#   powershell -ExecutionPolicy Bypass -File .\tools\fix-bom.ps1
param([string]$Root = '')
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }

$files = @(Get-ChildItem -Path $Root -Filter '*.ps1' -Recurse -File |
    Where-Object { $_.FullName -notmatch '\\\.git\\' })

foreach ($f in $files) {
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        Write-Host ("[skip] " + $f.Name + " 已有 BOM")
        continue
    }
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    [System.IO.File]::WriteAllText($f.FullName, $text, (New-Object System.Text.UTF8Encoding($true)))
    Write-Host ("[fix ] " + $f.Name)
}
Write-Host 'done.'
