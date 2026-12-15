#Requires AutoHotkey v2.0
; features/explorer_toolbar.ahk - 零注入 Explorer 贴附悬浮快捷条（PerMonitorV2 物理坐标 + WinEventHook 实时跟随）

global gToolbar := {
    cfg: "",
    gui: "",
    hwnd: 0,
    visible: false,
    targetHwnd: 0,
    lastX: -99999,
    lastY: -99999,
    createdDpi: 0,
    dragging: false,
    hookSys: 0,
    hookLoc: 0,
    cbSys: 0,
    cbLoc: 0
}

RegisterExplorerToolbar(cfg) {
    global gToolbar
    gToolbar.cfg := cfg

    ; 注册独立“复制当前路径”上下文热键（仅 Explorer / 桌面生效，不依赖悬浮条开关）
    if (cfg.ExplorerToolbar.CopyPathHotkey != "") {
        HotIf(IsExplorerOrDesktopActive)
        RegisterSafeHotkey(
            cfg.ExplorerToolbar.CopyPathHotkey,
            _OnCopyPathHotkey,
            "复制当前目录路径"
        )
        HotIf()
    }

    if !cfg.ExplorerToolbar.Enabled
        return

    ; 延迟创建（Lazy Init）：启动时不创建 GUI，仅注册轻量 WinEventHook 与低频兜底巡检
    _InstallToolbarWinEventHooks()
    OnExit(_CleanupToolbarHooks)
    SetTimer(_SyncToolbarPosition, 400)
}

_OnCopyPathHotkey(*) {
    ctx := CaptureExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "无法获取当前目录路径")
        return
    }
    CopyFolderPathToClipboard(ctx.path, false)
}

_InstallToolbarWinEventHooks() {
    global gToolbar
    ; WINEVENT_OUTOFCONTEXT(0x0000) | WINEVENT_SKIPOWNPROCESS(0x0002)
    flags := 0x0002

    ; Hook 1: 前台切换(0x0003) / 拖放开始(0x000A) / 拖放结束(0x000B) / 最小化(0x0016-0x0017)
    gToolbar.cbSys := CallbackCreate(_OnToolbarSysEvent, "Fast", 7)
    gToolbar.hookSys := DllCall(
        "user32\SetWinEventHook",
        "UInt", 0x0003, "UInt", 0x0017,
        "Ptr", 0, "Ptr", gToolbar.cbSys,
        "UInt", 0, "UInt", 0, "UInt", flags,
        "Ptr"
    )

    ; Hook 2: 窗口销毁(0x8001) 与 窗口位置变化(0x800B) —— 拖动/缩放每帧实时跟随
    gToolbar.cbLoc := CallbackCreate(_OnToolbarLocEvent, "Fast", 7)
    gToolbar.hookLoc := DllCall(
        "user32\SetWinEventHook",
        "UInt", 0x8001, "UInt", 0x800B,
        "Ptr", 0, "Ptr", gToolbar.cbLoc,
        "UInt", 0, "UInt", 0, "UInt", flags,
        "Ptr"
    )
}

_CleanupToolbarHooks(*) {
    global gToolbar
    if (gToolbar.hookSys) {
        try DllCall("user32\UnhookWinEvent", "Ptr", gToolbar.hookSys)
        gToolbar.hookSys := 0
    }
    if (gToolbar.hookLoc) {
        try DllCall("user32\UnhookWinEvent", "Ptr", gToolbar.hookLoc)
        gToolbar.hookLoc := 0
    }
    if (gToolbar.cbSys) {
        try CallbackFree(gToolbar.cbSys)
        gToolbar.cbSys := 0
    }
    if (gToolbar.cbLoc) {
        try CallbackFree(gToolbar.cbLoc)
        gToolbar.cbLoc := 0
    }
}

_TriggerSyncNow() {
    _SyncToolbarPosition()
}

_OnToolbarSysEvent(hHook, event, hwnd, idObject, idChild, threadId, time) {
    global gToolbar
    ; 仅关注前台切换、拖放起止、最小化/恢复
    if (event = 0x000A) { ; EVENT_SYSTEM_MOVESIZESTART
        if (hwnd && IsExplorerHwnd(hwnd)) {
            gToolbar.dragging := true
            if (hwnd != gToolbar.targetHwnd)
                SetTimer(_TriggerSyncNow, -1)
        }
        return
    }
    if (event = 0x000B) { ; EVENT_SYSTEM_MOVESIZEEND
        if (gToolbar.dragging || (hwnd && hwnd = gToolbar.targetHwnd)) {
            gToolbar.dragging := false
            SetTimer(_TriggerSyncNow, -1)
        }
        return
    }
    if (event = 0x0003 || event = 0x0016 || event = 0x0017) {
        SetTimer(_TriggerSyncNow, -1)
    }
}

