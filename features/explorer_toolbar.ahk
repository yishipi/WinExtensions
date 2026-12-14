#Requires AutoHotkey v2.0
; features/explorer_toolbar.ahk - 零注入 Explorer 贴附悬浮快捷条（挂在资源管理器标题栏右侧空白区）

global gToolbar := {
    cfg: "",
    gui: "",
    hwnd: 0,
    visible: false,
    targetHwnd: 0,
    lastX: -99999,
    lastY: -99999,
    timerRunning: false
}

RegisterExplorerToolbar(cfg) {
    global gToolbar
    gToolbar.cfg := cfg
    if !cfg.ExplorerToolbar.Enabled
        return

    ; 延迟创建（Lazy Init）：开机/未打开资源管理器时不创建 GUI 窗口，仅启动轻量同步定时器
    gToolbar.timerRunning := true
    SetTimer(_SyncToolbarPosition, 120)
}

_IsSystemDarkMode() {
    try {
        val := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme")
        return (val = 0)
    } catch {
        return false
    }
}

_CreateToolbarGui() {
    global gToolbar
    if (gToolbar.gui != "") {
        try gToolbar.gui.Destroy()
    }

    isDark := _IsSystemDarkMode()
    bgColor := isDark ? "202020" : "F3F3F3"
    txtColor := isDark ? "F0F0F0" : "1F1F1F"

    ; +E0x08000000 = WS_EX_NOACTIVATE：显示与点击时不抢夺资源管理器焦点
    g := Gui("+ToolWindow -Caption +AlwaysOnTop +E0x08000000", "WinExtToolbar")
    g.BackColor := bgColor
    g.SetFont("s9 c" txtColor, "Segoe UI")
    g.MarginX := 2
    g.MarginY := 2

    btnTerm := g.Add("Button", "x2 y2 w54 h24", "终端")
    btnTerm.OnEvent("Click", _OnToolbarTerminalClick)

    btnFilter := g.Add("Button", "x+3 yp w54 h24", "筛选")
    btnFilter.OnEvent("Click", _OnToolbarFilterClick)

    btnMenu := g.Add("Button", "x+3 yp w54 h24", "菜单 ▾")
    btnMenu.OnEvent("Click", _OnToolbarMenuClick)

    ; 深色模式下启用原生 DarkMode_Explorer 按钮主题，避免深底白按钮割裂
    if (isDark) {
        for btn in [btnTerm, btnFilter, btnMenu] {
            try DllCall("uxtheme\SetWindowTheme", "Ptr", btn.Hwnd, "WStr", "DarkMode_Explorer", "Ptr", 0)
        }
    }

    ; 仅测算窗口尺寸并保持隐藏（不可与 NoActivate 同传，否则 NoActivate 会覆盖 Hide 导致直接居中显示）
    g.Show("x-32000 y-32000 AutoSize Hide")
    try WinSetTransparent(242, g.Hwnd)

    gToolbar.gui := g
    gToolbar.hwnd := g.Hwnd
    gToolbar.visible := false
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

_HideToolbar() {
    global gToolbar
    if (gToolbar.hwnd && gToolbar.gui != "" && (gToolbar.visible || _IsHwndVisible(gToolbar.hwnd))) {
        try gToolbar.gui.Hide()
        gToolbar.visible := false
        gToolbar.lastX := -99999
        gToolbar.lastY := -99999
    }
}

; 获取窗口真实可见边框（自动消除 Win11 最大化与透明阴影边界偏移）
_GetVisibleWindowRect(hwnd) {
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

_GetWindowDpiScale(hwnd) {
    try {
        dpi := DllCall("user32\GetDpiForWindow", "Ptr", hwnd, "UInt")
        if (dpi > 0)
            return dpi / 96.0
    }
    return A_ScreenDPI / 96.0
}

_SyncToolbarPosition() {
    global gToolbar
    if (!gToolbar.cfg)
        return

    ; 安全模式暂停时自动隐藏快捷条
    if (A_IsSuspended) {
        _HideToolbar()
        return
    }

    fg := WinExist("A")
    if !fg {
        _HideToolbar()
        return
    }

    ; 仅在真实可见且未被 DWM Cloaked 的资源管理器处于前台时贴附显示
    if (!IsExplorerHwnd(fg) || !_IsWindowActuallyVisible(fg)) {
        _HideToolbar()
        return
    }

    try {
        if (WinGetMinMax(fg) = -1) {
            _HideToolbar()
            return
        }
        rect := _GetVisibleWindowRect(fg)
    } catch {
        _HideToolbar()
        return
    }

    scale := _GetWindowDpiScale(fg)
    ; 窗口过窄时隐藏，避免遮挡左侧标签页
    if (rect.width < Round(520 * scale)) {
        _HideToolbar()
        return
    }

    ; 首次命中有效前台资源管理器时才按需创建悬浮条 GUI
    if (!gToolbar.hwnd) {
        _CreateToolbarGui()
        if (!gToolbar.hwnd)
            return
    }

    barW := 0, barH := 0
    try WinGetPos(, , &barW, &barH, gToolbar.hwnd)
    if (barW <= 0)
        return

    offsetRight := gToolbar.cfg.ExplorerToolbar.OffsetRight
    offsetTop := gToolbar.cfg.ExplorerToolbar.OffsetTop

    targetX := rect.right - Round(offsetRight * scale) - barW
    targetY := rect.top + Round(offsetTop * scale)

    ; 防止越出窗口左边界
    if (targetX < rect.left + Round(180 * scale)) {
        _HideToolbar()
        return
    }

    gToolbar.targetHwnd := fg

    if (!gToolbar.visible || !_IsHwndVisible(gToolbar.hwnd)) {
        ; 使用 SetWindowPos 原子完成物理像素定位 + 置顶 + 无激活显示，彻底消除首帧居中闪烁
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

_OnToolbarMenuClick(*) {
    global gToolbar
    ctx := _CaptureToolbarExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "当前视图不支持快捷菜单")
        return
    }
    ShowExplorerActionMenu(gToolbar.cfg, ctx)
}
