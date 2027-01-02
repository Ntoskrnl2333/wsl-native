# 工具链与构建

## 1. 工具链选择

本模板默认使用：

- **编译器/链接器**：Visual Studio 自带的 `cl.exe` / `link.exe`（`vswhere` 找到的最新安装）；
- **头文件和库**：WDK 7.1.0 的 `inc\ddk`、`inc\api`、`inc\crt` 和 `lib\win7\<arch>`。

也就是说，用较新的 MSVC 编译器，配合 WDK 7.1.0 的头文件和库。这样做的好处：

- 可以使用现代 MSVC 的 C 编译器、优化器和调试信息；
- 继续使用 WDK 7.1.0 的 Native 启动代码（`nt.lib`）和 CRT 兼容导入库（`ntdllp.lib`）；
- 不需要改动源码或引入旧 NDK。

构建时脚本会清空 `INCLUDE` / `LIB`，只保留显式传入的 WDK 路径，避免混入 Visual Studio 自带 Windows SDK 的现代头文件。

> 如果以后想完全改用现代 Windows SDK 头文件（不依赖 WDK 7.1.0），需要自行处理旧 NDK、`swprintf`、生成 ntdll 导入库等问题。这是一条独立路线，不在本模板范围内。

## 2. 依赖

### Visual Studio

- 需要带 **MSVC C++ 生成工具** 的 Visual Studio（2022 或更新版本）。
- 脚本用 `vswhere.exe`（`%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe`）查找最新安装，并要求组件 `Microsoft.VisualStudio.Component.VC.Tools.x86.x64`。
- 如果需要固定某个版本，构建时加 `-VsInstallPath <VS安装目录>`，例如 `pwsh scripts\build.ps1 -VsInstallPath 'C:\Program Files\Microsoft Visual Studio\2022\Community'`；也可以修改脚本里的 `vswhere` 参数。

### WDK 7.1.0

脚本按以下顺序查找：

1. 环境变量 `WDK_ROOT`；
2. `C:\WinDDK\7600.16385.1`；
3. `<项目目录>\tools\wdk\7600.16385.1`。

可用的 WDK 目录至少要有：

```
bin\setenv.bat
inc\api\winnt.h
inc\crt\stdio.h
inc\ddk\
lib\win7\i386\{nt.lib,ntdll.lib,ntdllp.lib,BufferOverflow.lib}
lib\win7\amd64\{nt.lib,ntdll.lib,ntdllp.lib,BufferOverflow.lib}
```

WDK 7.1.0 的官方 ISO 见 [参考资料](06-references.md)。如果丢失，可以重新下载；`wsl-native` 仓库的 `scripts\wdk\` 下有免管理员解包脚本（`setup-wdk.ps1`）和 ISO 下载脚本（`download-wdk.py`）。

不需要安装 Windows SDK 或使用 Win32 库。

## 3. 构建脚本

```powershell
# 默认：x86 + x64
pwsh scripts\build.ps1

# 单个架构
pwsh scripts\build.ps1 -Architecture x64
pwsh scripts\build.ps1 -Architecture x86

