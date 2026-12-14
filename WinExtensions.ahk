#Requires AutoHotkey v2.0
#SingleInstance Force
SendMode("Input")

; WinExtensions - 个人 Windows 资源管理器轻量效率扩展主入口

#Include "lib\logger.ahk"
#Include "lib\config.ahk"
#Include "lib\explorer.ahk"
#Include "lib\terminal.ahk"
#Include "features\explorer_terminal.ahk"
#Include "features\explorer_filter.ahk"
#Include "features\explorer_toolbar.ahk"

; 1. 安装全局异常捕获，确保后台运行不静默消失
InstallGlobalErrorHandler()

; 2. 加载 UTF-8 个人配置（锚定脚本所在目录，免疫自启工作目录差异）
global gCfg := LoadConfig(A_ScriptDir)
InitLogger(gCfg)

; 3. 装配系统托盘菜单（Explorer 重启时由 AHK 引擎自动重建托盘图标）
SetupTrayMenu(gCfg)

; 4. 注册全局安全模式热键（"S" 选项使其在暂停状态下仍可一键恢复）
HotIf()
if (gCfg.General.SafeModeHotkey != "") {
    RegisterSafeHotkey(
        gCfg.General.SafeModeHotkey,
        (*) => ToggleSafeMode(),
        "安全模式暂停开关",
        "S"
    )
}

; 5. 按配置装配各功能模块（新增功能只需在此追加一行注册调用）
RegisterExplorerTerminal(gCfg)
RegisterExplorerFilter(gCfg)
RegisterExplorerToolbar(gCfg)

return

; ============================================================================
; 托盘菜单与安全模式控制
; ============================================================================
SetupTrayMenu(cfg) {
    A_IconTip := "WinExtensions（运行中）"
    A_TrayMenu.Delete()
    A_TrayMenu.Add("编辑配置 (config.ini)", _TrayEditConfig.Bind(cfg))
    A_TrayMenu.Add("重新加载配置", (*) => Reload())
    A_TrayMenu.Add("暂停全部快捷键 (安全模式)", (*) => ToggleSafeMode())
    A_TrayMenu.Add()
    A_TrayMenu.Add("查看错误日志", _TrayOpenLog)
    A_TrayMenu.Add("打开脚本目录", (*) => Run('explorer.exe "' A_ScriptDir '"'))
    A_TrayMenu.Add()
    A_TrayMenu.Add("退出", (*) => ExitApp(0))
}

ToggleSafeMode() {
    Suspend(-1)
    if (A_IsSuspended) {
        A_TrayMenu.Check("暂停全部快捷键 (安全模式)")
        A_IconTip := "WinExtensions（已暂停）"
        NotifyInfo("已暂停全部业务快捷键（安全模式）")
    } else {
        A_TrayMenu.Uncheck("暂停全部快捷键 (安全模式)")
        A_IconTip := "WinExtensions（运行中）"
        NotifyInfo("已恢复全部业务快捷键")
    }
}

_TrayEditConfig(cfg, *) {
    try Run('"' cfg.ConfigPath '"')
    catch {
        Run('notepad.exe "' cfg.ConfigPath '"')
    }
}

_TrayOpenLog(*) {
    logPath := GetLogFilePath()
    if !FileExist(logPath) {
        NotifyInfo("当前暂无错误日志（运行良好）")
        return
    }
    try Run('"' logPath '"')
    catch {
        Run('notepad.exe "' logPath '"')
    }
}
