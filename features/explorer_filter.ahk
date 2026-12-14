#Requires AutoHotkey v2.0
; features/explorer_filter.ahk - 当前文件夹快速筛选弹窗（0递归/可选递归）+ 原地快捷动作菜单

global gFilterState := {
    gui: "",
    hwnd: 0,
    cfg: "",
    ctx: "",
    allFiles: [],
    truncated: false,
    activePresetIdx: 0, ; 0 = 全部
    presetBtns: [],
    searchEdit: "",
    chkRecursive: "",
    btnRefresh: "",
    lv: "",
    btnOpen: "",
    btnSelectExp: "",
    btnCopyPath: "",
    btnClose: "",
    statusText: "",
    hotkeysBound: false
}

RegisterExplorerFilter(cfg) {
    if !cfg.ExplorerFilter.Enabled
        return

    HotIf(IsExplorerOrDesktopActive)
    if (cfg.ExplorerFilter.PopupHotkey != "") {
        RegisterSafeHotkey(
            cfg.ExplorerFilter.PopupHotkey,
            _OnPopupHotkey.Bind(cfg),
            "快速筛选弹窗"
        )
    }
    if (cfg.ExplorerFilter.MenuHotkey != "") {
        RegisterSafeHotkey(
            cfg.ExplorerFilter.MenuHotkey,
            _OnMenuHotkey.Bind(cfg),
            "Explorer 快捷动作菜单"
        )
    }
    HotIf()

    _BindFilterGuiHotkeysOnce()
}

_OnPopupHotkey(cfg, *) {
    ctx := CaptureExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "当前目录不支持筛选")
        return
    }
    ShowQuickFilterPopup(cfg, ctx)
}

_OnMenuHotkey(cfg, *) {
    ; 必须在弹出菜单之前快照上下文，防止弹窗夺走前台焦点后找不到原标签页
    ctx := CaptureExplorerContext()
    if !ctx.ok {
        NotifyWarn(ctx.reason != "" ? ctx.reason : "当前视图不支持资源管理器快捷菜单")
        return
    }
    ShowExplorerActionMenu(cfg, ctx)
}

; ============================================================================
; 1. 光标处原生 Win32 快捷动作菜单（支持数字键秒选）
; ============================================================================
ShowExplorerActionMenu(cfg, ctx) {
    m := Menu()
    m.Add("&1 快速筛选当前文件夹...", _MenuOpenFilterPopup.Bind(cfg, ctx))

    if (cfg.FilterPresets.Length > 0) {
        sub := Menu()
        for idx, preset in cfg.FilterPresets {
            prefix := (idx <= 9) ? ("&" idx " ") : ""
            sub.Add(prefix preset.name "  (" _ShortExtPreview(preset.exts) ")", _MenuSelectPreset.Bind(ctx, preset))
        }
        m.Add("&2 原地批量选中当前层文件", sub)
    }

    m.Add()
    m.Add("&3 管理员打开终端", _MenuOpenTerm.Bind(cfg, ctx, true))
    m.Add("&4 普通权限打开终端", _MenuOpenTerm.Bind(cfg, ctx, false))
    m.Add()
    m.Add("&5 复制当前目录路径", _MenuCopyDirPath.Bind(ctx))
    m.Show()
}

_MenuOpenFilterPopup(cfg, ctx, *) {
    ShowQuickFilterPopup(cfg, ctx)
}

_MenuSelectPreset(ctx, preset, *) {
    SelectPresetInExplorer(ctx, preset)
}

_MenuOpenTerm(cfg, ctx, asAdmin, *) {
    OpenTerminalAt(ctx.path, cfg, asAdmin)
}

_MenuCopyDirPath(ctx, *) {
    A_Clipboard := ctx.path
    NotifyInfo("已复制路径：" ctx.path)
}

_ShortExtPreview(exts) {
    out := ""
    limit := Min(exts.Length, 4)
    Loop limit {
        out .= (A_Index > 1 ? "/" : "") exts[A_Index]
    }
    if (exts.Length > limit)
        out .= "..."
    return out
}

