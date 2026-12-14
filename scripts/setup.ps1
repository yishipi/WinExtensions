<#
.SYNOPSIS
    WinExtensions (AutoHotkey v2) 一键环境管理脚本。
.EXAMPLE
    .\scripts\setup.ps1 -Action status
    .\scripts\setup.ps1 -Action install-ahk
    .\scripts\setup.ps1 -Action start
    .\scripts\setup.ps1 -Action enable-autostart
    .\scripts\setup.ps1 -Action install-context-menu
#>
[CmdletBinding()]
param(
    [ValidateSet(
        'status',
        'install-ahk',
        'start',
        'stop',
        'restart',
        'enable-autostart',
        'disable-autostart',
        'install-context-menu',
        'uninstall-context-menu'
    )]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$MainScript = Join-Path $RootDir 'WinExtensions.ahk'
$CliScript = Join-Path $RootDir 'scripts\cli.ahk'
$RunRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$RunRegName = 'WinExtensions'
$CtxBgKey = 'HKCU:\Software\Classes\Directory\Background\shell\WinExtAdminTerminal'
$CtxDirKey = 'HKCU:\Software\Classes\Directory\shell\WinExtAdminTerminal'
$CtxFilterBgKey = 'HKCU:\Software\Classes\Directory\Background\shell\WinExtQuickFilter'
$CtxFilterDirKey = 'HKCU:\Software\Classes\Directory\shell\WinExtQuickFilter'

function Find-AhkV2Exe {
    $candidates = @(
        'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe'),
        'C:\Program Files\AutoHotkey\AutoHotkey64.exe'
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) {
            return $c
        }
    }
    $cmd = Get-Command 'AutoHotkey64.exe' -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }
    return $null
}