# 自定义输出名或构建根目录
pwsh scripts\build.ps1 -TargetName my-native-app -BuildDir out
```

参数：

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `-Architecture` | `all` | `x86`、`x64` 或 `all` |
| `-TargetName` | 项目目录名 | 输出 exe 的基本名 |
| `-BuildDir` | `<项目>\build` | 构建根目录；产物在 `<BuildDir>\<arch>\` |
| `-VsInstallPath` | vswhere 找到的最新安装 | 指定 Visual Studio 安装目录（例如固定使用 VS 2022） |

也可以：

- 在 cmd 里运行 `build.cmd -Architecture x64`；
- 在 VS Code 里运行任务 `native: build (x86 + x64)` 或 `native: build (x64)`；
- 在 Windows PowerShell 5.1 下直接运行脚本（脚本没有用 PowerShell 7 专有语法）。

### 脚本做了什么

对每个架构：

1. 收集 `src\` 顶层的 `*.c`（按文件名排序）；
2. 调用 `VsDevCmd.bat`，清空 `INCLUDE` / `LIB`；
3. 用 `/c` 编译所有源文件，外加 `scripts\stub-rangecheck.c`；
4. 链接为 Native 子系统程序；
5. 检查 PE `Subsystem = 1`；
6. 用 `dumpbin /imports` 检查导入表，只允许 `ntdll.dll`；
7. 输出 exe 和 PDB。

构建目录中会留下：

- `*.obj`：本次编译的对象；
- `build-msvc-<arch>.cmd`：完整的编译和链接命令行（便于复制、排查）；
- `imports.txt`：`dumpbin /imports` 的完整输出；
- `vc140.pdb`：编译器写出的中间 PDB；
- `<name>.exe`、`<name>.pdb`：产物和符号。

每次构建都会先删除目标架构目录里的旧 `*.obj`，所以不会链接到过期的对象文件。

### 编译与链接参数

**编译：**

```
/nologo /c /TC /GS /O2 /W3 /Zi /Zc:wchar_t-
/D_WIN32_WINNT=0x0601 /DWINVER=0x0601 /DNTDDI_VERSION=0x06010000
/D_WIN32_IE=0x0800 /DWIN32_LEAN_AND_MEAN=1 /D_DLL=1 /DNDEBUG
```

| 参数 | 目的 |
| --- | --- |
| `/TC` | 所有源文件按 C 编译 |
| `/GS` | 栈缓冲区安全检查（见下面的 `BufferOverflow.lib` 和 stub） |
| `/O2` | 优化 |
| `/W3` | 警告级别 3 |
| `/Zi` | 生成调试信息（配合 `/DEBUG` 得到 PDB） |
| `/Zc:wchar_t-` | 与 NativeShell / WDK 7 的构建保持一致，避免 `wchar_t` 类型差异 |
| `_WIN32_WINNT=0x0601`、`WINVER=0x0601` | 目标 Windows 7 级别 |
| `NTDDI_VERSION=0x06010000`、`_WIN32_IE=0x0800` | 与 WDK 7 构建相近的版本宏 |
| `WIN32_LEAN_AND_MEAN=1` | 减少头文件引入 |
| `_DLL=1` | 让 WDK 7 的 CRT 头文件按 DLL 导入方式声明函数；库由 `ntdllp.lib` 提供 |
| `NDEBUG` | 关闭 assert 等调试宏 |

架构相关的宏：x64 为 `_WIN64`、`_AMD64_`、`AMD64`；x86 为 `_X86_=1`、`i386=1`。这些与 WDK 构建环境一致。

注意本模板**没有**定义 `WIN32_NO_STATUS` 或 `NTOS_MODE_USER`：

- 不定义 `WIN32_NO_STATUS` 时，`winnt.h` 会定义 `STATUS_*` 常量，本模板代码直接使用 `STATUS_INVALID_PARAMETER` 等；
- 这两个宏是某些 NDK / 头文件集使用的，不是 WDK 用户态构建的通用要求。如果你后来引入 phnt/NDK，再按它们的头文件说明调整。

**包含路径（按顺序）：**

```
<项目>\include
<项目>\src
<WDK>\inc\ddk
<WDK>\inc\api
<WDK>\inc\crt
```

项目头文件优先，然后是 WDK 目录（顺序与 WDK 构建环境相似）。

**链接：**

```
/SUBSYSTEM:NATIVE /NODEFAULTLIB /MACHINE:X64 /ENTRY:NtProcessStartup
/DEBUG /PDB:<output>.pdb
```

x86 的入口是 `NtProcessStartup@4`，机器是 `X86`。

库：

| 库 | 作用 |
| --- | --- |
| `nt.lib` | Native 入口 `NtProcessStartup` 和启动代码（整理参数、调用 `main`、退出） |
| `ntdll.lib` | Native API 的导入库 |
| `ntdllp.lib` | WDK 7 的 Native 进程 CRT 导入库（`_vsnprintf`、`isspace`、`memcpy` 等来自 ntdll 的符号） |
| `BufferOverflow.lib` | `/GS` 的栈 cookie 支持（只使用 ntdll 中的函数） |

`/NODEFAULTLIB` 确保不会意外带上 Win32 库。如果错误地链接了 kernel32 等 DLL，程序在启动阶段会失败；脚本最后的导入表检查会拦住这种情况。

`/DEBUG` + `/Zi` 生成 PDB。生产构建可以去掉 `/Zi` 和 `/DEBUG`，但那会失去本模板默认的调试能力。

### 为什么需要 `stub-rangecheck.c`

新版 MSVC 在 `/GS` 下对某些数组访问会生成对 `__report_rangecheckfailure` 的调用。WDK 7.1.0 的库早于这个符号，链接时会报告未解析。`scripts\stub-rangecheck.c` 提供了这个符号，实现是 `__debugbreak()` 后死循环，因为只有范围检查失败（本不应发生）时才会走到。**不要删除这个文件或从编译列表里移除它**。

## 4. 添加源文件、库和选项

### 源文件与头文件

- 把 `.c` 文件放到 `src\` 顶层，脚本会自动收集。
- 头文件放到 `include\`（或 `src\`，两者都在包含路径中）。
- 目前**不会**递归收集 `src\` 的子目录。如果项目变大需要子目录，修改 `scripts\build.ps1` 里的文件收集逻辑，并确保对象文件名不冲突（脚本已经会对重名对象报错）。
- 源文件必须是 `.c`；模板按 C 编译。若要编译 C++，需要移除 `/TC`，增加 `/EHs-c-`、`/GR-` 等选项，并自行处理 C++ 运行库/异常问题。

### 额外的包含目录和库

编辑 `scripts\build.ps1`：

- `$includeDirs = @(...)`：加入新的包含目录；
- `$requiredLibs = @(...)`：加入新的库；
- `$clFlags` / `$linkArgs`：加入额外编译/链接选项。

注意：Native 程序只能依赖 `ntdll.dll`（以及静态库）。如果加入的库又导入了 kernel32、user32 等，链接虽然可能成功，但启动时会因为找不到这些 DLL 而失败。构建脚本的导入检查只允许 `ntdll.dll`，可以作为一道保护。

### 改输出名

- 默认输出名取项目目录名（把目录 `native-starter` 改名为 `myproj`，输出就是 `myproj.exe`）；
- 或者构建时指定 `-TargetName myproj`。

## 5. 可选：用 WDK 7.1.0 的 `build.exe`

`build.exe` 是 WDK 7 自带的旧构建系统，本模板**默认不使用**它。它的限制是：

- `sources` 里的源文件必须位于项目目录（它不能正确编译 `src\main.c` 这样的子目录路径；我们验证过会报 `don't know how to make ...\main.obj`）；
- 要使用它，需要把 `src\*.c` 和 `include\*.h` 平铺到项目根目录（或另一个扁平目录）。

