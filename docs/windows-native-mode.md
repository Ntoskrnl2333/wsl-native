# Windows Native Mode 开发指南

本文记录在 **Windows Native Mode**（NT 原生子系统 / Native NT application）下开发程序的方法，以及本仓库已经配置、验证过的工具链。

> 术语澄清：这里的 "Native Mode" 不是指 "不走 WSL 的普通 Win32 开发"，也不是 .NET Native AOT、WebAssembly 或驱动（`.sys`）。它指的是 PE 头 `Subsystem = IMAGE_SUBSYSTEM_NATIVE (1)`、入口点为 `NtProcessStartup`、只依赖 `ntdll.dll` 的原生子系统程序。参考项目 [amdf/NativeShell](https://github.com/amdf/NativeShell) 的 README 就把它叫作 "Windows Native Mode"。

## 0. 快速开始

```powershell
# 一次性：下载并解包 WDK 7.1.0（免管理员；已经装到 C:\WinDDK\7600.16385.1 的话会自动跳过）
pwsh scripts\wdk\setup-wdk.ps1

# WDK 路线（与 NativeShell 相同），x86 / x64 均可
cmd /c scripts\wdk\build-native.cmd samples\native-smoke x86 WIN7
cmd /c scripts\wdk\build-native.cmd samples\native-smoke x64 WIN7

# 现代 MSVC 路线（VS 2022/2026 + Windows SDK，不走 build.exe）
cmd /c samples\native-smoke\build-modern.cmd x64
cmd /c samples\native-smoke\build-modern.cmd x86

# 检查产物：Subsystem 必须是 Native(1)，导入表只有 ntdll.dll
dumpbin /headers samples\native-smoke\objfre_win7_x86\i386\native-smoke.exe | findstr /i subsystem
dumpbin /imports samples\native-smoke\objfre_win7_x86\i386\native-smoke.exe | findstr /i dll
```

> Native Mode 程序无法从 cmd / Explorer 这类 Win32 进程启动（本机实测报错：`此应用程序无法在 Win32 模式下运行`）。它只能在启动阶段由 `smss.exe` 按 `BootExecute` 启动，或在别的 native 程序里创建。运行测试请务必使用虚拟机，见第 5 节。

## 1. 什么是 Windows Native Mode

### 1.1 子系统与 Native API

NT 内核之上有多种"环境子系统"（Win32、POSIX、OS/2…）。它们对应用暴露各自的 API，但真正与内核对话的是 **Native API**：`Nt*` / `Zw*` / `Rtl*`，用户态实现位于 `ntdll.dll`。

- 普通程序（Win32 子系统）：`kernel32` / `user32` / `advapi32` → `ntdll` → 内核。
- Native 程序：**直接**调用 `ntdll` 的 Native API，不经过 Win32 子系统，也不加载 `kernel32.dll`、`user32.dll` 等。
- 因为 Win32 子系统还没启动（或不一定存在），Native 程序无法使用任何 Win32 API，也没有常规 CRT/控制台/窗口支持。

Mark Russinovich 的《[Inside Native Applications](https://learn.microsoft.com/en-us/sysinternals/resources/inside-native-applications)》是经典入门材料：Windows 上只有极少数程序不是任何子系统的客户端，`autochk`（开机时的 chkdsk）和 `csrss.exe` 就是 Native 程序；任何必须在 Win32 子系统启动前运行的程序都必须是 Native 程序。

### 1.2 启动阶段：smss、BootExecute、autochk

开机时，`winload` 载入内核后，SMSS（Session Manager Subsystem，`smss.exe`）是第一个用户态进程，它当时就运行在 Native Mode 中。SMSS 会读取：

```
HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\BootExecute
```

默认是一个 `REG_MULTI_SZ`：

```
autocheck autochk *
```

SMSS 按顺序执行其中的程序。NativeShell 的 [add.reg](https://github.com/amdf/NativeShell/blob/master/install/add.reg) 就是把这一项改成 `autocheck autochk *` + `native Hello World!`，重启（或蓝屏 / 启动屏幕）时就会在 Win32 子系统启动前进入它的 shell。它的 `remove.reg` 再改回默认值。

Native 程序在这一阶段"访问整个文件系统和注册表几乎没有限制"（NativeShell README 语），适合做启动期工具、体检/恢复工具、shell、预启动环境等。

### 1.3 Native 程序的结构

| 项目 | Native Mode 程序 | 普通 Win32 程序 |
| --- | --- | --- |
| PE `Subsystem` | `IMAGE_SUBSYSTEM_NATIVE` = 1 | Console=3 / Windows GUI=2 |
| 入口点 | `NtProcessStartup`（x86 为 `_NtProcessStartup@4`） | `mainCRTStartup` / `WinMainCRTStartup` |
| 依赖 DLL | 仅 `ntdll.dll`（及自带的静态代码） | `ntdll` + `kernel32` + … |
| 可用 API | Native API（`Nt*` / `Rtl*`） | Win32 API + CRT |
| 运行时机 | 开机早期（BootExecute），Win32 之前 | 登录后的正常会话 |
| 能否从 cmd 启动 | **不能**（报 "此应用程序无法在 Win32 模式下运行"） | 能 |

Native 程序的典型代码特征：

- 链接时指定 `/SUBSYSTEM:NATIVE`，入口为 `NtProcessStartup`；
- 不链接 CRT，也不链接 `kernel32.lib`、`user32.lib`，只链接 `ntdll.lib`（以及 native 启动库 `nt.lib`）；
- 堆用 `RtlAllocateHeap` / `RtlFreeHeap`，文件用 `NtCreateFile` / `NtReadFile` / `NtWriteFile`，注册表用 `NtOpenKey` / `NtQueryValueKey` / `NtSetValueKey`；
- 开机屏幕输出用 `NtDisplayString`（NativeShell 的 `RtlCliPutChar` 就是它），键盘输入直接打开 `\Device\KeyboardClass0`；
- 没有 `printf`、没有 `std::cout`、没有 console handle（除非自己实现）。

### 1.4 实测：Win32 无法拉起 Native 程序

本机编译出的 `native-smoke.exe`（Subsystem=Native）用 PowerShell / cmd 启动时：

```
C:\...\native-smoke.exe 应用程序无法在 Win32 模式下运行。
```

NativeShell 也是同样的设计——它必须经 BootExecute 启动，不能从资源管理器双击。这也是为什么本仓库的验证方式只能是"编译 + 检查 PE"，运行测试必须另找 BootExecute 环境（见第 5 节）。

## 2. 参考实现：amdf/NativeShell

[NativeShell](https://github.com/amdf/NativeShell)（C，LGPL）是一个运行在 BootExecute 阶段的 Native shell，可以 `cd` / `dir` / `copy` / `del`、看进程/驱动/硬件树、读写注册表、关机重启、画字符等。它基于 TinyKRNL 项目的 NCLI，部分代码来自 ZenWINX。

### 2.1 构建方式（README + CI）

- 要求：**Windows Driver Kit (WDK) 7.1.0**。
- 命令：在 WDK x86 Free Build Environment 中执行 `build /g /w`，产物 `native.exe`。
- 其 `.github/workflows/build.yml` 的完整步骤：
  1. 下载 `GRMWDK_EN_7600_1.ISO`（`https://download.microsoft.com/download/4/A/2/4A25C7D5-EFBE-4182-B6A9-AE6850409A78/GRMWDK_EN_7600_1.ISO`）；
  2. 运行 `KitSetup.exe /install ALL /ui-level EXPRESS`，装到 `C:\WinDDK\7600.16385.1`；
  3. 依次执行
     ```cmd
     C:\WinDDK\7600.16385.1\bin\setenv.bat C:\WinDDK\7600.16385.1 fre x86 WXP && build /g /w
     C:\WinDDK\7600.16385.1\bin\setenv.bat C:\WinDDK\7600.16385.1 fre x64 WIN7 && build /g /w
     ```
  4. 产物分别是 `objfre_wxp_x86\i386\native.exe`、`objfre_win7_amd64\amd64\native.exe`。
- 注意：该仓库 Actions 目前没有任何运行记录（`total_count = 0`）；且按我们解包出来的 WDK 7.1.0，`lib\wxp\i386\` 里**没有** `ntdll.lib` / `nt.lib`（它们只在 `lib\win7\{i386,amd64}` 中），所以 `fre x86 WXP` 会在链接阶段找不到 `ntdll.lib`。本仓库统一 x86/x64 都用 `WIN7` 目标。

### 2.2 `sources` / `makefile` 逐项拆解

NativeShell 的 `sources`：

```
TARGETNAME=native
TARGETTYPE=PROGRAM
UMTYPE=nt

MINWIN_SDK_LIB_PATH=$(SDK_LIB_PATH)
INCLUDES=$(DDK_INC_PATH);./ndk

SOURCES=display.c file.c hardware.c input.c main.c sysinfo.c keytrans.c \
        shell.c process.c ntfile.c ntreg.c

PRECOMPILED_INCLUDE=precomp.h

TARGETLIBS= \
$(DDK_LIB_PATH)\ntdll.lib \
$(DDK_LIB_PATH)\nt.lib

USE_NTDLL=1
```

- `TARGETTYPE=PROGRAM` + **`UMTYPE=nt`**：让 WDK 的 `makefile.def` 生成 Native 子系统的 EXE（不是驱动，也不是普通控制台程序）。
- `MINWIN_SDK_LIB_PATH=$(SDK_LIB_PATH)`：Native 代码里解 argv 等会触及 MinWin 导入库；没有这行，本机 `build` 会报 `don't know how to make '\nt.lib'`。
- `INCLUDES=...;./ndk`：`ndk/` 是 TinyKRNL 的 NT NDK 头文件（`ntndk.h`、`rtltypes.h` 等），提供 WDK 公开头文件里没有的 `Nt*`/`Rtl*` 声明和结构。**使用他人的 NDK 时注意许可证**；新项目也可以改用 [phnt](https://github.com/winsiderss/phnt) 或 [WinNative 的 Includes](https://github.com/BlueSkeye/WinNative/tree/main/Includes)。
- `TARGETLIBS`：`ntdll.lib` 提供 Native API 导入；`nt.lib` 提供 Native 进程启动代码（设置 argv/envp、初始化 security cookie、调用 `main`、最后 `NtTerminateProcess`）。`USE_NTDLL=1` 让构建系统正确处理 ntdll 依赖。
- `precomp.h`：预编译头（`#include <windows.h>`、`<winnt.h>`、`ntndk.h`、`ntddkbd.h` 等），非必需，只是加速编译。
- `makefile` 只有一行：
  ```
  !INCLUDE $(NTMAKEENV)\makefile.def
  ```
- `PRECOMPILED_INCLUDE`、`SOURCES` 等语法属于 **WDK 7.1.0 的 legacy BUILD 系统**（`build.exe` + nmake），不是 MSBuild/CMake。

### 2.3 构建结果与 PE 结构

在本机解包出的 WDK 7.1.0 上按上面的环境编译，得到：

```
objfre_win7_x86\i386\native.exe       18,944 bytes
objfre_win7_amd64\amd64\native.exe    23,040 bytes
```

`dumpbin` 验证：

```
14C machine (x86)
... entry point ... _NtProcessStartup@4
1 subsystem (Native)
imports: ntdll.dll

8664 machine (x64)
... entry point ... NtProcessStartup
1 subsystem (Native)
imports: ntdll.dll
```

NativeShell 通过 `install/add.reg` + `native.exe` 拷贝到 `%SystemRoot%\system32\` 安装；**这会改变开机流程，只建议在虚拟机里做**。

## 3. 本仓库的工具链

本仓库提供两条都被验证过的 Native Mode 构建路线：

| 路线 | 编译器 / 构建系统 | 特点 | 状态 |
| --- | --- | --- | --- |
| A. WDK 7.1.0（NativeShell 同款） | `cl` 15.00.30729（VC9 时代）、`link` 9.00、`build.exe` 6.1.7063 | `sources` + `makefile`，`build /g /w`；工具虽老但最"正统"，NDK/legacy 示例都按它编写 | ✅ 已配置、已验证 |
| B. 现代 MSVC | VS 2022 Community 17.14（MSVC 14.44.35207）或 VS 2026 Community 18.13（MSVC 14.52.37025）+ Windows SDK 10.0.26100 / 10.0.28000 | 不依赖 `build.exe`；直接用 `/SUBSYSTEM:NATIVE /NODEFAULTLIB` 链接 SDK 自带的 `nt.lib` + `ntdll.lib` | ✅ 已配置、已验证 |

其它考虑过但没采用的路线：
- **MinGW / MSYS2**：运行时、启动代码和 ABI 都是另一套，做不出干净的 Native 子系统程序，且与 MSVC/WDK 的工具会互相干扰。
- **clang-cl**：理论上可以与路线 B 做同样的链接，但本机未装 LLVM；如需要，可在 VS Installer 中勾选 "C++ Clang tools for Windows"。
- **WDK 10/11**：淘汰了 `build.exe`，现代 WDK 的用法就是 MSVC（路线 B）+ WDK 头文件/库，没有"一键 Native 程序"的构建方式。
- **Rust / .NET / Go**：Rust 可交叉到 `*-windows-msvc`，但对 `SUBSYSTEM=NATIVE` 与无 CRT 场景需要自己处理入口；不是当前仓库的主路线。

### 3.1 目录布局

```
scripts/wdk/
  setup-wdk.ps1      下载 ISO、用 LessMSI 解包 MSI，合并成 tools\wdk\7600.16385.1（免管理员）
  download-wdk.py    带断点续传的 ISO 下载器（Python/OpenSSL；DSH 沙箱里 Schannel 被限制时也能用）
  build-native.cmd   通用的 WDK BUILD 封装：<project-dir> [x86|x64] [WIN7|WXP]
tools/wdk/           ← setup-wdk.ps1 的默认解包/缓存目录（.gitignore，不进仓库）
  7600.16385.1/      免管理员解包时生成的 WDK 7.1.0（约 592 MB、2586 个文件）
  GRMWDK_EN_7600_1.ISO  官方 ISO（619.8 MB）
C:\WinDDK\           ← 本机实际使用的标准位置（build-native.cmd 优先查找）
  7600.16385.1/      解包后的 WDK 7.1.0
  GRMWDK_EN_7600_1.ISO
  lessmsi/
samples/native-smoke/
  main.c             最小 Native 程序（返回 42）
  sources, makefile  WDK 路线
  crt-stubs.c        现代 MSVC 路线需要的 2 个 CRT 辅助符号
  build-modern.cmd   现代 MSVC 路线构建脚本
reference/           ← 本地 clone 的参考项目（.gitignore）
  NativeShell/       amdf/NativeShell
  WinNative/         BlueSkeye/WinNative（含 VS 2022 构建说明、phnt 风格头文件）
```

### 3.2 WDK 7.1.0 从哪来

Microsoft Download Center 仍提供 WDK 7.1.0（`GRMWDK_EN_7600_1.ISO`，619.8 MB）。有两种落地方案：

1. **官方安装（需要管理员）**：解压 ISO 后运行 `KitSetup.exe /install ALL /ui-level EXPRESS`，默认装到 `C:\WinDDK\7600.16385.1`。之后 `scripts\wdk\build-native.cmd` 会自动优先使用这个目录，不必再跑 `setup-wdk.ps1`。
2. **免管理员解包（无需管理员）**：`pwsh scripts\wdk\setup-wdk.ps1`。本机先用这种方式解包，之后把树移到了标准位置 `C:\WinDDK\7600.16385.1`（`build-native.cmd` 优先使用它）。脚本做的事：
   - 下载 ISO（已存在则复用）；
   - 用 Windows 自带的 `tar.exe` 从 ISO 里取出所需的 `WDK\*.msi` 和 `*.cab`；
   - 用 [LessMSI](https://github.com/activescott/lessmsi) 把每个 MSI 展开成 `SourceDir\WinDDK\7600.16385.win7_wdk.100208-1538\...`；
   - 把这些树合并到 `tools\wdk\7600.16385.1`（与 KitSetup 安装后的目录结构一致）。

   过程中 MSI 自身无法用 `msiexec /a`（在受限 token 下会因连不上 Windows Installer 服务而 0x80070005），所以用了 LessMSI。

本机结果：`C:\WinDDK\7600.16385.1`（591.7 MB，2586 个文件；由脚本解包后移到标准位置），关键内容：

- `bin\setenv.bat`、`bin\makefile.def`、`bin\x86\build.exe`；
- `bin\x86\x86\cl.exe`（x86 编译器）、`bin\x86\amd64\cl.exe`（x64 交叉编译器）；
- `inc\{api,ddk,crt,ddk\...}`、`lib\win7\{i386,amd64}\{ntdll.lib,nt.lib,...}`、`lib\crt`；
- `bin\x86\oacr\`（OACR 静态分析包装器）。

### 3.3 `build-native.cmd` 用法

```cmd
scripts\wdk\build-native.cmd <project-dir> [x86|x64] [WIN7|WXP]
```

- 项目目录里要有 `sources` + `makefile` 和源文件。
- WDK 根目录查找顺序：`%WDK_ROOT%` → `C:\WinDDK\7600.16385.1` → `<repo>\tools\wdk\7600.16385.1`。
- 脚本在调用 `setenv.bat` 之前，把项目目录解析成绝对路径（`setenv.bat` 会 `cd /d` 到 WDK 根）；并传入 `no_oacr` 禁用 OACR（理由见 3.5）。
- 固定执行 `build /g /w`；要加参数可设置环境变量 `WDK_BUILD_ARGS`（例如 `/c`、`/f`）。
- 构建输出：

  | 目标 | 输出目录 |
  | --- | --- |
  | x86 + WIN7 | `objfre_win7_x86\i386\` |
  | x64 + WIN7 | `objfre_win7_amd64\amd64\` |

### 3.4 最小示例 `samples/native-smoke`

`main.c`：

```c
#include <windows.h>

int __cdecl main(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    return 42;
}
```

`sources`：

```
TARGETNAME=native-smoke
TARGETTYPE=PROGRAM
UMTYPE=nt

MINWIN_SDK_LIB_PATH=$(SDK_LIB_PATH)

SOURCES=main.c

TARGETLIBS= \
$(DDK_LIB_PATH)\ntdll.lib \
$(DDK_LIB_PATH)\nt.lib

USE_NTDLL=1
```

要点：

- 加 `MINWIN_SDK_LIB_PATH=$(SDK_LIB_PATH)`，否则在 WDK 7.1.0 里会报 `don't know how to make '\nt.lib'`（NativeShell 也是这么写的）。
- 把 `TARGETLIBS` 的续行写成顶格，不要在行首加空格。
- 必须写 `int __cdecl main(...)`：WDK 的默认编译选项带 `/WX`，普通 `main` 会触发 C4007（"must be '__cdecl'"）而被当作错误。
- 不需要自己写 `NtProcessStartup`；WDK 的 `nt.lib` 提供启动代码并调用 `main`（返回值经 `NtTerminateProcess` 成为退出码）。

构建后的 PE 检查（x86）：

```
14C machine (x86)
... entry point ... _NtProcessStartup@4
1 subsystem (Native)
imports: ntdll.dll
```

### 3.5 踩过的坑（WDK 7.1.0）

1. **`setenv.bat` 的路径参数不能加引号**。批处理 `%1` 会保留引号，`setenv.bat` 里的 `IF "%BASEDIR:~-1%"=="\"` 之类的判断会因此变成语法错误（本机看到 `命令语法不正确`）。所以 WDK 根路径必须**不含空格**且以无引号形式传入：
   ```cmd
   call C:\WinDDK\7600.16385.1\bin\setenv.bat C:\WinDDK\7600.16385.1 fre x86 WIN7
   ```
   `build-native.cmd` 会检查路径是否含空格并报错，不会静默失败。
2. **x86 + WXP 缺少 native 库**：`lib\wxp\i386` 里没有 `ntdll.lib` / `nt.lib`，`build` 会在第二步链接时失败（NativeShell 的 CI 恰好用了 `x86 WXP`，但其 Actions 从未运行）。统一用 `WIN7`（x86/x64 都行）。
3. **OACR 需要写 `HKCU\Software\Microsoft\OACR`**。在受限环境（如本机 DSH 沙箱）下 OACR 会报
   `Cannot open or create registry key 'HKCU\Software\Microsoft\OACR\...'`，构建失败。另外注意：如果 OACR 包装器根本不存在，`build` 可能仍然报 `1 executable built` 却什么都没产出（本机遇到过）。最稳做法是给 `setenv.bat` 传 `no_oacr`，让构建直接用真正的 `cl.exe`。`build-native.cmd` 已经这样处理。
4. **路径解析时机**：`setenv.bat` 会 `cd /d <WDK>`，所以在调用它之前要把项目目录转成绝对路径；否则相对路径会在 WDK 根下找不到。
5. **`build` 的状态缓存**在 WDK 根（`build.dat`）和源目录（`objfre_*`、`buildfre_*.log`）里；改完 `sources` 后强制重编可删 `objfre_*` 或加 `/f`。
6. **控制台代码页 936**：本机 PowerShell 默认 GBK，`build` 的英文输出一般无碍，但中文错误信息在混合输出时可能乱码。需要时 `chcp 65001`。
7. **旧编译器**：`cl` 是 Visual C++ 9.0（VS2008 SP1 时代，15.00.30729.207）。它可以编译 C，但别指望现代 C++ 特性（C++11 及以后）。写 C 够用；要用新语言特性请走路线 B。
8. **从 DSH 工作区移出的 WDK 会带着沙箱 ACL / Low integrity 标签**：DSH 的 Windows 沙箱会给工作区文件打上自定义 SID 与 `Low Mandatory Level`。把解包好的 WDK 直接移动到 `C:\WinDDK` 后这些标签还在，实测从这种文件启动的 `nmake` 会把子进程也带成 Low 完整性，无法在 Medium 目录里创建临时文件，`build` 报 `U1054: cannot create inline file 'C:\Users\...\Temp'`。解决：用 `robocopy` 默认模式（`/COPY:DAT`，不带 `/COPY:S`）把树复制到新目录以获得正常 ACL，再替换旧目录；或重置该树的 ACL/完整性标签。

## 4. 现代 MSVC 路线（推荐写新代码时用）

VS 2022 / VS 2026 的 MSVC + Windows SDK 10 已经能直接产出 Native 子系统程序：SDK 的 `Lib\<ver>\um\<arch>\` 里同时有 `ntdll.lib` 和 `nt.lib`（后者包含 Native 启动代码），头文件里也有 `winternl.h`。

### 4.1 命令行配方

以 `samples/native-smoke` 为例（`build-modern.cmd` 已封装）：

```cmd
:: 先进入 VS 开发者环境（对应架构；下面以本机 VS 2026 为例）
"C:\Program Files\Microsoft Visual Studio\18\Community\Common7\Tools\VsDevCmd.bat" -arch=amd64 -host_arch=amd64

cl /nologo /c /GS- /O1 /W3 /WX /DNDEBUG main.c crt-stubs.c

link /nologo /SUBSYSTEM:NATIVE /NODEFAULTLIB /MACHINE:X64 ^
     /ENTRY:NtProcessStartup main.obj crt-stubs.obj nt.lib ntdll.lib ^
     /OUT:native-smoke.exe
```

VS 2022 环境把上面的 `VsDevCmd.bat` 路径换成 `C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\Tools\VsDevCmd.bat` 即可（本机 VS 2022 17.14 / MSVC 14.44 也验证过）。

- x64：入口 `/ENTRY:NtProcessStartup`。
- x86：SDK 的 `nt.lib` 里是 stdcall 装饰名 `_NtProcessStartup@4`，**link 的 `/ENTRY` 要写 `NtProcessStartup@4`**（link 自己补下划线；写 `_NtProcessStartup@4` 会变成找 `__NtProcessStartup@4` 而失败）。编译要用 x86 的 `cl`。
- `/NODEFAULTLIB` + 显式 `nt.lib ntdll.lib`：不拉 CRT，导入表仍只有 `ntdll.dll`。
- `crt-stubs.c` 提供 `isspace` 和 `__security_init_cookie`：SDK 版 `nt.lib` 的启动对象引用了它们（解析命令行、初始化 cookie），而 `/NODEFAULTLIB` 下没人提供。由于用 `/GS-` 编译，cookie 初始化写成空函数即可。**如果自己开启 `/GS`，必须提供真正的 cookie 初始化**。
- 也可以不用 `nt.lib`：自己实现 `void NTAPI NtProcessStartup(PPEB Peb)`，从 `PEB->ProcessParameters` 解析命令行，然后只链 `ntdll.lib`。这样连 `crt-stubs.c` 都不需要。[WinNative 的 BuildANativeEXE.md](https://github.com/BlueSkeye/WinNative/blob/main/BuildANativeEXE.md) 推荐的就是这种写法（VS 2022 项目属性：Subsystem=Native、附加依赖只加 `ntdll.lib`、忽略所有默认库、`/GS-`、禁用 C++ 异常）。

### 4.2 VS 2022 / VS 2026 GUI 项目属性（WinNative 版）

- 常规：配置类型 Application (.exe)、平台工具集 v143（VS 2022）或 v145（VS 2026）、Windows SDK 10.0（最新）。
- 链接器 → 系统 → 子系统：`Native (/SUBSYSTEM:NATIVE)`。
- 链接器 → 输入 → 附加依赖项：`ntdll.lib`；忽略所有默认库：`/NODEFAULTLIB`。
- C/C++ → 代码生成：安全检查 `/GS-`、运行库 `/MT`（或不用 CRT）、C++ 异常：否。
- 入口：`NtProcessStartup(PPEB)`（若不用 `nt.lib`）。

### 4.3 头文件：别只靠 `winternl.h`

Windows SDK 的 `winternl.h` 只声明了少量 Native API（`NtQueryInformationProcess` 等）和基本类型。完整开发需要：

- [phnt](https://github.com/winsiderss/phnt)（多个工具/项目在用，包含全面的 `Nt*`/`Rtl*` 原型与结构）；
- [WinNative 的 Includes](https://github.com/BlueSkeye/WinNative/tree/main/Includes)（`NtDll.h` 等）；
- NativeShell 自带的 TinyKRNL `ndk/`（仅作参考；许可证与 LGPL 仓库一致，复制前请确认）。

许可证各不相同，引入到本仓库前请核对。

NativeShell 用 VS 2022 / VS 2026 的 MSVC 重新编译的实验与结果见第 7 节。

## 5. Native Mode 程序的运行与测试

### 5.1 只能通过 BootExecute / native 环境启动

Win32 的 `CreateProcess` 会直接拒绝 Native 子系统镜像。NativeShell 的安装方式就是：

1. 把 `native.exe` 复制到 `%SystemRoot%\system32\`；
2. 导入 `add.reg`，把 `BootExecute` 改成 `autocheck autochk *` + `native Hello World!`；
3. 重启，SMSS 在 Win32 子系统前运行它。

**不要在宿主机上随便改 BootExecute**：写错会影响启动流程。请使用虚拟机（Hyper-V / VMware / VirtualBox 等）并保留快照，或使用可回滚的测试系统。卸载时还原 `BootExecute` 为 `autocheck autochk *`（参考 NativeShell 的 `remove.reg`），删除 `system32\native.exe`。

本仓库的 `native-smoke` 只是"返回 42"的构建冒烟程序，不包含 BootExecute 安装脚本；它用于验证工具链产物（Subsystem/入口/导入表），不用于真实运行。

### 5.2 调试

Native 程序在 Win32 下无法启动/附加，通常做法是内核调试：

- 在**虚拟机**里启用调试：`bcdedit /debug on`、`bcdedit /bootdebug on`，按 [WinDbg 内核调试](https://learn.microsoft.com/windows-hardware/drivers/debugger/) 配好调试传输（串口/KDNET 等）；
- 在程序里放 `DbgBreakPoint()` / `int 3`，或用符号在 `ntdll!NtProcessStartup` 下断点；
- 本机已装有新版 WinDbg（Store 应用 `WinDbgX`），但命令行 `cdb`/旧 "Debugging Tools" 不在默认 PATH；VS 自带的调试器对 Native 子系统程序支持有限。

### 5.3 内核/驱动这类场景的边界

本仓库当前工具链面向**用户态 Native 程序（EXE）**。如果要写驱动（`.sys`），需要 WDK 的 KMDF/内核构建环境（通常 WDK 10 + VS 2022），和本文的 `sources`/`build.exe` 体系不是一回事，需要另外配置。

## 6. 与 wsl-native 的关系

本仓库的目标是 "Windows Subsystem for Linux in Native Mode"。如果你打算在 Native Mode 中实现类似 WSL 的功能（启动期 shell、文件/注册表操作、加载 Linux 可执行文件、系统调用转译等），本文这套工具链正好能构建这种"只依赖 ntdll、在 Win32 之前运行"的组件：

- 启动代码、`NtProcessStartup`、无 CRT、只链 `ntdll` 这些限制决定了代码形态；
- 任何 POSIX 风格的 `open/read/write` 都需要自己映射到 `NtCreateFile/NtReadFile/NtWriteFile`；
- `NtDisplayString` 是启动阶段唯一的屏幕输出手段，输入需要直接打开键盘设备；
- 若之后要加载 Linux ELF，需要 ELF loader、地址空间/线程创建（`NtCreateSection` / `NtCreateThreadEx`）、syscall 翻译等，这些都能在 Native Mode 下用同一套头文件/库完成。

（当前仓库尚处于环境准备阶段；`samples/native-smoke` 只是工具链冒烟程序，不是项目实现。）

## 7. 实验：用新版 MSVC 编译 NativeShell（2026-12-31）

NativeShell 原本用 WDK 7.1.0 自带的 cl 15.00（VC9）编译。实测 VS 2022 Community 17.14 的 MSVC 14.44（v143）与 VS 2026 Community 18.13 的 MSVC 14.52（v145）**都可以**编译它，x86/x64 都能产出 Subsystem=Native、只导入 `ntdll.dll` 的 EXE。下面 7.1–7.4 记录 VS 2022 的完整过程与产物，VS 2026 的追加验证见 7.5。有两种做法：

### 7.1 方案 A：新 `cl` + WDK 7.1.0 头文件/库（源码零修改，推荐）

- 用 VS 2022 开发者环境（`VsDevCmd.bat -arch=amd64` / `-arch=x86`）提供 `cl` 14.44 与 `link`。
- 不采用 PCH，清空 VS 自带的 `INCLUDE`/`LIB` 后用 `/I` 按 WDK 的顺序包含：`inc\ddk`、项目 `ndk`、`inc\api`、`inc\crt`，避免新旧头文件混用。
- 命令行宏与 WDK 构建基本一致：x64 为 `_WIN64 _AMD64_ AMD64`，x86 为 `_X86_=1 i386=1`；另有 `_WIN32_WINNT=0x0601`、`WINVER=0x0601`、`NTDDI_VERSION=0x06010000`、`NT_UP=1`、`NT_INST=0`、`WIN32=100`、`_NT1X_=100`、`WINNT=1`、`WIN32_LEAN_AND_MEAN=1`、`CONDITION_HANDLING=1`、`NDEBUG`、`_DLL=1`、`DEVL=1`、`_WIN32_IE=0x0800`；外加 `WIN32_NO_STATUS`、`NTOS_MODE_USER`（没有 PCH 时必须加到命令行：`ntreg.c` 先包含 `ntreg.h → ntndk.h`，否则 NDK 会走入内核分支并触发 `arch/ketypes.h` 的 `#error "Unknown processor"`）。
- 编译选项：`/TC /GS /O2 /W3 /Zc:wchar_t-`。
- 链接：`/SUBSYSTEM:NATIVE /NODEFAULTLIB /ENTRY:NtProcessStartup`（x86 用 `NtProcessStartup@4`），目标库为 WDK 7.1.0 的 `nt.lib`、`ntdll.lib`、`ntdllp.lib`、`BufferOverflow.lib`。
  - `ntdllp.lib` 是 WDK 为 `USE_NTDLL` 准备的 CRT 导入库；`sprintf`、`_vsnprintf`、`strnlen`、`isspace` 等 CRT 函数实际解析到 ntdll 的兼容导出，WDK 的 `build.exe` 通过 `NTDLL_CRT` 自动链接它。
  - `BufferOverflow.lib` 为 `/GS` 提供 cookie 与失败处理，只依赖 ntdll 的 `Rtl*`，不会引入 `kernel32`。
- 新版 cl 的 `/GS` 比老编译器多引用 `__report_rangecheckfailure`（WDK 7 的库里没有）：补一个 `__debugbreak(); for(;;){}` 的 stub 即可。
- 结果（`/GS /O2`）：x86 20,992 B、x64 25,600 B；Subsystem=Native，导入仅 ntdll。若改 `/GS-`，去掉 `BufferOverflow.lib`、补 `__security_init_cookie` 空 stub，得到 x86 19,968 B、x64 24,064 B。
- 该方案不需要改动 NativeShell 源码/NDK，也不使用 `build.exe`；脚本直接调用 `cl`/`link` 并手工列出 11 个 `.c` 文件。

### 7.2 方案 B：新 `cl` + 纯 Windows SDK 10.0.26100（不用 WDK 7）

也可以只用 VS 2022 + Windows SDK，但需要几处编译兼容修改：

1. **NDK 与现代 `winnt.h` 冲突**：`ndk/rtltypes.h` 重新定义了现代 `winnt.h` 已有的 `EXCEPTION_UNWINDING`、`EXCEPTION_EXIT_UNWIND`、`EXCEPTION_STACK_INVALID`、`EXCEPTION_UNWIND`、`EXCEPTION_COLLIDED_UNWIND` 宏（值也不同：NDK 的 COLLIDED 是 0x20，现代是 0x40）以及 `_EXCEPTION_REGISTRATION_RECORD`。用 `#if !defined(NDK_COMPAT_MODERN_WINNT)` 包住这些块，并在编译时定义 `NDK_COMPAT_MODERN_WINNT` 即可（`dist-msvc/patches/rtltypes.h.modern-winnt.patch`）。
2. **旧式 `swprintf`**：`file.c` 有 4 处 `swprintf(buf, fmt, ...)`（旧 CRT 没有长度参数）；现代 `<stdio.h>` 的签名是 `swprintf(wchar_t *, size_t, const wchar_t *, ...)`，会报 C2198 或按错误参数编译。改为 `swprintf_s(buf, ARRAYSIZE(buf), fmt, ...)`（ntdll 同样导出 `swprintf_s`）。
3. **`_NO_CRT_STDIO_INLINE`**：现代 UCRT 头文件把 `sprintf`/`_vsnprintf`/`swprintf_s` 实现成内联包装器，调用 `ucrtbase` 的 `__stdio_common_vsprintf`/`__stdio_common_vswprintf_s`；Native Mode 没有加载 `ucrtbase`，链接会缺这两个符号。定义 `_NO_CRT_STDIO_INLINE` 后它们变成普通导入声明，链接到 ntdll 的同名兼容导出。
4. **ntdll 导入库**：SDK 的 `ntdll.lib` 不包含全部 CRT 兼容导出（例如 `isspace`）。用 `dumpbin /exports ntdll.dll` + `lib /def:...` 生成一份包含 ntdll 全部导出的导入库（本机 x64 2522 个、x86 2523 个）。x64 用它 + SDK 的 `um\x64\nt.lib` 即可；x86 还要链 SDK 的 `um\x86\ntdll.lib`，因为它提供 stdcall 装饰名的 Native API 导入别名（`__imp__RtlAllocateHeap@12` 等）。
5. **启动库**：用 SDK 的 `nt.lib`（`NtProcessStartup` 启动、调用 `main`），配 `/GS-` 并补 `__security_init_cookie` 空 stub；也可以不用它、自己写 `NtProcessStartup(PPEB)`（见第 4 节）。

- 结果（`/GS- /O2`）：x86 19,968 B、x64 24,064 B；Subsystem=Native，导入仅 ntdll。
- 仍属实验：上游 `sources`/`build.exe` 不支持这条路线；补丁只作用在构建副本上。

### 7.3 产物与验证

本机实验产物在 `reference/NativeShell/dist-msvc/`（`reference/` 被 git 忽略）；方案 A 也可以直接用 7.4 的脚本重新构建到 `out-msvc/`：

- `NativeShell-msvc2022-wdkheaders-x86.exe`（20,992 B）/ `...-x64.exe`（25,600 B）：方案 A，`/GS`；
- `NativeShell-msvc2022-modernsdk-x86.exe`（19,968 B）/ `...-x64.exe`（24,064 B）：方案 B，`/GS-`；
- `patches/`：`rtltypes.h.modern-winnt.patch`、`file.c.swprintf.patch`、`stub_cookie.c`、`stub_gs.c`；`SHA256SUMS.txt`。

验证：四个产物均 `Subsystem=Native (1)`、只导入 `ntdll.dll`，入口为 `NtProcessStartup` / `NtProcessStartup@4`；导入符号逐个对照当前系统的 ntdll 导出（x64 查 `System32`，x86 查 `SysWOW64`）全部存在。方案 B（`/GS-`）的导入表比 WDK 构建少了 `RtlCaptureContext`/`RtlLookupFunctionEntry`/`RtlUnhandledExceptionFilter`/`RtlVirtualUnwind`（`/GS` 失败处理相关）和 `swprintf`，多了 `strlen`/`wcscpy`/`wcslen` 与 `swprintf_s`；不影响 Native 子系统属性。无论哪种方案，都仍然不能从 Win32 启动，运行测试仍只能用 BootExecute/虚拟机（第 5 节）。

### 7.4 可复用脚本

方案 A 已做成仓库脚本：

- `scripts\msvc\build-nativeshell.ps1`（PowerShell 5.1 / 7 均可用）和 `scripts\msvc\build-nativeshell.cmd`（转发包装）。
- 默认构建 `reference\NativeShell` 的 x86 + x64，产物在 `reference\NativeShell\out-msvc\<arch>\native.exe`；`scripts\msvc\stub-rangecheck.c` 提供新版 cl `/GS` 需要的 `__report_rangecheckfailure`。
- 用法：

  ```powershell
  pwsh scripts\msvc\build-nativeshell.ps1                 # x86 + x64（默认）
  pwsh scripts\msvc\build-nativeshell.ps1 -Architecture x64
  cmd /c scripts\msvc\build-nativeshell.cmd -Architecture x86
  ```

  参数：`-Architecture x86|x64|all`（默认 `all`）、`-ProjectDir <NativeShell 目录>`、`-BuildDir <构建根目录>`（输出到 `<BuildDir>\<arch>\`）。
- 脚本做的事：解析 `sources` 里的 `TARGETNAME`/`SOURCES`（支持续行）；要求源文件是 `.c`；如果项目里有 `ndk\` 会自动加入 include；调用 `VsDevCmd.bat` 并清空 `INCLUDE`/`LIB`，用 WDK 7 的 include 与库编译/链接（`/GS /O2`）；最后检查 PE 头 `Subsystem=Native (1)`。每次构建先清掉输出目录里的 `*.obj` 做全量编译，并生成 `build-msvc-<arch>.cmd` 保留实际命令行。
- 依赖：Visual Studio 2022 或更新版本（vswhere 取最新安装；本机当前为 VS 2026；VS 2022 仍可用）、WDK 7.1.0（`WDK_ROOT` → `C:\WinDDK\7600.16385.1` → `<repo>\tools\wdk\7600.16385.1`）。
- 脚本只实现方案 A；方案 B 仍按 7.2 手工/补丁执行。

### 7.5 VS 2026 追加验证（2026-12-31）

随后本机安装了 Visual Studio Community 2026（18.13.12514.329，安装目录 `C:\Program Files\Microsoft Visual Studio\18\Community`；MSVC 14.52.37025，`cl` 19.52.37032，平台工具集 v145）。`VsDevCmd.bat` 默认选择 Windows SDK 10.0.28000.0。VS 2022（17.14 / MSVC 14.44）仍保留。

| 构建 | 结果 |
| --- | --- |
| NativeShell（`scripts\msvc\build-nativeshell.ps1`，方案 A，`/GS`） | ✅ x86 20,992 B、x64 25,088 B；Subsystem=Native，导入仅 ntdll；`vswhere -latest` 自动选中 VS 2026 |
| `native-smoke`（`build-modern.cmd`，纯 Windows SDK，`/GS-`） | ✅ x86 3,072 B、x64 3,584 B；Subsystem=Native，导入仅 ntdll；使用 Windows SDK 10.0.28000.0 |

- 两套路线 x86/x64 的导入符号逐个对照本机 ntdll 导出（x64 查 `System32`，x86 查 `SysWOW64`），全部存在。
- NativeShell 的已知警告（C4005/C4101/C4267）与 VS 2022 时相同，没有错误；x64 产物比 VS 2022 构建小 512 B，属于编译器版本差异。
- 本次没有用 VS 2026 重跑 7.2 的方案 B（NativeShell + 纯 SDK 补丁）；纯 SDK 路线由 `native-smoke` 验证。

## 8. 参考资料

- [Inside Native Applications — Mark Russinovich（Sysinternals）](https://learn.microsoft.com/en-us/sysinternals/resources/inside-native-applications)
- [amdf/NativeShell](https://github.com/amdf/NativeShell)（BUILD 环境、BootExecute、add.reg）
- [BlueSkeye/WinNative](https://github.com/BlueSkeye/WinNative)（VS 2022 构建 Native EXE、`NtProcessStartup(PPEB)`、头文件）
- [winsiderss/phnt](https://github.com/winsiderss/phnt)（Native API 头文件）
- [Windows Driver Kit 7.1.0 下载页](https://www.microsoft.com/en-us/download/details.aspx?id=11800)
- [Native Application 开发详解（中文）](https://www.cnblogs.com/BoyXiao/archive/2011/09/21/2183059.html)
- [WDK "Build" tool 的 `sources`/`makefile` 语法](https://learn.microsoft.com/en-us/windows-hardware/drivers/develop/)（WDK 7 时代的 legacy build 系统）
- `NativeShell/build.yml`、`NativeShell/sources`、`NativeShell/install/add.reg`（本地 `reference/NativeShell`）

## 附录：本机验证记录（2026-12-28）

> 2026-12-31 更新：本机后来安装了 Visual Studio Community 2026（18.13 / MSVC 14.52）与 Windows SDK 10.0.28000.0；VS 2022 仍保留。追加验证见 7.5。

环境：Windows 10 Pro 26H2（build 26300.10251，x64）；未提权（标准 token，无管理员权限）；PowerShell 7.6.11。

已安装/可用的相关组件：

- Visual Studio Community 2022 17.14.31（MSVC 14.44.35207），C++ x64/x86、CMake、ASan 组件；
- Windows SDK 10.0.26100.0（含 `ntdll.lib`、`nt.lib`）；
- CMake 4.3.0-rc1（系统）与 3.31.6（VS 自带）；Ninja 1.12.1（VS 自带，随开发者环境进入 PATH）；
- WinDbg（`WinDbgX`）；Git 2.53；Python 3.14.6；dotnet 9.0.313；Node 24.12.0。

验证结果：

| 构建 | 结果 |
| --- | --- |
| NativeShell x86（`fre x86 WIN7`） | ✅ `native.exe` 18,944 B，Subsystem=Native，导入仅 ntdll |
| NativeShell x64（`fre x64 WIN7`） | ✅ `native.exe` 23,040 B，Subsystem=Native，导入仅 ntdll |
| 本仓库 `native-smoke` x86 / x64（WDK WIN7） | ✅ 3,584 B / 5,120 B，Subsystem=Native |
| 本仓库 `native-smoke` x64 / x86（现代 MSVC） | ✅ Subsystem=Native，导入仅 ntdll |
| `fre x86 WXP` | ❌ 缺 `lib\wxp\i386\{ntdll.lib,nt.lib}` |
| 从 Win32 启动 Native EXE | ❌ 系统报 "此应用程序无法在 Win32 模式下运行" |
| 直接用 `msiexec /a` 解包 MSI | ❌ 0x80070005（受限 token 下连不上 Installer 服务），改用 LessMSI |
| OACR 启用构建 | ❌ 无法写 `HKCU\Software\Microsoft\OACR`；统一用 `no_oacr` |

DSH 环境备注：本机 DSH 的 Windows 沙箱里，PowerShell 的 Schannel HTTPS 与系统 `curl` 会因 `AcquireCredentialsHandle` 失败而报 SSL 错，所以 `download-wdk.py` 和 `setup-wdk.ps1` 的下载均走 Python 的 OpenSSL 链路；文件写入曾限制在仓库工作区，因此最初把 WDK 解包在 `tools\wdk\`，之后会话文件权限放开，已将 WDK 树、ISO 与 LessMSI 移到 `C:\WinDDK\`（脚本优先使用该位置）。