; ============================================================================
; 2. 轻量原生快速筛选弹窗（按需弹出、关窗即销毁）
; ============================================================================
ShowQuickFilterPopup(cfg, ctx) {
    global gFilterState
    _DestroyFilterPopup(false)

    g := Gui("+Resize +MinSize660x400", "快速筛选 - " ctx.path)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12
    g.MarginY := 10

    ; 第一行：动态预设分类按钮（全部 + config.ini [FilterPresets]）
    presetBtns := []
    btnAll := g.Add("Button", "x12 y10 w68 h28", "[ 全部 ]")
    btnAll.OnEvent("Click", _OnPresetBtnClick.Bind(0))
    presetBtns.Push({ idx: 0, label: "全部", ctrl: btnAll })

    for idx, preset in cfg.FilterPresets {
        if (idx > 8)
            break
        btn := g.Add("Button", "x+6 yp w76 h28", preset.name)
        btn.OnEvent("Click", _OnPresetBtnClick.Bind(idx))
        presetBtns.Push({ idx: idx, label: preset.name, ctrl: btn })
    }

    ; 第二行：实时搜索框 + 含子目录开关 + 刷新按钮
    searchEdit := g.Add("Edit", "x12 y46 w540 h26")
    DllCall("SendMessage", "Ptr", searchEdit.Hwnd, "UInt", 0x1501, "Ptr", 1, "WStr", "输入文件名关键词，或 .ext（如 .pdf .png）实时筛选...")
    searchEdit.OnEvent("Change", _OnSearchChanged)

    chkRecursive := g.Add("CheckBox", "x562 y50 w92 h20", "含子目录")
    chkRecursive.OnEvent("Click", _OnRecursiveToggled)

    btnRefresh := g.Add("Button", "x660 y45 w68 h28", "刷新")
    btnRefresh.OnEvent("Click", _OnRefreshClicked)

    ; 第三行：文件结果 ListView（支持按列点击排序与多选）
    lv := g.Add("ListView", "x12 y82 w716 h340 Grid -LV0x10", ["名称", "类型", "大小(KB)", "修改时间", "子目录"])
    lv.ModifyCol(1, 250)
    lv.ModifyCol(2, "70 Center")
    lv.ModifyCol(3, "85 Float")
    lv.ModifyCol(4, "135 Center")
    lv.ModifyCol(5, 155)
    lv.OnEvent("DoubleClick", _OnListDoubleClick)

    ; 第四行：快捷动作按钮 + 状态统计（Default 按钮让搜索框原生支持回车打开且兼容中文 IME，且不劫持其他按钮回车）
    btnOpen := g.Add("Button", "x12 y430 w96 h28 Default", "打开 [Enter]")
    btnOpen.OnEvent("Click", _OnActionOpen)

    btnSelectExp := g.Add("Button", "x114 y430 w166 h28", "在资源管理器选中 [Ctrl+E]")
    btnSelectExp.OnEvent("Click", _OnActionSelectInExplorer)

    btnCopyPath := g.Add("Button", "x286 y430 w126 h28", "复制路径 [Ctrl+C]")
    btnCopyPath.OnEvent("Click", _OnActionCopyPaths)

    btnClose := g.Add("Button", "x418 y430 w84 h28", "关闭 [Esc]")
    btnClose.OnEvent("Click", (*) => _DestroyFilterPopup(true))

    statusText := g.Add("Text", "x510 y436 w218 h20 Right", "扫描中...")

    g.OnEvent("Size", _OnFilterGuiSize)
    g.OnEvent("Escape", (*) => _DestroyFilterPopup(true))
    g.OnEvent("Close", (*) => _DestroyFilterPopup(true))

    gFilterState.gui := g
    gFilterState.hwnd := g.Hwnd
    gFilterState.cfg := cfg
    gFilterState.ctx := ctx
    gFilterState.activePresetIdx := 0
    gFilterState.presetBtns := presetBtns
    gFilterState.searchEdit := searchEdit
    gFilterState.chkRecursive := chkRecursive
    gFilterState.btnRefresh := btnRefresh
    gFilterState.lv := lv
    gFilterState.btnOpen := btnOpen
    gFilterState.btnSelectExp := btnSelectExp
    gFilterState.btnCopyPath := btnCopyPath
    gFilterState.btnClose := btnClose
    gFilterState.statusText := statusText

    g.Show("w740 h468 Center")
    _RescanAndRender()
    searchEdit.Focus()
}

