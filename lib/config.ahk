#Requires AutoHotkey v2.0
; lib/config.ahk - 纯 UTF-8 INI 配置解析器（规避 Win32 IniRead 中文乱码并保留预设顺序）

GetDefaultConfigContent() {
    return (
        "; WinExtensions 个人配置文件（请保持 UTF-8 编码保存）`n"
        "; 热键符号说明：^ = Ctrl，! = Alt，+ = Shift，# = Win`n`n"
        "[General]`n"
        "SafeModeHotkey=^!#Backspace`n"
        "LogDir=`n`n"
        "[ExplorerTerminal]`n"
        "Enabled=1`n"
        "AdminHotkey=^!t`n"
        "NormalHotkey=^!+t`n"
        "Terminal=wt`n"
        "WtProfile=`n`n"
        "[ExplorerFilter]`n"
        "Enabled=1`n"
        "PopupHotkey=^!f`n"
        "MenuHotkey=^!e`n"
        "MaxRecursiveFiles=5000`n"
        "IgnoreDirs=.git;node_modules;target;dist;build;.venv;__pycache__;.idea;.vscode`n`n"
        "[ExplorerToolbar]`n"
        "Enabled=1`n"
        "CopyPathHotkey=^!c`n"
        "OffsetRight=165`n"
        "OffsetTop=7`n`n"
        "[FilterPresets]`n"
        "图片=png;jpg;jpeg;webp;gif;bmp;svg;ico;heic`n"
        "文档=pdf;doc;docx;xls;xlsx;ppt;pptx;md;txt;csv`n"
        "代码=rs;py;ts;tsx;js;jsx;go;java;c;cpp;h;hpp;json;toml;yaml;yml;ahk;ps1;sh;sql`n"
        "压缩包=zip;7z;rar;tar;gz;xz;bz2`n"
        "音视频=mp4;mkv;avi;mov;webm;mp3;wav;flac;aac`n"
    )
}

