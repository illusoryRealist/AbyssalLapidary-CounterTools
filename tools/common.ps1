# 安装/卸载脚本共用的路径查找与检查逻辑

function Stop-WithError([string]$Message) {
    Write-Host ""
    Write-Host "错误：$Message" -ForegroundColor Red
    exit 1
}

function Test-GameRoot([string]$Root) {
    if ([string]::IsNullOrWhiteSpace($Root)) { return $false }
    $Root = $Root.Trim().Trim('"').Trim("'")
    if (-not $Root) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Root 'GCMC\Binaries\Win64\GCMC-Win64-Shipping.exe'))
}

function Resolve-GameRoot([string]$InputPath) {
    if ([string]::IsNullOrWhiteSpace($InputPath)) { return $null }
    $cur = $InputPath.Trim().Trim('"').Trim("'")
    if (-not $cur) { return $null }
    for ($i = 0; $i -lt 5 -and $cur; $i++) {
        if (Test-GameRoot $cur) {
            return (Get-Item -LiteralPath $cur).FullName
        }
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { break }
        $cur = $parent
    }
    return $null
}

function Find-SteamLibraries {
    $libs = @()
    $steamPaths = @()
    foreach ($key in @(
        'HKCU:\Software\Valve\Steam',
        'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam',
        'HKLM:\SOFTWARE\Valve\Steam'
    )) {
        try {
            $props = Get-ItemProperty -Path $key -ErrorAction Stop
            if ($props.SteamPath) { $steamPaths += $props.SteamPath }
            if ($props.InstallPath) { $steamPaths += $props.InstallPath }
        } catch {}
    }
    foreach ($s in ($steamPaths | Select-Object -Unique)) {
        $s = $s -replace '/', '\'
        if (Test-Path -LiteralPath $s) { $libs += $s }
        $vdf = Join-Path $s 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            try {
                $text = [IO.File]::ReadAllText($vdf)
                foreach ($m in [regex]::Matches($text, '"path"\s+"([^"]+)"')) {
                    $p = $m.Groups[1].Value -replace '\\\\', '\' -replace '/', '\'
                    if (Test-Path -LiteralPath $p) { $libs += $p }
                }
            } catch {}
        }
    }
    return ($libs | Select-Object -Unique)
}

function Find-GameDir {
    foreach ($lib in (Find-SteamLibraries)) {
        $common = Join-Path $lib 'steamapps\common'
        $acf = Join-Path $lib 'steamapps\appmanifest_3797790.acf'
        if (Test-Path -LiteralPath $acf) {
            try {
                $text = [IO.File]::ReadAllText($acf)
                $m = [regex]::Match($text, '"installdir"\s+"([^"]+)"')
                if ($m.Success) {
                    $cand = Join-Path $common $m.Groups[1].Value
                    if (Test-GameRoot $cand) { return $cand }
                }
            } catch {}
        }
        foreach ($name in @('Abyssal Lapidary', 'AbyssalLapidary', '地渊珠宝匠')) {
            $cand = Join-Path $common $name
            if (Test-GameRoot $cand) { return $cand }
        }
    }
    return $null
}

function Get-GameRoot([string]$InitialPath) {
    $root = Resolve-GameRoot $InitialPath
    if ($root) { return $root }

    $root = Find-GameDir
    if ($root) { return $root }

    Write-Host ""
    Write-Host "未能自动找到《地渊珠宝匠》的安装位置。"
    Write-Host "请把游戏根目录（里面应有 GCMC 文件夹）或 Win64 文件夹拖进本窗口后回车："
    $manual = Read-Host "游戏目录"
    $root = Resolve-GameRoot $manual
    if (-not $root) {
        Stop-WithError "目录无效：其中找不到 GCMC\Binaries\Win64\GCMC-Win64-Shipping.exe。"
    }
    return $root
}

function Assert-GameNotRunning {
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'GCMC-Win64-Shipping*' })
    if ($procs.Count -gt 0) {
        Stop-WithError "游戏正在运行，请先完全退出游戏后再试。"
    }
}