_DestroyFilterPopup(restoreFocus := true) {
    global gFilterState
    SetTimer(_RenderFilteredList, 0)
    oldCtx := gFilterState.ctx
    if (gFilterState.gui != "") {
        try gFilterState.gui.Destroy()
    }
    gFilterState.gui := ""
    gFilterState.hwnd := 0
    gFilterState.allFiles := []
    gFilterState.presetBtns := []

    if (restoreFocus && oldCtx && oldCtx.hwnd) {
        try WinActivate(oldCtx.hwnd)
    }
}

_OnFilterGuiSize(guiObj, minMax, width, height) {
    global gFilterState
    if (minMax = -1 || !gFilterState.hwnd)
        return

    margin := 12
    btnY := height - 38
    lvH := Max(120, btnY - 90)
    lvW := Max(300, width - margin * 2)

    ; 第二行自适应宽度
    refreshW := 68
    chkW := 90
    editW := Max(180, width - margin * 2 - refreshW - chkW - 18)
    gFilterState.searchEdit.Move(margin, 46, editW, 26)
    gFilterState.chkRecursive.Move(margin + editW + 10, 50, chkW, 20)
    gFilterState.btnRefresh.Move(width - margin - refreshW, 45, refreshW, 28)

    ; ListView 自适应宽高
    gFilterState.lv.Move(margin, 82, lvW, lvH)

    ; 底部动作栏自适应
    gFilterState.btnOpen.Move(margin, btnY)
    gFilterState.btnSelectExp.Move(margin + 102, btnY)
    gFilterState.btnCopyPath.Move(margin + 274, btnY)
    gFilterState.btnClose.Move(margin + 406, btnY)
    statusX := margin + 498
    statusW := Max(80, width - statusX - margin)
    gFilterState.statusText.Move(statusX, btnY + 6, statusW, 20)
}

_OnPresetBtnClick(presetIdx, *) {
    global gFilterState
    if !gFilterState.hwnd
        return
    SetTimer(_RenderFilteredList, 0)
    gFilterState.activePresetIdx := presetIdx
    for item in gFilterState.presetBtns {
        item.ctrl.Text := (item.idx = presetIdx) ? ("[ " item.label " ]") : item.label
    }
    _RenderFilteredList()
    gFilterState.searchEdit.Focus()
}

_OnSearchChanged(*) {
    ; 90ms 防抖，避免递归大结果集下每次按键同步重绘 ListView 造成卡顿
    SetTimer(_RenderFilteredList, -90)
}

_OnRecursiveToggled(*) {
    _RescanAndRender()
}

_OnRefreshClicked(*) {
    _RescanAndRender()
}

_RescanAndRender() {
    global gFilterState
    if !gFilterState.hwnd
        return

    SetTimer(_RenderFilteredList, 0)
    recursive := (gFilterState.chkRecursive.Value = 1)
    gFilterState.statusText.Text := recursive ? "正在扫描（含子目录）..." : "正在扫描..."
    scanResult := _ScanFolderFiles(gFilterState.ctx.path, recursive, gFilterState.cfg)
    gFilterState.allFiles := scanResult.files
    gFilterState.truncated := scanResult.truncated
    _RenderFilteredList()
}