function Get-RunningWinExtProcesses {
    Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $_.CommandLine -and
            ($_.CommandLine.IndexOf($MainScript, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
        }
}

function Stop-WinExt {
    $procs = @(Get-RunningWinExtProcesses)
    if ($procs.Count -eq 0) {
        Write-Host '[INFO] WinExtensions 当前未运行。' -ForegroundColor Yellow
        return
    }
    # 优先通过 cli.ahk --quit 向隐藏主窗发送 WM_CLOSE，优雅退出并清除托盘图标
    $ahk = Find-AhkV2Exe
    if ($ahk -and (Test-Path $CliScript)) {
        try {
            Start-Process -FilePath $ahk -ArgumentList "`"$CliScript`" --quit" -Wait -WindowStyle Hidden
        } catch {}
    }
    foreach ($p in $procs) {
        $procObj = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
        if ($procObj -and -not $procObj.WaitForExit(800)) {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Host "[OK] 已停止 $($procs.Count) 个 WinExtensions 实例。" -ForegroundColor Green
}

function Start-WinExt {
    $ahk = Find-AhkV2Exe
    if (-not $ahk) {
        Write-Host '[ERROR] 未检测到 AutoHotkey v2，请先运行: .\scripts\setup.ps1 -Action install-ahk' -ForegroundColor Red
        exit 1
    }
    Start-Process -FilePath $ahk -ArgumentList "`"$MainScript`"" -WorkingDirectory $RootDir
    Write-Host "[OK] 已启动 WinExtensions：$MainScript" -ForegroundColor Green
}

switch ($Action) {
    'status' {
        $ahk = Find-AhkV2Exe
        $running = @(Get-RunningWinExtProcesses)
        $autoStart = (Get-ItemProperty -Path $RunRegPath -Name $RunRegName -ErrorAction SilentlyContinue).$RunRegName
        $ctxInstalled = (Test-Path $CtxBgKey) -and (Test-Path $CtxFilterBgKey)

        Write-Host '=== WinExtensions 状态 ===' -ForegroundColor Cyan
        Write-Host ("项目目录     : {0}" -f $RootDir)
        Write-Host ("AutoHotkey v2: {0}" -f $(if ($ahk) { $ahk } else { '未安装（运行 -Action install-ahk 安装）' }))
        Write-Host ("运行状态     : {0}" -f $(if ($running.Count -gt 0) { "运行中 (PID: $(($running.ProcessId) -join ', '))" } else { '未运行' }))
        Write-Host ("开机自启     : {0}" -f $(if ($autoStart) { '已开启 (HKCU Run)' } else { '未开启' }))
        Write-Host ("右键菜单     : {0}" -f $(if ($ctxInstalled) { '已安装 (HKCU)' } else { '未安装' }))
    }

    'install-ahk' {
        $existing = Find-AhkV2Exe
        if ($existing) {
            Write-Host "[OK] 已安装 AutoHotkey v2：$existing" -ForegroundColor Green
            break
        }
        $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
        $wingetOk = $false
        if ($winget) {
            Write-Host '[INFO] 正在尝试通过 winget 安装 AutoHotkey v2...' -ForegroundColor Cyan
            & $winget.Source install -e --id AutoHotkey.AutoHotkey --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -eq 0 -and (Find-AhkV2Exe)) {
                $wingetOk = $true
            } else {
                Write-Host "[WARN] winget 安装失败（退出码 $LASTEXITCODE），切换为官方安装包直连下载..." -ForegroundColor Yellow
            }
        }
        if (-not $wingetOk) {
            $url = 'https://github.com/AutoHotkey/AutoHotkey/releases/download/v2.0.34/AutoHotkey_2.0.34_setup.exe'
            $expectedSha256 = '80FEF4ECEE94F04942445292C4D44089FD0A02810D7E33158B893027CDAFD31A'
            $tmpExe = Join-Path $env:TEMP ('AutoHotkey_2.0.34_setup_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.exe')
            Write-Host "[INFO] 正在下载官方安装包：$url" -ForegroundColor Cyan
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $url -OutFile $tmpExe -UseBasicParsing
            if (-not (Test-Path $tmpExe)) {
                Write-Host '[ERROR] 安装包下载失败。' -ForegroundColor Red
                exit 1
            }
            $actualSha256 = (Get-FileHash -Path $tmpExe -Algorithm SHA256).Hash
            if ($actualSha256 -ne $expectedSha256) {
                Remove-Item -Path $tmpExe -Force -ErrorAction SilentlyContinue
                Write-Host "[ERROR] 安装包 SHA-256 校验不匹配！预期：$expectedSha256 实际：$actualSha256" -ForegroundColor Red
                exit 1
            }
            Write-Host "[OK] SHA-256 完整性校验通过：$actualSha256" -ForegroundColor Green
            $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
            $installArgs = if ($isAdmin) { '/silent' } else { "/silent /installto `"$env:LOCALAPPDATA\Programs\AutoHotkey`"" }
            Write-Host "[INFO] 正在静默安装 AutoHotkey v2 ($installArgs)..." -ForegroundColor Cyan
            $proc = Start-Process -FilePath $tmpExe -ArgumentList $installArgs -Wait -PassThru
            Remove-Item -Path $tmpExe -Force -ErrorAction SilentlyContinue
            if ($proc.ExitCode -ne 0) {
                Write-Host "[ERROR] 安装程序退出码：$($proc.ExitCode)" -ForegroundColor Red
                exit $proc.ExitCode
            }
        }
        $installed = Find-AhkV2Exe
        if (-not $installed) {
            Write-Host '[ERROR] 安装后未检测到 AutoHotkey64.exe，请手动检查安装目录。' -ForegroundColor Red
            exit 1
        }
        Write-Host "[OK] AutoHotkey v2 安装完成：$installed" -ForegroundColor Green
    }

    'start' {
        Start-WinExt
    }

    'stop' {
        Stop-WinExt
    }

    'restart' {
        # WinExtensions.ahk 启用了 #SingleInstance Force，直接启动即可优雅替换旧实例且不留幽灵图标
        Start-WinExt
    }

    'enable-autostart' {
        $ahk = Find-AhkV2Exe
        if (-not $ahk) {
            Write-Host '[ERROR] 未检测到 AutoHotkey v2，请先安装。' -ForegroundColor Red
            exit 1
        }
        $cmdLine = "`"$ahk`" `"$MainScript`""
        Set-ItemProperty -Path $RunRegPath -Name $RunRegName -Value $cmdLine
        Write-Host "[OK] 已开启登录自动启动（HKCU Run）：$cmdLine" -ForegroundColor Green
    }

    'disable-autostart' {
        Remove-ItemProperty -Path $RunRegPath -Name $RunRegName -ErrorAction SilentlyContinue
        Write-Host '[OK] 已关闭登录自动启动。' -ForegroundColor Green
    }

    'install-context-menu' {
        $ahk = Find-AhkV2Exe
        if (-not $ahk) {
            Write-Host '[ERROR] 未检测到 AutoHotkey v2，请先安装。' -ForegroundColor Red
            exit 1
        }
        # 使用 "%V\." 彻底规避磁盘根目录 E:\ 尾斜杠转义双引号坑
        $termCmd = "`"$ahk`" `"$CliScript`" --open-ps `"%V\.`""
        $filterCmd = "`"$ahk`" `"$CliScript`" --filter `"%V\.`""
        $wtExe = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\wt.exe'
        $termIcon = if (Test-Path $wtExe) { $wtExe } else { 'powershell.exe' }

        foreach ($key in @($CtxBgKey, $CtxDirKey)) {
            $cmdKey = Join-Path $key 'command'
            New-Item -Path $cmdKey -Force | Out-Null
            Set-ItemProperty -Path $key -Name '(Default)' -Value '管理员打开终端 (WinExt)'
            Set-ItemProperty -Path $key -Name 'Icon' -Value $termIcon
            Set-ItemProperty -Path $cmdKey -Name '(Default)' -Value $termCmd
        }

        foreach ($key in @($CtxFilterBgKey, $CtxFilterDirKey)) {
            $cmdKey = Join-Path $key 'command'
            New-Item -Path $cmdKey -Force | Out-Null
            Set-ItemProperty -Path $key -Name '(Default)' -Value '快速筛选此文件夹 (WinExt)'
            Set-ItemProperty -Path $key -Name 'Icon' -Value 'shell32.dll,-23'
            Set-ItemProperty -Path $cmdKey -Name '(Default)' -Value $filterCmd
        }
        Write-Host '[OK] 已安装用户级右键菜单：管理员打开终端 + 快速筛选此文件夹（Shift + 右键 或 显示更多选项 可见）。' -ForegroundColor Green
    }

    'uninstall-context-menu' {
        foreach ($key in @($CtxBgKey, $CtxDirKey, $CtxFilterBgKey, $CtxFilterDirKey)) {
            if (Test-Path $key) {
                Remove-Item -Path $key -Recurse -Force
            }
        }
        Write-Host '[OK] 已卸载用户级右键菜单。' -ForegroundColor Green
    }
}
