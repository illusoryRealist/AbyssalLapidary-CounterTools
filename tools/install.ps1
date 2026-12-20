param(
    [string]$GameDir = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$PkgRoot = Split-Path -Parent $PSScriptRoot
$srcMod = Join-Path $PkgRoot 'CounterTools'
$srcLoader = Join-Path $PkgRoot 'loader'

if (-not (Test-Path -LiteralPath (Join-Path $srcMod 'Scripts\main.lua'))) {
    Stop-WithError "安装包不完整：找不到 CounterTools\Scripts\main.lua。请先把压缩包完整解压，再运行 Install.cmd。"
}

Assert-GameNotRunning
$root = Get-GameRoot $GameDir
$win64 = Join-Path $root 'GCMC\Binaries\Win64'
$ue4ssDir = Join-Path $win64 'ue4ss'
$modsDir = Join-Path $ue4ssDir 'Mods'
$destMod = Join-Path $modsDir 'CounterTools'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path (Join-Path $win64 'CounterTools-Backups') $stamp
$needBackupDir = $false

Write-Host "游戏目录：$root"

$loaderDll = Join-Path $ue4ssDir 'UE4SS.dll'
if (Test-Path -LiteralPath $loaderDll) {
    Write-Host "已检测到 UE4SS，保留现有的加载器、设置和其他 Mod。"
} else {
    $srcDwm = Join-Path $srcLoader 'dwmapi.dll'
    if (-not (Test-Path -LiteralPath $srcDwm)) {
        Stop-WithError "安装包不完整：缺少内置的 UE4SS 加载器。可参考 README 手动安装 UE4SS。"
    }
    New-Item -ItemType Directory -Force -Path $ue4ssDir | Out-Null
    $srcUe4ss = Join-Path $srcLoader 'ue4ss'
    foreach ($f in @('UE4SS.dll', 'UE4SS-settings.ini', 'LICENSE')) {
        $dst = Join-Path $ue4ssDir $f
        if (Test-Path -LiteralPath $dst) {
            New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
            $needBackupDir = $true
            Move-Item -LiteralPath $dst -Destination (Join-Path $backupDir $f) -Force
        }
        Copy-Item -LiteralPath (Join-Path $srcUe4ss $f) -Destination $dst -Force
    }
    $dstDwm = Join-Path $win64 'dwmapi.dll'
    if (Test-Path -LiteralPath $dstDwm) {
        New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
        $needBackupDir = $true
        Move-Item -LiteralPath $dstDwm -Destination (Join-Path $backupDir 'dwmapi.dll') -Force
    }
    Copy-Item -LiteralPath $srcDwm -Destination $dstDwm -Force
    Write-Host "已安装随包附带的 UE4SS 实验构建（MIT 许可）。"
}

New-Item -ItemType Directory -Force -Path $modsDir | Out-Null

$hadSettings = Test-Path -LiteralPath (Join-Path $destMod 'Scripts\settings.lua')
if (Test-Path -LiteralPath $destMod) {
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
    $needBackupDir = $true
    $oldCopy = Join-Path $backupDir 'CounterTools'
    Copy-Item -LiteralPath $destMod -Destination $oldCopy -Recurse -Force
    Write-Host "旧版 CounterTools 已备份到：$oldCopy"
    Remove-Item -LiteralPath $destMod -Recurse -Force
}

New-Item -ItemType Directory -Force -Path (Join-Path $destMod 'Scripts') | Out-Null
Copy-Item -Path (Join-Path $srcMod 'Scripts\*.lua') -Destination (Join-Path $destMod 'Scripts') -Force
New-Item -ItemType File -Path (Join-Path $destMod 'enabled.txt') -Force | Out-Null

if ($hadSettings) {
    Copy-Item -LiteralPath (Join-Path (Join-Path $backupDir 'CounterTools') 'Scripts\settings.lua') `
        -Destination (Join-Path $destMod 'Scripts\settings.lua') -Force
    Write-Host "已保留原有设置（settings.lua）。"
}

# 登记到 mods.txt（同时存在 enabled.txt，UE4SS 会加载本 Mod）
$modsTxt = Join-Path $modsDir 'mods.txt'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$line = 'CounterTools : 1'
if (Test-Path -LiteralPath $modsTxt) {
    $text = [IO.File]::ReadAllText($modsTxt)
    $nl = "`r`n"
    if ($text.Length -gt 0 -and $text -notmatch "`r`n") { $nl = "`n" }
    if ($text -match '(?m)^[ \t]*CounterTools[ \t]*:[ \t]*\d+[ \t]*(?=\r?$)') {
        $text = [regex]::Replace($text, '(?m)^[ \t]*CounterTools[ \t]*:[ \t]*\d+[ \t]*(?=\r?$)', $line)
    } else {
        if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $nl }
        $text += $line + $nl
    }
    [IO.File]::WriteAllText($modsTxt, $text, $utf8NoBom)
} else {
    [IO.File]::WriteAllText($modsTxt, $line + "`r`n", $utf8NoBom)
}

Write-Host ""
Write-Host "CounterTools 安装完成。" -ForegroundColor Green
Write-Host "Mod 位置：$destMod"
Write-Host "启动游戏后，坐到柜台或工作台即可在左侧看到工具栏。"
if ($needBackupDir) {
    Write-Host "本次备份：$backupDir"
}
Write-Host "卸载：运行 Uninstall.cmd，或删除上面的 Mod 文件夹。"
