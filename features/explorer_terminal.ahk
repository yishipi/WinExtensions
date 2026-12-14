#Requires AutoHotkey v2.0
; features/explorer_terminal.ahk - 资源管理器/桌面快捷打开管理员或普通终端

RegisterExplorerTerminal(cfg) {
    if !cfg.ExplorerTerminal.Enabled
        return

    HotIf(IsExplorerOrDesktopActive)
    if (cfg.ExplorerTerminal.AdminHotkey != "") {
        RegisterSafeHotkey(
            cfg.ExplorerTerminal.AdminHotkey,
            _OnOpenAdminTerminal.Bind(cfg),
            "管理员打开终端"
        )
    }
    if (cfg.ExplorerTerminal.NormalHotkey != "") {
        RegisterSafeHotkey(
            cfg.ExplorerTerminal.NormalHotkey,
            _OnOpenNormalTerminal.Bind(cfg),
            "普通权限打开终端"
        )
    }
    HotIf()
}

_OnOpenAdminTerminal(cfg, *) {
    TriggerOpenExplorerTerminal(cfg, true)
}

_OnOpenNormalTerminal(cfg, *) {
    TriggerOpenExplorerTerminal(cfg, false)
}

TriggerOpenExplorerTerminal(cfg, asAdmin := true) {
    ctx := CaptureExplorerContext()
    if (ctx.ok) {
        OpenTerminalAt(ctx.path, cfg, asAdmin)
        return
    }

    ; 遇到虚拟目录（此电脑/主文件夹/搜索结果等）优雅回退到用户主目录
    if (ctx.isVirtual) {
        fallbackDir := EnvGet("USERPROFILE")
        NotifyInfo("当前为虚拟目录，已改在用户主目录打开终端")
        OpenTerminalAt(fallbackDir, cfg, asAdmin)
        return
    }

    NotifyWarn(ctx.reason != "" ? ctx.reason : "无法获取当前资源管理器路径")
}
