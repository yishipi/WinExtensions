#Requires AutoHotkey v2.0
; lib/explorer.ahk - 资源管理器与桌面上下文底座（Win11 多标签精准匹配 + 原地批量选中）

global SID_STopLevelBrowser := "{4C96BE40-915C-11CF-99D3-00AA004AE837}"
global IID_IShellBrowser    := "{000214E2-0000-0000-C000-000000000046}"

IsExplorerHwnd(hwnd) {
    if !hwnd
        return false
    try {
        cls := WinGetClass(hwnd)
        return (cls = "CabinetWClass" || cls = "ExploreWClass")
    } catch {
        return false
    }
}

IsDesktopHwnd(hwnd) {
    if !hwnd
        return false
    try {
        cls := WinGetClass(hwnd)
        if (cls = "Progman")
            return true
        if (cls = "WorkerW") {
            ; 仅包含 SHELLDLL_DefView 子窗口的 WorkerW 才是真正的桌面
            return ControlGetHwnd("SHELLDLL_DefView1", hwnd) != 0
        }
    } catch {
        return false
    }
    return false
}

IsExplorerOrDesktopHwnd(hwnd) {
    return IsExplorerHwnd(hwnd) || IsDesktopHwnd(hwnd)
}

; HotIf 回调：仅在资源管理器或桌面处于前台时返回 true
IsExplorerOrDesktopActive(*) {
    return IsExplorerOrDesktopHwnd(WinExist("A"))
}

