#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon

; scripts/cli.ahk - 供 HKCU 资源管理器右键菜单、Windhawk 按钮或 setup.ps1 一次性调用，不干扰常驻主脚本
; 用法：
;   AutoHotkey64.exe scripts\cli.ahk --open-ps "%V\."
;   AutoHotkey64.exe scripts\cli.ahk --open-ps-user "%V\."
;   AutoHotkey64.exe scripts\cli.ahk --filter "%V\."
;   AutoHotkey64.exe scripts\cli.ahk --quit

#Include "..\lib\logger.ahk"
#Include "..\lib\config.ahk"
#Include "..\lib\explorer.ahk"
#Include "..\lib\terminal.ahk"
#Include "..\features\explorer_filter.ahk"

; 使用系统原生 SplitPath 取父目录，不依赖目录大小写
SplitPath(A_ScriptDir, , &rootDir)
cfg := LoadConfig(rootDir)
InitLogger(cfg)

if (A_Args.Length < 1) {
    ExitApp(1)
}

action := StrLower(Trim(A_Args[1]))

if (action = "--quit") {
    ; 向常驻主脚本隐藏窗口发送 WM_CLOSE 实现优雅退出并清理托盘图标
    DetectHiddenWindows(true)
    targetTitle := RTrim(rootDir, "\") "\WinExtensions.ahk ahk_class AutoHotkey"
    if (hwnd := WinExist(targetTitle)) {
        try WinClose(hwnd)
    }
    ExitApp(0)
}

if (A_Args.Length < 2) {
    ExitApp(1)
}

targetPath := NormalizeFolderPath(A_Args[2])

if (action = "--open-ps") {
    OpenTerminalAt(targetPath, cfg, true)
    ExitApp(0)
} else if (action = "--open-ps-user") {
    OpenTerminalAt(targetPath, cfg, false)
    ExitApp(0)
} else if (action = "--filter") {
    if (targetPath = "" || !DirExist(targetPath)) {
        NotifyWarn("目录不存在，无法筛选：" targetPath)
        ExitApp(1)
    }
    _BindFilterGuiHotkeysOnce()
    ctx := {
        ok: true,
        hwnd: 0,
        activeTab: 0,
        isDesktop: false,
        isVirtual: false,
        path: targetPath,
        reason: ""
    }
    ShowQuickFilterPopup(cfg, ctx)
    if (gFilterState.hwnd) {
        WinWaitClose("ahk_id " gFilterState.hwnd)
    }
    ExitApp(0)
}

ExitApp(0)
