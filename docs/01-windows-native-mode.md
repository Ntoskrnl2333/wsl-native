# Windows Native Mode 入门

## 1. 什么是 Native 程序

Windows 的用户态程序通常位于某个环境子系统里，最常见的是 Win32：

```
应用 → kernel32.dll / advapi32.dll / user32.dll → ntdll.dll → ntoskrnl.exe
```

Native 程序（Native NT application）跳过 Win32 层，直接使用 `ntdll.dll` 导出的 Native API：

```
native-starter.exe → ntdll.dll → ntoskrnl.exe
```

它的 PE 头具有这些特征：

- `Subsystem = IMAGE_SUBSYSTEM_NATIVE (1)`；
- 入口点是 `NtProcessStartup`（x86 上为修饰后的 `_NtProcessStartup@4`）；
- 导入表只有 `ntdll.dll`（以及静态链接进自身的代码）。

系统自带的 Native 程序包括 `smss.exe`、`csrss.exe`、`autochk.exe` 等。NativeShell、WinNative 是社区中的 Native 程序。

## 2. 启动阶段与 BootExecute

```
winload → Windows 内核 → smss.exe
                             ├─ 读取 Session Manager\BootExecute
                             ├─ 依次执行 BootExecute 条目（默认 autocheck autochk *）
                             ├─ 启动 Win32 子系统（csrss、wininit、services、...）
                             └─ 登录界面
```

`BootExecute` 位于：

```
HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\BootExecute
```

它是 `REG_MULTI_SZ`，默认值是 `autocheck autochk *`。`smss.exe` 会逐条执行它。条目以可执行文件名（或路径）开头，后面的内容作为命令行参数传给程序；只写文件名时通常从系统目录（`System32`）匹配，NativeShell 的 `add.reg` 就是这样做的。条目中的参数最终会出现在程序的 `argv` 里。

在 Win32 启动之前，kernel32/user32 等 DLL 和 Win32 子系统尚未就绪，所以 BootExecute 阶段的程序只能依赖 ntdll 和静态链接进自身的代码。这就是为什么不能在这里调用 `CreateFile`、`RegOpenKeyEx`、`printf` 等。

> 修改 `BootExecute` 会改变启动行为，写错或程序挂住可能导致系统无法正常启动。**只在虚拟机里测试，并先创建快照**。步骤见 [04-debugging-and-testing.md](04-debugging-and-testing.md)。

## 3. 本模板的程序模型

本模板用 WDK 7.1.0 的 `nt.lib` 提供启动代码：

1. PE 入口是 `NtProcessStartup`（来自 `nt.lib`）；
2. 启动代码整理进程参数（命令行、环境等），然后调用 `main(argc, argv, envp, debugflag)`；
3. `main` 的返回值作为状态传给 `NtTerminateProcess`，进程结束；
4. 控制权回到 `smss.exe`，启动流程继续。

因此你可以像写普通 C 程序一样写 `main`，不需要自己解析 PEB。模板里的 `main` 是 `__cdecl int main(int argc, char **argv)`；如果不需要环境变量，两个参数就够了。

入口也可以自己写（`NtProcessStartup(PPEB)`），但那就得自己处理 PEB、命令行和环境；这不是本模板的默认路径。

本模板的程序行为：

- 通过 `NtDisplayString` 向**启动屏幕**输出（`NativePrintf` 封装）；
- 打印命令行参数；
- 停留 5 秒后返回（`STARTER_BOOT_DELAY_SECONDS`，仅为了能在启动画面上看到输出）；
- 没有控制台、窗口或 Win32 日志。

## 4. 可用 API 与约束

- **唯一的外部 DLL 是 `ntdll.dll`**。它提供 `Nt*` / `Zw*`（系统调用入口）和 `Rtl*`（用户态辅助函数）；其中 `Zw*` 与 `Nt*` 在用户态通常指向同一组服务。
- **没有 Win32 API**：`CreateFile`、`RegOpenKeyEx`、`CreateProcess`、`WriteConsole` 都不可用，对应的是 `NtCreateFile`、`NtOpenKey`、`RtlCreateUserProcess`/`NtCreateUserProcess`、`NtDisplayString` 等。
- **没有完整 C 运行时**：可以链接 ntdll 导出的少数老式 CRT 符号（如 `_vsnprintf`、`sprintf`、`isspace`、`memcpy`）；`printf`、`malloc`、`free`、`stdio` 文件流等不可用（`ntdll.dll` 不导出它们）。内存使用 `RtlCreateHeap` / `RtlAllocateHeap`，详见 [03-code-guide.md](03-code-guide.md)。
- **仍运行在用户态**：Native 程序不是内核驱动（`.sys`），不要用内核模式 API。
- **启动阶段权限**：BootExecute 程序运行在早期启动环境中，通常是 SYSTEM 权限且没有 Win32 安全界面；它可以访问文件系统/注册表等，但不要用普通应用的安全假设来设计它。
- **不能从 Win32 启动**：`CreateProcess`（或双击）启动 Native 映像会得到“此应用程序无法在 Win32 模式下运行”。它需要由 `smss.exe`（BootExecute）或其他 Native 进程启动。
- **没有控制台、没有窗口、没有标准输入输出**。调试输出需要启动屏幕、文件日志或内核调试器。

## 5. 与其他技术的区别

| 名称 | 是否 Native 程序 |
| --- | --- |
| 普通 Win32 程序（`Subsystem=Windows`） | 否 |
| 内核驱动（`.sys`，`Subsystem=Native` 但运行在内核模式） | 否（模板不涉及） |
| WSL / 虚拟机中的 Linux 程序 | 否 |
| .NET Native AOT / 原生编译的托管程序 | 否（仍在 Win32 上运行） |
| 使用 MSVC、GCC 等任意编译器但链接成 `Subsystem=Native`、只依赖 ntdll 的程序 | 是（关键在链接结果，而不是编译器） |

## 6. 什么时候值得用

适合：

- 必须在 Win32 启动之前运行的工具：磁盘/文件系统检查、启动期 shell、恢复工具；
- 需要直接使用 Native API、绕开 Win32 行为或想学习 NT 内部的程序；
- 想要高度自包含、导入表极小的程序（例如 NativeShell 这样的 Native shell）。

不适合：

- 普通桌面工具、服务、控制台程序：Win32 工具链、调试器和库更成熟；
- 需要复杂 UI、网络、COM、注册表通知、 Win32 线程池等设施的项目；
- 没有虚拟机或内核调试手段的环境。

Native 程序的开发成本主要来自运行环境：不能在本机直接运行，没有控制台，默认没有完整 CRT。本模板把这些入门障碍尽量降到最低，并给出调试路径。

## 7. 术语

- **Native API**：`ntdll.dll` 导出的 `Nt*` / `Zw*` / `Rtl*` 等接口。
- **NTSTATUS**：Native API 的 32 位返回码；`STATUS_SUCCESS` 为 0，`>= 0` 通常表示成功。
- **UNICODE_STRING**：带长度和缓冲区的 UTF-16 字符串结构，Native API 的字符串参数通常使用它。
- **PEB**：进程环境块，保存命令行、环境、模块列表等信息。
- **BootExecute**：`Session Manager` 下由 `smss.exe` 执行的启动程序列表。
- **启动屏幕**：Win32 启动前的图形/文本显示阶段；`NtDisplayString` 的输出出现在这里。
- **Native-shell**：以 Native 程序形式实现的 shell，例如 NativeShell。
