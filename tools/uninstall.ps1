param(
    [string]$GameDir = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

Assert-GameNotRunning
$root = Get-GameRoot $GameDir
$win64 = Join-Path $root 'GCMC\Binaries\Win64'
$ue4ssDir = Join-Path $win64 'ue4ss'
$modsDir = Join-Path $ue4ssDir 'Mods'
$destMod = Join-Path $modsDir 'CounterTools'

Write-Host "游戏目录：$root"

if (-not (Test-Path -LiteralPath $destMod)) {
    Write-Host "没有找到已安装的 CounterTools，可能已经卸载。"
    exit 0
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path (Join-Path $win64 'CounterTools-Backups') ("removed-" + $stamp)
New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
$movedTo = Join-Path $backupDir 'CounterTools'
Move-Item -LiteralPath $destMod -Destination $movedTo -Force

$modsTxt = Join-Path $modsDir 'mods.txt'
if (Test-Path -LiteralPath $modsTxt) {
    $text = [IO.File]::ReadAllText($modsTxt)
    $newText = [regex]::Replace($text, '(?m)^[ \t]*CounterTools[ \t]*:[ \t]*\d+[ \t]*\r?\n?', '')
    if ($newText -ne $text) {
        [IO.File]::WriteAllText($modsTxt, $newText, (New-Object System.Text.UTF8Encoding($false)))
    }
}

Write-Host ""
Write-Host "CounterTools 已卸载。" -ForegroundColor Green
Write-Host "原文件夹已移到：$movedTo"
Write-Host "UE4SS 加载器与其他 Mod 均保持不动。"
Write-Host "如果不再使用任何 UE4SS Mod，可按 UE4SS 文档删除 Win64 下的 dwmapi.dll 和 ue4ss 文件夹。"