LoadConfig(baseDir := "") {
    if (baseDir = "")
        baseDir := A_ScriptDir
    configPath := RTrim(baseDir, "\") "\config.ini"

    if !FileExist(configPath) {
        try FileAppend(GetDefaultConfigContent(), configPath, "UTF-8")
    }

    parsed := _ParseIniUtf8(configPath)
    secGeneral := parsed.sections.Has("General") ? parsed.sections["General"] : Map()
    secTerm := parsed.sections.Has("ExplorerTerminal") ? parsed.sections["ExplorerTerminal"] : Map()
    secFilter := parsed.sections.Has("ExplorerFilter") ? parsed.sections["ExplorerFilter"] : Map()
    secToolbar := parsed.sections.Has("ExplorerToolbar") ? parsed.sections["ExplorerToolbar"] : Map()

    maxFiles := _ParseInt(_MapGet(secFilter, "MaxRecursiveFiles", "5000"), 5000, 100, 50000)
    ignoreRaw := _MapGet(secFilter, "IgnoreDirs", ".git;node_modules;target;dist;build;.venv;__pycache__")
    ignoreMap := Map()
    ignoreMap.CaseSense := "Off"
    for dirName in StrSplit(ignoreRaw, ";") {
        d := Trim(dirName)
        if (d != "")
            ignoreMap[d] := true
    }

    presets := []
    for entry in parsed.presetEntries {
        extList := []
        extMap := Map()
        extMap.CaseSense := "Off"
        for rawExt in StrSplit(entry.value, ";") {
            ext := StrLower(LTrim(Trim(rawExt), "."))
            if (ext != "" && !extMap.Has(ext)) {
                extList.Push(ext)
                extMap[ext] := true
            }
        }
        if (extList.Length > 0) {
            presets.Push({
                name: entry.key,
                exts: extList,
                extMap: extMap,
                raw: entry.value
            })
        }
    }

    terminal := StrLower(Trim(_MapGet(secTerm, "Terminal", "wt")))
    if (terminal != "wt" && terminal != "powershell" && terminal != "pwsh")
        terminal := "wt"

    return {
        ConfigPath: configPath,
        BaseDir: RTrim(baseDir, "\"),
        General: {
            SafeModeHotkey: Trim(_MapGet(secGeneral, "SafeModeHotkey", "^!#Backspace")),
            LogDir: Trim(_MapGet(secGeneral, "LogDir", ""))
        },
        ExplorerTerminal: {
            Enabled: _ParseBool(_MapGet(secTerm, "Enabled", "1"), true),
            AdminHotkey: Trim(_MapGet(secTerm, "AdminHotkey", "^!t")),
            NormalHotkey: Trim(_MapGet(secTerm, "NormalHotkey", "^!+t")),
            Terminal: terminal,
            WtProfile: Trim(_MapGet(secTerm, "WtProfile", ""))
        },
        ExplorerFilter: {
            Enabled: _ParseBool(_MapGet(secFilter, "Enabled", "1"), true),
            PopupHotkey: Trim(_MapGet(secFilter, "PopupHotkey", "^!f")),
            MenuHotkey: Trim(_MapGet(secFilter, "MenuHotkey", "^!e")),
            MaxRecursiveFiles: maxFiles,
            IgnoreDirs: ignoreMap
        },
        ExplorerToolbar: {
            Enabled: _ParseBool(_MapGet(secToolbar, "Enabled", "1"), true),
            CopyPathHotkey: Trim(_MapGet(secToolbar, "CopyPathHotkey", "^!c")),
            OffsetRight: _ParseInt(_MapGet(secToolbar, "OffsetRight", "165"), 165, 20, 800),
            OffsetTop: _ParseInt(_MapGet(secToolbar, "OffsetTop", "7"), 7, 0, 200)
        },
        FilterPresets: presets
    }
}

_ParseIniUtf8(filePath) {
    sections := Map()
    sections.CaseSense := "Off"
    presetEntries := []

    rawText := ""
    try {
        rawText := FileRead(filePath, "UTF-8")
    } catch as err {
        LogError("读取 config.ini 失败，将使用默认配置", err.Message)
        return { sections: sections, presetEntries: presetEntries }
    }

    ; 去除可能存在的 UTF-8 BOM
    if (SubStr(rawText, 1, 1) = Chr(0xFEFF))
        rawText := SubStr(rawText, 2)

    currentSection := ""
    for line in StrSplit(rawText, "`n", "`r") {
        trimmed := Trim(line)
        if (trimmed = "")
            continue
        firstChar := SubStr(trimmed, 1, 1)
        if (firstChar = ";" || firstChar = "#")
            continue

        if (firstChar = "[" && SubStr(trimmed, -1) = "]") {
            currentSection := Trim(SubStr(trimmed, 2, StrLen(trimmed) - 2))
            if (currentSection != "" && !sections.Has(currentSection)) {
                secMap := Map()
                secMap.CaseSense := "Off"
                sections[currentSection] := secMap
            }
            continue
        }

        eqPos := InStr(trimmed, "=")
        if (eqPos > 1 && currentSection != "") {
            key := Trim(SubStr(trimmed, 1, eqPos - 1))
            val := Trim(SubStr(trimmed, eqPos + 1))
            if (key != "") {
                sections[currentSection][key] := val
                if (StrLower(currentSection) = "filterpresets") {
                    presetEntries.Push({ key: key, value: val })
                }
            }
        }
    }

    return { sections: sections, presetEntries: presetEntries }
}

_MapGet(m, key, defaultVal) {
    return m.Has(key) ? m[key] : defaultVal
}

_ParseBool(val, defaultVal) {
    v := StrLower(Trim(val))
    if (v = "1" || v = "true" || v = "yes" || v = "on")
        return true
    if (v = "0" || v = "false" || v = "no" || v = "off")
        return false
    return defaultVal
}

_ParseInt(val, defaultVal, minVal, maxVal) {
    try {
        n := Integer(Trim(val))
        if (n < minVal)
            return minVal
        if (n > maxVal)
            return maxVal
        return n
    } catch {
        return defaultVal
    }
}