; 手动栈遍历：递归模式跳过 .git / node_modules 等重型目录与 NTFS 符号链接/联接点（防循环死锁）
_ScanFolderFiles(rootDir, recursive, cfg) {
    rootNorm := RTrim(rootDir, "\")
    subDirStartPos := StrLen(rootNorm) + 2
    maxFiles := cfg.ExplorerFilter.MaxRecursiveFiles
    maxDirs := 2000
    ignoreDirs := cfg.ExplorerFilter.IgnoreDirs

    files := []
    truncated := false
    dirStack := [rootNorm]
    scannedDirs := 0

    while (dirStack.Length > 0) {
        if (recursive && scannedDirs >= maxDirs) {
            truncated := true
            break
        }
        curDir := dirStack.Pop()
        scannedDirs += 1
        subDir := (StrLen(curDir) > StrLen(rootNorm)) ? SubStr(curDir, subDirStartPos) : "."

        Loop Files curDir "\*", "FD" {
            if InStr(A_LoopFileAttrib, "D") {
                ; 跳过 Reparse Point（属性 "L"：符号链接/目录联接），避免环状目录导致死循环
                if (recursive && !InStr(A_LoopFileAttrib, "L") && !ignoreDirs.Has(A_LoopFileName)) {
                    dirStack.Push(A_LoopFileFullPath)
                }
                continue
            }

            ext := StrLower(A_LoopFileExt)
            sizeKb := Round(A_LoopFileSize / 1024, 1)
            mtime := FormatTime(A_LoopFileTimeModified, "yyyy-MM-dd HH:mm")
            files.Push({
                name: A_LoopFileName,
                nameLower: StrLower(A_LoopFileName),
                ext: ext,
                sizeKb: sizeKb,
                mtime: mtime,
                subDir: subDir,
                subDirLower: StrLower(subDir)
            })

            if (recursive && files.Length >= maxFiles) {
                truncated := true
                break 2
            }
        }
    }

    return { files: files, truncated: truncated }
}

_RenderFilteredList() {
    global gFilterState
    if !gFilterState.hwnd
        return

    lv := gFilterState.lv
    query := Trim(gFilterState.searchEdit.Value)

    ; 解析当前激活的预设分组
    presetExtMap := ""
    if (gFilterState.activePresetIdx > 0 && gFilterState.activePresetIdx <= gFilterState.cfg.FilterPresets.Length) {
        presetExtMap := gFilterState.cfg.FilterPresets[gFilterState.activePresetIdx].extMap
    }

    ; 解析输入框条件：以 "." 开头作为扩展名过滤（OR），其余作为文件名/路径关键词（AND）
    queryExtMap := Map()
    queryExtMap.CaseSense := "Off"
    hasQueryExt := false
    keywords := []

    if (query != "") {
        for rawToken in StrSplit(query, " ") {
            tok := StrLower(Trim(rawToken))
            if (tok = "")
                continue
            if (SubStr(tok, 1, 1) = "." && StrLen(tok) > 1) {
                queryExtMap[SubStr(tok, 2)] := true
                hasQueryExt := true
            } else {
                keywords.Push(tok)
            }
        }
    }

    lv.Opt("-Redraw")
    lv.Delete()

    shown := 0
    for f in gFilterState.allFiles {
        if (presetExtMap != "" && !presetExtMap.Has(f.ext))
            continue
        if (hasQueryExt && !queryExtMap.Has(f.ext))
            continue

        matched := true
        for kw in keywords {
            if (!InStr(f.nameLower, kw) && !InStr(f.subDirLower, kw)) {
                matched := false
                break
            }
        }
        if !matched
            continue

        extDisplay := (f.ext != "") ? ("." f.ext) : "-"
        lv.Add("", f.name, extDisplay, f.sizeKb, f.mtime, f.subDir)
        shown += 1
    }

    if (shown > 0) {
        lv.Modify(1, "Select Focus")
    }
    lv.Opt("+Redraw")

    total := gFilterState.allFiles.Length
    truncTip := gFilterState.truncated ? "（已达上限截断）" : ""
    gFilterState.statusText.Text := "匹配 " shown " / " total " 项" truncTip
}

; ============================================================================
; 3. 列表结果交互（打开 / 同步选中到资源管理器 / 复制路径）
; ============================================================================
_GetListRowFullPath(row) {
    global gFilterState
    lv := gFilterState.lv
    name := lv.GetText(row, 1)
    subDir := lv.GetText(row, 5)
    root := RTrim(gFilterState.ctx.path, "\")
    return (subDir = "." || subDir = "") ? (root "\" name) : (root "\" subDir "\" name)
}

_GetSelectedOrAllItems(fallbackToAll := false) {
    global gFilterState
    lv := gFilterState.lv
    items := []
    row := 0
    Loop {
        row := lv.GetNext(row, "S")
        if !row
            break
        items.Push({
            name: lv.GetText(row, 1),
            subDir: lv.GetText(row, 5),
            fullPath: _GetListRowFullPath(row)
        })
    }

    if (items.Length = 0 && fallbackToAll) {
        count := lv.GetCount()
        Loop count {
            items.Push({
                name: lv.GetText(A_Index, 1),
                subDir: lv.GetText(A_Index, 5),
                fullPath: _GetListRowFullPath(A_Index)
            })
        }
    }
    return items
}

_OnListDoubleClick(ctrl, row) {
    if (row > 0)
        _OnActionOpen()
}

_OnActionOpen(*) {
    global gFilterState
    if !gFilterState.hwnd
        return

    items := _GetSelectedOrAllItems(false)
    if (items.Length = 0 && gFilterState.lv.GetCount() > 0) {
        items.Push({
            name: gFilterState.lv.GetText(1, 1),
            subDir: gFilterState.lv.GetText(1, 5),
            fullPath: _GetListRowFullPath(1)
        })
    }
    if (items.Length = 0)
        return

    ; 防止误选过多文件一次性打开卡死系统
    if (items.Length > 10) {
        resp := MsgBox("即将同时打开 " items.Length " 个文件，确认继续吗？", "WinExtensions", "YesNo Icon!")
        if (resp != "Yes")
            return
    }

    for item in items {
        try {
            SplitPath(item.fullPath, , &parentDir)
            Run('"' item.fullPath '"', parentDir)
        } catch as err {
            LogError("打开文件失败：" item.fullPath, err.Message)
            NotifyWarn("打开失败：" item.name)
        }
    }
}

_OnActionSelectInExplorer(*) {
    global gFilterState
    if !gFilterState.hwnd
        return

    ; 若未显式多选，默认把当前筛选出的全部结果选中到资源管理器
    items := _GetSelectedOrAllItems(true)
    if (items.Length = 0) {
        NotifyInfo("当前列表没有可勾选的文件")
        return
    }

    ctx := gFilterState.ctx
    directNames := []
    allInRoot := true
    for item in items {
        if (item.subDir = "." || item.subDir = "") {
            directNames.Push(item.name)
        } else {
            allInRoot := false
        }
    }

    _DestroyFilterPopup(false)

    if (allInRoot && !ctx.isDesktop && directNames.Length > 0) {
        count := SelectFilesInExplorer(ctx, directNames)
        if (count > 0) {
            NotifyInfo("已在资源管理器中选中 " count " 个文件")
            return
        }
    }

    ; 含子目录结果或桌面场景：使用 explorer /select 精准定位首个文件
    firstPath := items[1].fullPath
    try Run('explorer.exe /select,"' firstPath '"')
    catch as err {
        LogError("定位文件失败：" firstPath, err.Message)
    }
}

_OnActionCopyPaths(*) {
    global gFilterState
    if !gFilterState.hwnd
        return

    items := _GetSelectedOrAllItems(true)
    if (items.Length = 0)
        return

    out := ""
    for idx, item in items {
        out .= (idx > 1 ? "`r`n" : "") item.fullPath
    }
    A_Clipboard := out
    NotifyInfo("已复制 " items.Length " 条文件路径")
}

; ============================================================================
; 4. 筛选弹窗专属快捷键（单次绑定，零句柄泄漏）
; ============================================================================
_IsFilterGuiActive(*) {
    global gFilterState
    return gFilterState.hwnd && WinActive("ahk_id " gFilterState.hwnd)
}

_IsFilterGuiSearchFocused(*) {
    global gFilterState
    if !_IsFilterGuiActive()
        return false
    try return ControlGetFocus("ahk_id " gFilterState.hwnd) = gFilterState.searchEdit.Hwnd
    catch
        return false
}

_IsFilterGuiListFocused(*) {
    global gFilterState
    if !_IsFilterGuiActive()
        return false
    try return ControlGetFocus("ahk_id " gFilterState.hwnd) = gFilterState.lv.Hwnd
    catch
        return false
}

_BindFilterGuiHotkeysOnce() {
    global gFilterState
    if gFilterState.hotkeysBound
        return
    gFilterState.hotkeysBound := true

    HotIf(_IsFilterGuiActive)
    Hotkey("^e", _OnActionSelectInExplorer)

    HotIf(_IsFilterGuiSearchFocused)
    Hotkey("Down", _OnSearchArrowDown)

    HotIf(_IsFilterGuiListFocused)
    Hotkey("Enter", _OnActionOpen)
    Hotkey("^c", _OnActionCopyPaths)
    Hotkey("^a", _OnListSelectAll)

    HotIf()
}

_OnSearchArrowDown(*) {
    global gFilterState
    if (!gFilterState.hwnd || gFilterState.lv.GetCount() = 0)
        return
    gFilterState.lv.Focus()
    if !gFilterState.lv.GetNext(0, "S")
        gFilterState.lv.Modify(1, "Select Focus")
}

_OnListSelectAll(*) {
    global gFilterState
    if !gFilterState.hwnd
        return
    gFilterState.lv.Modify(0, "Select")
}