; 规范化路径（兼容注册表 "%V\." 与根目录 E:\）
NormalizeFolderPath(rawPath) {
    p := Trim(rawPath)
    if (StrLen(p) >= 2 && SubStr(p, 1, 1) = '"' && SubStr(p, -1) = '"')
        p := SubStr(p, 2, StrLen(p) - 2)
    p := StrReplace(p, "/", "\")

    ; 处理从注册表 "%V\." 传入的尾部 \. 标记
    while (StrLen(p) >= 2 && SubStr(p, -2) = "\.") {
        p := SubStr(p, 1, StrLen(p) - 1)
    }

    ; 处理磁盘根目录（如 E: 或 E:\）
    if RegExMatch(p, "^[A-Za-z]:\\*$")
        return SubStr(p, 1, 2) "\"

    return RTrim(p, "\")
}

; 立刻快照当前前台资源管理器/桌面上下文（必须在弹出菜单或 GUI 之前调用，防止焦点丢失）
CaptureExplorerContext() {
    return CaptureExplorerContextForHwnd(WinExist("A"))
}

; 按指定窗口句柄快照资源管理器/桌面上下文（供悬浮快捷条点击时精准锁定目标窗口）
CaptureExplorerContextForHwnd(hwnd) {
    if !hwnd {
        return { ok: false, hwnd: 0, activeTab: 0, isDesktop: false, isVirtual: false, path: "", reason: "未检测到前台窗口" }
    }

    if IsDesktopHwnd(hwnd) {
        return {
            ok: true,
            hwnd: hwnd,
            activeTab: 0,
            isDesktop: true,
            isVirtual: false,
            path: NormalizeFolderPath(A_Desktop),
            reason: ""
        }
    }

    if !IsExplorerHwnd(hwnd) {
        return { ok: false, hwnd: hwnd, activeTab: 0, isDesktop: false, isVirtual: false, path: "", reason: "当前窗口不是资源管理器" }
    }

    activeTab := 0
    try activeTab := ControlGetHwnd("ShellTabWindowClass1", hwnd)

    shellWin := FindShellWindowForContext({ hwnd: hwnd, activeTab: activeTab })
    if !shellWin {
        return {
            ok: false,
            hwnd: hwnd,
            activeTab: activeTab,
            isDesktop: false,
            isVirtual: true,
            path: "",
            reason: "未匹配到当前资源管理器标签页"
        }
    }

    rawPath := ""
    try rawPath := shellWin.Document.Folder.Self.Path

    if (rawPath = "") {
        return {
            ok: false,
            hwnd: hwnd,
            activeTab: activeTab,
            isDesktop: false,
            isVirtual: true,
            path: "",
            reason: "当前视图为虚拟目录（如“此电脑”或搜索结果）"
        }
    }

    normPath := NormalizeFolderPath(rawPath)
    if !DirExist(normPath) {
        return {
            ok: false,
            hwnd: hwnd,
            activeTab: activeTab,
            isDesktop: false,
            isVirtual: true,
            path: "",
            reason: "当前路径非物理目录：" rawPath
        }
    }

    return {
        ok: true,
        hwnd: hwnd,
        activeTab: activeTab,
        isDesktop: false,
        isVirtual: false,
        path: normPath,
        reason: ""
    }
}

; 按已快照的 (hwnd, activeTab) 精确找到对应的 Shell 窗口 COM 对象
FindShellWindowForContext(ctx) {
    global SID_STopLevelBrowser, IID_IShellBrowser
    try {
        windows := ComObject("Shell.Application").Windows
        for win in windows {
            winHwnd := 0
            try winHwnd := win.HWND
            if (winHwnd != ctx.hwnd)
                continue

            if (ctx.activeTab) {
                try {
                    sb := ComObjQuery(win, SID_STopLevelBrowser, IID_IShellBrowser)
                    tabHwnd := 0
                    ComCall(3, sb, "ptr*", &tabHwnd) ; IShellBrowser::GetWindow
                    if (tabHwnd != ctx.activeTab)
                        continue
                } catch {
                    continue
                }
            }
            return win
        }
    } catch as err {
        LogError("遍历 Shell.Application.Windows 失败", err.Message)
    }
    return ""
}

; 在已快照的原 Explorer 标签页中批量高亮选中指定文件名（仅当前层直接子项）
SelectFilesInExplorer(ctx, fileNames) {
    if (!ctx || !ctx.ok || fileNames.Length = 0)
        return 0

    if (ctx.isDesktop) {
        ; 桌面无法通过常规 Shell.Windows 标签页选中，交由上层提示或改用 /select
        return -1
    }

    shellWin := FindShellWindowForContext(ctx)
    if !shellWin
        return 0

    selectedCount := 0
    try {
        sfv := shellWin.Document
        folder := sfv.Folder
        for name in fileNames {
            item := ""
            try item := folder.ParseName(name)
            if !item
                continue
            ; 首个匹配项：1(选中) | 4(清空旧选区) | 8(滚动可见) | 16(聚焦)
            flags := (selectedCount = 0) ? (1 | 4 | 8 | 16) : 1
            sfv.SelectItem(item, flags)
            selectedCount += 1
        }
        if (selectedCount > 0) {
            try WinActivate(ctx.hwnd)
        }
    } catch as err {
        LogError("资源管理器原地选中文件失败", err.Message)
        return 0
    }
    return selectedCount
}

; 按预设扩展名分组，在当前文件夹原地批量选中全部匹配文件（0 递归）
SelectPresetInExplorer(ctx, preset) {
    if (!ctx || !ctx.ok) {
        NotifyWarn("当前目录不支持原地选中")
        return 0
    }

    matchedNames := []
    pattern := RTrim(ctx.path, "\") "\*"
    Loop Files pattern, "F" {
        ext := StrLower(A_LoopFileExt)
        if (ext != "" && preset.extMap.Has(ext)) {
            matchedNames.Push(A_LoopFileName)
        }
    }

    if (matchedNames.Length = 0) {
        NotifyInfo("当前目录未找到【" preset.name "】类文件")
        return 0
    }

    count := SelectFilesInExplorer(ctx, matchedNames)
    if (count = -1) {
        NotifyInfo("桌面找到 " matchedNames.Length " 个【" preset.name "】文件，请改用快速筛选窗口操作")
    } else if (count > 0) {
        NotifyInfo("已在当前目录选中 " count " 个【" preset.name "】文件")
    } else {
        NotifyWarn("未能选中文件，请确认原资源管理器标签页仍处于打开状态")
    }
    return count
}

; 复制路径到剪贴板并提示（useForwardSlash = true 时转为 / 分隔符，方便代码/WSL 使用）
CopyFolderPathToClipboard(path, useForwardSlash := false) {
    if (path = "")
        return false
    out := useForwardSlash ? StrReplace(path, "\", "/") : path
    A_Clipboard := out
    NotifyInfo("已复制路径：" out)
    return true
}
