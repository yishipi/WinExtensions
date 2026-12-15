# WinExtensions

极致轻量、零进程注入、基于 **AutoHotkey v2** 的个人 Windows 资源管理器（Explorer）效率扩展工具。

- **零外部依赖**：纯公开 Win32 / Shell COM 接口，无第三方库，空闲 CPU `~0%`，内存约 `3~6 MB`。
- **零注入安全**：不注入 `explorer.exe`，兼容 Windows 11 多标签页与深浅色主题，配置改完 `0.1` 秒热重载。

---

## 核心功能

1. **当前目录一键开终端（`features/explorer_terminal.ahk`）**
   - 在资源管理器（精准识别 Win11 多标签页激活标签）或桌面一键打开管理员/普通权限 Windows Terminal（自动回退 PowerShell / `pwsh`）。
   - 自动处理磁盘根目录（如 `E:\`）尾斜杠转义、中文/空格路径与虚拟目录回退。
2. **当前目录快速筛选与原地选中（`features/explorer_filter.ahk`）**
   - **原生快速筛选弹窗（`Ctrl+Alt+F`）**：默认 0 递归毫秒级筛选，支持自定义文件类型预设（图片/文档/代码/压缩包/音视频）+ 关键词与 `.ext` 组合过滤；勾选“含子目录”时自动跳过 `.git` / `node_modules` / `target` 及 NTFS 符号链接。
   - **闭环操作**：`Enter` 打开文件、`Ctrl+E` 同步高亮选中到原资源管理器标签页、`Ctrl+C` 复制完整路径、`Esc` 关窗即销毁。
   - **原地快捷动作菜单（`Ctrl+Alt+E`）**：光标处弹出原生菜单，支持数字键按预设类型原地批量选中当前层文件、开终端、复制目录路径。
3. **Explorer 贴附悬浮快捷条（`features/explorer_toolbar.ahk`）**
   - 零注入贴附在资源管理器标题栏右侧空白区（自动避开 `- □ ×`、自适应双屏混合 DPI 与深色主题，拖动实时跟随），提供鼠标直点按钮：**`终端`**（按住 `Shift` 点击为普通权限）、**`筛选`**、**`复制路径`**（按住 `Shift` 点击复制 `/` 正斜杠路径）、**`菜单 ▾`**。

---

## 默认快捷键

> 业务快捷键**仅在资源管理器或桌面处于前台时生效**，切到 IDE / 浏览器不冲突；可在 `config.ini` 中自由修改。

| 快捷键 | 作用域 | 说明 |
| :--- | :--- | :--- |
| `Ctrl + Alt + T` | Explorer / 桌面 | 以**管理员身份**打开当前目录终端 |
| `Ctrl + Alt + Shift + T` | Explorer / 桌面 | 以**普通权限**打开当前目录终端（无 UAC） |
| `Ctrl + Alt + F` | Explorer / 桌面 | 打开当前文件夹快速筛选弹窗 |
| `Ctrl + Alt + C` | Explorer / 桌面 | 一键复制当前目录路径 |
| `Ctrl + Alt + E` | Explorer / 桌面 | 光标处弹出 Explorer 快捷动作菜单 |
| `Ctrl + Alt + Win + Backspace` | 全局（豁免暂停） | 安全模式：一键暂停/恢复全部业务快捷键 |

---

## 快速开始

### 1. 安装 AutoHotkey v2
确保本机已安装 [AutoHotkey v2](https://www.autohotkey.com/)，或运行仓库自带脚本（含官方包 SHA-256 校验）：

```powershell
.\scripts\setup.ps1 -Action install-ahk
```

### 2. 启动运行
直接双击根目录的 `WinExtensions.ahk`，或运行：

```powershell
.\scripts\setup.ps1 -Action start
```

### 3. 可选配置（开机自启 & 右键菜单，均仅写当前用户 `HKCU`）

```powershell
# 查看当前状态
.\scripts\setup.ps1 -Action status

# 开启 / 关闭登录自动启动
.\scripts\setup.ps1 -Action enable-autostart
.\scripts\setup.ps1 -Action disable-autostart

# 安装 / 卸载资源管理器右键菜单（管理员打开终端 + 快速筛选此文件夹）
.\scripts\setup.ps1 -Action install-context-menu
.\scripts\setup.ps1 -Action uninstall-context-menu
```

---

## 自定义配置

编辑根目录下的 `config.ini`（UTF-8 编码），保存后在系统托盘右键点击 **重新加载配置** 即刻生效：
- `[General]`：安全模式热键、错误日志目录
- `[ExplorerTerminal]`：开关、热键、终端类型（`wt` / `powershell` / `pwsh`）、WT Profile
- `[ExplorerFilter]`：开关、热键、递归最大文件数、递归忽略目录
- `[ExplorerToolbar]`：悬浮快捷条开关与右上角偏移量（`OffsetRight` / `OffsetTop`）
- `[FilterPresets]`：自定义文件类型预设分组（格式 `分组名=ext1;ext2`）

---

## 项目结构

```text
WinExtensions/
├── WinExtensions.ahk           # 常驻主入口（托盘、安全模式、模块装配）
├── config.ini                  # 个人配置（UTF-8）
├── 架构设计方案.md             # 架构设计说明
├── lib/                        # 基础设施（UTF-8 配置、日志、Explorer COM、终端启动）
├── features/                   # 独立功能模块（终端、快速筛选、悬浮快捷条）
└── scripts/
    ├── cli.ahk                 # 无托盘一次性 CLI（供右键菜单 / --quit 调用）
    └── setup.ps1               # 一键环境管理脚本
```
