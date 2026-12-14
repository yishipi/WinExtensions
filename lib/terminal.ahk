#Requires AutoHotkey v2.0
; lib/terminal.ahk - 终端启动器（WT / PowerShell / pwsh，处理尾斜杠与单引号转义）

OpenTerminalAt(rawDir, cfg, asAdmin := true) {
    dir := NormalizeFolderPath(rawDir)
    if (dir = "" || !DirExist(dir)) {
        NotifyWarn("目录不存在，无法打开终端：" dir)
        return false
    }

    termType := cfg.ExplorerTerminal.Terminal
    wtProfile := cfg.ExplorerTerminal.WtProfile

    cmd := ""
    if (termType = "wt") {
        wtExe := _ResolveExecutable("wt.exe", [EnvGet("LOCALAPPDATA") "\Microsoft\WindowsApps\wt.exe"])
        if (wtExe != "") {
            ; 统一使用 "<dir>\."，彻底避免磁盘根目录 "E:\" 触发 \" 转义引号坑
            safeWtDir := RTrim(dir, "\") "\."
            profileArg := ""
            if (wtProfile != "") {
                safeProfile := StrReplace(wtProfile, '"', "")
                profileArg := Format('-p "{1}" ', safeProfile)
            }
            cmd := Format('"{1}" {2}-d "{3}"', wtExe, profileArg, safeWtDir)
        } else {
            termType := "powershell"
        }
    }

    if (cmd = "") {
        exePath := ""
        if (termType = "pwsh") {
            exePath := _ResolveExecutable("pwsh.exe", [
                EnvGet("ProgramFiles") "\PowerShell\7\pwsh.exe",
                EnvGet("LOCALAPPDATA") "\Microsoft\WindowsApps\pwsh.exe"
            ])
        }
        if (exePath = "") {
            exePath := EnvGet("SystemRoot") "\System32\WindowsPowerShell\v1.0\powershell.exe"
        }

        ; 单引号内双写转义，并剥离非法双引号，免疫空格/中文/特殊符号
        safePsDir := StrReplace(StrReplace(dir, '"', ""), "'", "''")
        psArgs := Format('-NoExit -Command "Set-Location -LiteralPath {1}{2}{1}"', "'", safePsDir)
        cmd := Format('"{1}" {2}', exePath, psArgs)
    }

    try {
        verbPrefix := asAdmin ? "*RunAs " : ""
        Run(verbPrefix cmd, dir)
        return true
    } catch as err {
        ; 错误码 1223 (ERROR_CANCELLED) 表示用户在 UAC 弹窗点击了“取消”，静默忽略
        isCancelled := (err is OSError && (err.Number = 1223 || err.Number = -2147023673))
        if (isCancelled || A_LastError = 1223 || InStr(err.Message, "1223") || InStr(err.Message, "取消")) {
            return false
        }
        LogError("启动终端失败：" cmd, err.Message)
        NotifyError("启动终端失败：" err.Message)
        return false
    }
}

_ResolveExecutable(exeName, extraCandidates := []) {
    for candidate in extraCandidates {
        if (candidate != "" && FileExist(candidate))
            return candidate
    }
    ; 在系统 PATH 中查找
    pathEnv := EnvGet("PATH")
    for seg in StrSplit(pathEnv, ";") {
        dir := RTrim(Trim(seg, ' "'), "\")
        if (dir != "" && FileExist(dir "\" exeName))
            return dir "\" exeName
    }
    return ""
}
