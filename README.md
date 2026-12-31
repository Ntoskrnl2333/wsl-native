# wsl-native

**Windows Subsystem for Linux in Native Mode** — 在 Windows Native Mode（NT 原生子系统 / Native NT application）下构建与运行 Linux 风格环境的实验项目。

> 当前状态：开发工具链已就绪并验证（WDK 7.1.0 与现代 MSVC 两条路线，x86/x64 均可构建；现代 MSVC 路线已在 VS 2022 17.14 与 VS 2026 18.13 上验证）；`samples/native-smoke` 是工具链冒烟程序，项目实现尚未开始。完整研究记录见 [docs/windows-native-mode.md](docs/windows-native-mode.md)。

## 开发环境

这里的 **Windows Native Mode** 指 PE `Subsystem = Native (1)`、入口为 `NtProcessStartup`、只依赖 `ntdll.dll` 的程序（不是 WSL、不是普通 Win32 开发、不是 .NET Native AOT）。工具链两条路线：

| 路线 | 依赖 | 构建命令 |
| --- | --- | --- |
| A. WDK 7.1.0 `build.exe`（与 [NativeShell](https://github.com/amdf/NativeShell) 相同） | WDK 7.1.0 | `scripts\wdk\build-native.cmd <project-dir> [x86\|x64] [WIN7\|WXP]` |
| B. 现代 MSVC | Visual Studio 2022 / 2026 + Windows SDK 10（自带 `nt.lib` / `ntdll.lib`） | `samples\native-smoke\build-modern.cmd [x86\|x64]` |

> 现代 MSVC 路线在 VS 2022 17.14（MSVC 14.44）与 VS 2026 18.13（MSVC 14.52）上均验证过；构建脚本用 `vswhere` 选择最新安装（本机当前为 VS 2026）。

快速开始：

```powershell
# 一次性：下载并解包 WDK 7.1.0（免管理员；已安装到 C:\WinDDK\7600.16385.1 时自动跳过）
pwsh scripts\wdk\setup-wdk.ps1

# 用 WDK 路线构建冒烟示例
# 产物：samples\native-smoke\objfre_win7_x86\i386\native-smoke.exe
#       samples\native-smoke\objfre_win7_amd64\amd64\native-smoke.exe
cmd /c scripts\wdk\build-native.cmd samples\native-smoke x86 WIN7
cmd /c scripts\wdk\build-native.cmd samples\native-smoke x64 WIN7

# 或用现代 MSVC 路线构建
cmd /c samples\native-smoke\build-modern.cmd x64
```

用新版 MSVC 重新编译 NativeShell（源码零修改，保留 `/GS`；需要 WDK 7.1.0 的头文件/库，细节见 [docs/windows-native-mode.md](docs/windows-native-mode.md) 第 7 节）：

```powershell
# x86 + x64 → reference\NativeShell\out-msvc\<arch>\native.exe
pwsh scripts\msvc\build-nativeshell.ps1
```

注意：

- Native Mode 程序**不能**从 Win32 进程（cmd / Explorer / PowerShell）启动，必须由 `smss.exe` 按 `BootExecute` 在启动阶段运行；请只在虚拟机中测试，见 [docs/windows-native-mode.md](docs/windows-native-mode.md) 第 5 节。
- WDK 7.1.0 解包后约 592 MB、ISO 约 620 MB：`setup-wdk.ps1` 默认把它们放在 `tools\wdk\`（`.gitignore`）；本机已移至 `C:\WinDDK\`。`reference/` 下的参考项目同样被 `.gitignore` 忽略，不进入仓库。

## 仓库结构

| 路径 | 说明 |
| --- | --- |
| [docs/windows-native-mode.md](docs/windows-native-mode.md) | Windows Native Mode 开发指南：原理、NativeShell 拆解、两条工具链、踩坑记录、验证结果 |
| [scripts/wdk/](scripts/wdk/) | `setup-wdk.ps1`（解包 WDK 7.1.0）、`download-wdk.py`（ISO 下载器）、`build-native.cmd`（通用 WDK 构建封装） |
| [scripts/msvc/](scripts/msvc/) | `build-nativeshell.ps1` / `.cmd`：用 VS 2022/2026 MSVC + WDK 7.1.0 头文件/库编译 NativeShell（方案 A）；`stub-rangecheck.c` |
| [samples/native-smoke/](samples/native-smoke/) | 最小 Native Mode 示例：`sources` + `makefile`（WDK）与 `build-modern.cmd`（MSVC） |
| `C:\WinDDK\7600.16385.1`（本机）/ `tools\wdk\`（`.gitignore`） | 已解包的 WDK 7.1.0、ISO 与 LessMSI；`setup-wdk.ps1` 免管理员解包的默认落点是 `tools\wdk\`，本机已移至标准位置 |
| `reference/` | 本地 clone 的 [NativeShell](https://github.com/amdf/NativeShell) / [WinNative](https://github.com/BlueSkeye/WinNative)（`.gitignore`） |

## 参考资料

- [amdf/NativeShell](https://github.com/amdf/NativeShell) — 运行在 BootExecute 阶段的 Native shell，本仓库工具链的直接参考
- [BlueSkeye/WinNative](https://github.com/BlueSkeye/WinNative) — VS 2022 构建 Native EXE 的方法与头文件
- [winsiderss/phnt](https://github.com/winsiderss/phnt) — 完整的 NT Native API 头文件
- [Inside Native Applications](https://learn.microsoft.com/en-us/sysinternals/resources/inside-native-applications) — Mark Russinovich
- [Windows Driver Kit 7.1.0 下载](https://www.microsoft.com/en-us/download/details.aspx?id=11800)

## License

MIT，见 [LICENSE](LICENSE)。