_OnToolbarLocEvent(hHook, event, hwnd, idObject, idChild, threadId, time) {
    global gToolbar
    ; 严格过滤非顶层窗口事件（OBJID_WINDOW = 0, CHILDID_SELF = 0），忽略鼠标光标和子控件噪声
    if (idObject != 0 || idChild != 0 || !hwnd)
        return

    if (event = 0x800B) { ; EVENT_OBJECT_LOCATIONCHANGE
        if (gToolbar.visible && gToolbar.hwnd && hwnd = gToolbar.targetHwnd) {
            _FastRepositionToolbar(hwnd)
        }
        return
    }

    if (event = 0x8001) { ; EVENT_OBJECT_DESTROY
        if (hwnd = gToolbar.targetHwnd) {
            SetTimer(_TriggerSyncNow, -1)
        }
    }
}

_IsSystemDarkMode() {
    try {
        val := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme")
        return (val = 0)
    } catch {
        return false
    }
}

_GetWindowDpi(hwnd) {
    try {
        dpi := DllCall("user32\GetDpiForWindow", "Ptr", hwnd, "UInt")
        if (dpi > 0)
            return dpi
    }
    return A_ScreenDPI
}

; 使用 Per-Monitor V2 (-4) 线程 DPI 上下文创建悬浮条，确保双屏不同缩放（如 125% + 100%）下使用统一物理像素坐标
_CreateToolbarGui(targetDpi) {
    global gToolbar
    if (gToolbar.gui != "") {
        try gToolbar.gui.Destroy()
        gToolbar.gui := ""
        gToolbar.hwnd := 0
        gToolbar.visible := false
    }

    scale := targetDpi / 96.0
    isDark := _IsSystemDarkMode()
    bgColor := isDark ? "202020" : "F3F3F3"
    txtColor := isDark ? "F0F0F0" : "1F1F1F"

    pad := Max(2, Round(2 * scale))
    gap := Max(2, Round(3 * scale))
    btnW := Round(54 * scale)
    copyBtnW := Round(68 * scale)
    btnH := Round(24 * scale)
    ; AHK SetFont 按 A_ScreenDPI 计算像素字号，按 targetDpi / A_ScreenDPI 折算确保双屏字号比例一致
    fontPt := Max(6.5, Round(9 * targetDpi / A_ScreenDPI, 1))

    prevDpiCtx := DllCall("user32\SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
    try {
        ; -DPIScale 配合显式物理像素尺寸，避免多屏混合缩放下被系统二次缩放
        ; +E0x08000000 = WS_EX_NOACTIVATE：显示与点击时不抢夺资源管理器焦点
        g := Gui("+ToolWindow -Caption +AlwaysOnTop -DPIScale +E0x08000000", "WinExtToolbar")
        g.BackColor := bgColor
        g.SetFont("s" fontPt " c" txtColor, "Segoe UI")
        g.MarginX := pad
        g.MarginY := pad

        btnTerm := g.Add("Button", Format("x{1} y{1} w{2} h{3}", pad, btnW, btnH), "终端")
        btnTerm.OnEvent("Click", _OnToolbarTerminalClick)

        btnFilter := g.Add("Button", Format("x+{1} yp w{2} h{3}", gap, btnW, btnH), "筛选")
        btnFilter.OnEvent("Click", _OnToolbarFilterClick)

        btnCopyPath := g.Add("Button", Format("x+{1} yp w{2} h{3}", gap, copyBtnW, btnH), "复制路径")
        btnCopyPath.OnEvent("Click", _OnToolbarCopyPathClick)

        btnMenu := g.Add("Button", Format("x+{1} yp w{2} h{3}", gap, btnW, btnH), "菜单 ▾")
        btnMenu.OnEvent("Click", _OnToolbarMenuClick)

        if (isDark) {
            for btn in [btnTerm, btnFilter, btnCopyPath, btnMenu] {
                try DllCall("uxtheme\SetWindowTheme", "Ptr", btn.Hwnd, "WStr", "DarkMode_Explorer", "Ptr", 0)
            }
        }

        ; 仅测算窗口物理尺寸并保持隐藏（严禁与 NoActivate 同传）
        g.Show("x-32000 y-32000 AutoSize Hide")
        try WinSetTransparent(242, g.Hwnd)

        gToolbar.gui := g
        gToolbar.hwnd := g.Hwnd
        gToolbar.visible := false
        gToolbar.createdDpi := targetDpi
        gToolbar.lastX := -99999
        gToolbar.lastY := -99999
    } finally {
        if (prevDpiCtx)
            DllCall("user32\SetThreadDpiAwarenessContext", "Ptr", prevDpiCtx, "Ptr")
    }
}

_IsHwndVisible(hwnd) {
    if !hwnd
        return false
    return DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int") != 0
}

; 检查窗口是否真实可见且未被 DWM 隐藏（排除 Win11 预加载或非当前虚拟桌面上的 Cloaked 窗口）
_IsWindowActuallyVisible(hwnd) {
    if !_IsHwndVisible(hwnd)
        return false
    cloaked := 0
    ; DWMWA_CLOAKED = 14
    hr := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4, "Int")
    if (hr = 0 && cloaked != 0)
        return false
    return true
}