如果确实需要，可以在一个扁平目录中放：

```text
TARGETNAME=native-starter
TARGETTYPE=PROGRAM
UMTYPE=nt

MINWIN_SDK_LIB_PATH=$(SDK_LIB_PATH)
INCLUDES=$(DDK_INC_PATH);.\include

SOURCES=main.c native_io.c

TARGETLIBS= \
$(DDK_LIB_PATH)\ntdll.lib \
$(DDK_LIB_PATH)\nt.lib

USE_NTDLL=1
```

以及 `makefile`：

```text
!INCLUDE $(NTMAKEENV)\makefile.def
```

然后：

```cmd
call C:\WinDDK\7600.16385.1\bin\setenv.bat C:\WinDDK\7600.16385.1 fre x64 WIN7 no_oacr
build /g /w
```

（`setenv.bat` 的 WDK 路径不要加引号，且不要包含空格；`no_oacr` 用于跳过依赖 HKCU 的 OACR 步骤。）

验证过这份代码在扁平布局下可以用 WDK 的 `build.exe` 编译（使用 WDK 自带的 VC9 编译器）。但日常开发建议使用 `scripts\build.ps1`，它不要求移动源码，并且有现代编译器和更完整的检查。

## 6. 清理

删除 `build\` 目录即可。脚本每次会重新编译所有源文件，不需要单独清理对象。

## 7. 与其他文档的关系

- 运行与调试：见 [04-debugging-and-testing.md](04-debugging-and-testing.md)
- 编译/启动时的常见错误：见 [05-troubleshooting.md](05-troubleshooting.md)
- Native API 的使用：见 [03-code-guide.md](03-code-guide.md)
