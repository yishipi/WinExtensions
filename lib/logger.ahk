#Requires AutoHotkey v2.0
; lib/logger.ahk - 错误日志落盘与系统托盘提示封装

global gLogDir := ""

InitLogger(cfg) {
    global gLogDir
    dir := (cfg && cfg.HasOwnProp("General") && cfg.General.LogDir != "")
        ? cfg.General.LogDir
        : (EnvGet("LOCALAPPDATA") "\WinExtensions")
    gLogDir := RTrim(dir, "\")
}

GetLogFilePath() {
    global gLogDir
    dir := (gLogDir != "") ? gLogDir : (EnvGet("LOCALAPPDATA") "\WinExtensions")
    return dir "\error.log"
}

EnsureLogDir() {
    global gLogDir
    dir := (gLogDir != "") ? gLogDir : (EnvGet("LOCALAPPDATA") "\WinExtensions")
    if !DirExist(dir) {
        try DirCreate(dir)
    }
    return dir
}

LogError(message, detail := "") {
    try {
        EnsureLogDir()
        ts := FormatTime(, "yyyy-MM-dd HH:mm:ss")
        line := "[" ts "] [ERROR] " message
        if (detail != "")
            line .= " | " StrReplace(StrReplace(detail, "`r", " "), "`n", " ")
        FileAppend(line "`n", GetLogFilePath(), "UTF-8")
    }
}

NotifyInfo(text, title := "WinExtensions") {
    try TrayTip(text, title, "Iconi Mute")
}

NotifyWarn(text, title := "WinExtensions") {
    try TrayTip(text, title, "Icon!")
}

NotifyError(text, title := "WinExtensions") {
    try TrayTip(text, title, "Iconx")
}

InstallGlobalErrorHandler() {
    OnError(_GlobalErrorCallback)
}

_GlobalErrorCallback(err, mode) {
    detail := "File=" err.File " Line=" err.Line " What=" err.What " Extra=" err.Extra
    LogError(err.Message, detail)
    if (mode = "Return") {
        NotifyError("运行出现异常（已写入日志）：" err.Message, "WinExtensions 错误")
        return -1
    }
    return 0
}

; 公共热键安全注册封装（防止单个热键配置错误或冲突导致整个脚本崩溃）
RegisterSafeHotkey(keyName, callback, label := "", options := "") {
    try {
        if (options != "")
            Hotkey(keyName, callback, options)
        else
            Hotkey(keyName, callback)
        return true
    } catch as err {
        msg := "热键注册失败 [" label "] (" keyName ")：" err.Message
        LogError(msg)
        NotifyWarn(msg, "WinExtensions 热键警告")
        return false
    }
}