_HideToolbar(clearDragging := false) {
    global gToolbar
    if (clearDragging)
        gToolbar.dragging := false
    if (gToolbar.hwnd && gToolbar.gui != "" && (gToolbar.visible || _IsHwndVisible(gToolbar.hwnd))) {
        try gToolbar.gui.Hide()
        gToolbar.visible := false
        gToolbar.lastX := -99999
        gToolbar.lastY := -99999
    }
}

; 在 Per-Monitor V2 上下文中读取真实物理可见边框（消除最大化边界与跨屏 DPI 虚拟化偏移）
_GetVisibleWindowRectPhysical(hwnd) {
    rect := Buffer(16, 0)
    ; DWMWA_EXTENDED_FRAME_BOUNDS = 9
    hr := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rect, "UInt", 16, "Int")
    if (hr = 0) {
        l := NumGet(rect, 0, "Int")
        t := NumGet(rect, 4, "Int")
        r := NumGet(rect, 8, "Int")
        b := NumGet(rect, 12, "Int")
        return { left: l, top: t, right: r, bottom: b, width: r - l, height: b - t }
    }
    WinGetPos(&x, &y, &w, &h, hwnd)
    return { left: x, top: y, right: x + w, bottom: y + h, width: w, height: h }
}

; 拖动过程中的超轻量帧级重定位（无 COM、无冗余检查，在 PerMonitorV2 物理像素坐标下原子移动）
_FastRepositionToolbar(fg) {
    global gToolbar
    if (!gToolbar.hwnd || !gToolbar.cfg)
        return

    prevDpiCtx := DllCall("user32\SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
    try {
        rect := _GetVisibleWindowRectPhysical(fg)
        scale := _GetWindowDpi(fg) / 96.0
        if (rect.width < Round(520 * scale)) {
            _HideToolbar()
            return
        }

        barW := 0, barH := 0
        WinGetPos(, , &barW, &barH, gToolbar.hwnd)
        if (barW <= 0)
            return

        targetX := rect.right - Round(gToolbar.cfg.ExplorerToolbar.OffsetRight * scale) - barW
        targetY := rect.top + Round(gToolbar.cfg.ExplorerToolbar.OffsetTop * scale)
        if (targetX < rect.left + Round(180 * scale)) {
            _HideToolbar()
            return
        }

        if (Abs(targetX - gToolbar.lastX) >= 1 || Abs(targetY - gToolbar.lastY) >= 1) {
            ; SWP_NOSIZE(0x0001) | SWP_NOZORDER(0x0004) | SWP_NOACTIVATE(0x0010)
            DllCall("user32\SetWindowPos", "Ptr", gToolbar.hwnd, "Ptr", 0,
                "Int", targetX, "Int", targetY, "Int", 0, "Int", 0, "UInt", 0x0001 | 0x0004 | 0x0010)
            gToolbar.lastX := targetX
            gToolbar.lastY := targetY
        }
    } catch {
        ; 拖动过程中若窗口刚好销毁，交由下一次全量同步处理
    } finally {
        if (prevDpiCtx)
            DllCall("user32\SetThreadDpiAwarenessContext", "Ptr", prevDpiCtx, "Ptr")
    }
}

_SyncToolbarPosition() {
    global gToolbar
    if (!gToolbar.cfg)
        return

    ; 安全模式暂停时自动隐藏快捷条
    if (A_IsSuspended) {
        _HideToolbar(true)
        return
    }

    fg := WinExist("A")
    if !fg {
        _HideToolbar(true)
        return
    }

    ; 仅在真实可见且未被 DWM Cloaked 的资源管理器处于前台时贴附显示
    if (!IsExplorerHwnd(fg) || !_IsWindowActuallyVisible(fg)) {
        _HideToolbar(true)
        return
    }

    prevDpiCtx := DllCall("user32\SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
    try {
        if (WinGetMinMax(fg) = -1) {
            _HideToolbar()
            return
        }
        rect := _GetVisibleWindowRectPhysical(fg)
        curDpi := _GetWindowDpi(fg)
        scale := curDpi / 96.0

        ; 窗口过窄时隐藏，避免遮挡左侧标签页
        if (rect.width < Round(520 * scale)) {
            _HideToolbar()
            return
        }

        ; 首次命中有效前台资源管理器，或非拖动状态下跨屏 DPI 变化时按目标屏 DPI 重建尺寸
        if (!gToolbar.hwnd || (!gToolbar.dragging && gToolbar.createdDpi != curDpi)) {
            _CreateToolbarGui(curDpi)
            if (!gToolbar.hwnd)
                return
        }

        barW := 0, barH := 0
        WinGetPos(, , &barW, &barH, gToolbar.hwnd)
        if (barW <= 0)
            return

        targetX := rect.right - Round(gToolbar.cfg.ExplorerToolbar.OffsetRight * scale) - barW
        targetY := rect.top + Round(gToolbar.cfg.ExplorerToolbar.OffsetTop * scale)

        ; 防止越出窗口左边界
        if (targetX < rect.left + Round(180 * scale)) {
            _HideToolbar()
            return
        }

        gToolbar.targetHwnd := fg

        if (!gToolbar.visible || !_IsHwndVisible(gToolbar.hwnd)) {
            ; 原子完成物理像素定位 + 置顶 + 无激活显示，彻底消除首帧闪烁
            ; HWND_TOPMOST(-1), SWP_NOSIZE(0x0001) | SWP_NOACTIVATE(0x0010) | SWP_SHOWWINDOW(0x0040)
            DllCall("user32\SetWindowPos", "Ptr", gToolbar.hwnd, "Ptr", -1,
                "Int", targetX, "Int", targetY, "Int", 0, "Int", 0, "UInt", 0x0001 | 0x0010 | 0x0040)
            gToolbar.visible := true
            gToolbar.lastX := targetX
            gToolbar.lastY := targetY
        } else if (Abs(targetX - gToolbar.lastX) >= 1 || Abs(targetY - gToolbar.lastY) >= 1) {
            DllCall("user32\SetWindowPos", "Ptr", gToolbar.hwnd, "Ptr", -1,
                "Int", targetX, "Int", targetY, "Int", 0, "Int", 0, "UInt", 0x0001 | 0x0010)
            gToolbar.lastX := targetX
            gToolbar.lastY := targetY
        }
    } catch {
        _HideToolbar()
    } finally {
        if (prevDpiCtx)
            DllCall("user32\SetThreadDpiAwarenessContext", "Ptr", prevDpiCtx, "Ptr")
    }
}

_CaptureToolbarExplorerContext() {
    global gToolbar
    if (gToolbar.targetHwnd && WinExist("ahk_id " gToolbar.targetHwnd)) {
        return CaptureExplorerContextForHwnd(gToolbar.targetHwnd)
    }
    return CaptureExplorerContext()
}

_OnToolbarTerminalClick(*) {
    global gToolbar
    ctx := _CaptureToolbarExplorerContext()
    ; 按住 Shift 点击“终端”时以普通权限打开，默认管理员打开
    asAdmin := !GetKeyState("Shift", "P")
    if (ctx.ok) {
        OpenTerminalAt(ctx.path, gToolbar.cfg, asAdmin)
    } else if (ctx.isVirtual) {
        NotifyInfo("当前为虚拟目录，已改在用户主目录打开终端")
        OpenTerminalAt(EnvGet("USERPROFILE"), gToolbar.cfg, asAdmin)
    } else {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "无法获取当前资源管理器路径")
    }
}

_OnToolbarFilterClick(*) {
    global gToolbar
    ctx := _CaptureToolbarExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "当前目录不支持快速筛选")
        return
    }
    ShowQuickFilterPopup(gToolbar.cfg, ctx)
}

_OnToolbarCopyPathClick(*) {
    ctx := _CaptureToolbarExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "当前视图没有可复制的物理路径")
        return
    }
    ; 默认复制 Windows 反斜杠路径；按住 Shift 点击复制正斜杠 / 路径
    CopyFolderPathToClipboard(ctx.path, GetKeyState("Shift", "P"))
}

_OnToolbarMenuClick(*) {
    global gToolbar
    ctx := _CaptureToolbarExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "当前视图不支持快捷菜单")
        return
    }
    ShowExplorerActionMenu(gToolbar.cfg, ctx)
}
