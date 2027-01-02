# 参考资料

## 概念与运行机制

- [Inside Native Applications — Mark Russinovich（Sysinternals）](https://learn.microsoft.com/en-us/sysinternals/resources/inside-native-applications)：Native 程序、`NtProcessStartup`、`BootExecute` 的经典介绍。
- [Windows Internals 页面](https://learn.microsoft.com/sysinternals/resources/windows-internals)：Windows 启动流程、进程/内存/注册表等内部机制的延伸阅读。
- [Native Application 开发详解（中文）](https://www.cnblogs.com/BoyXiao/archive/2011/09/21/2183059.html)：中文的 Native 程序开发/逆向分析文章。

## 示例项目与 Native API 头文件

- [amdf/NativeShell](https://github.com/amdf/NativeShell)：运行在 `BootExecute` 阶段的 Native shell；包含 `sources`/WDK 构建、`BootExecute` 注册表示例（`install/add.reg`）、键盘输入、进程/文件/注册表实现等。**本仓库的模板项目从它的工程经验中受益，但代码是独立的。**
- [BlueSkeye/WinNative](https://github.com/BlueSkeye/WinNative)：使用 VS 2022 构建 Native EXE 的示例，包含头文件和 `NtProcessStartup(PPEB)` 用法。
- [winsiderss/phnt](https://github.com/winsiderss/phnt)：社区维护的完整 NT API 头文件集，推荐需要大量 Native API 时使用。请阅读它的许可证与版本/宏说明。
- [NativeShell 的 NDK](https://github.com/amdf/NativeShell/tree/master/ndk)（TinyKRNL NDK 衍生）：NativeShell 使用的头文件；许可证与 re-licensing 条款请以项目说明为准。

## 工具链

- [Windows Driver Kit 7.1.0 下载页](https://www.microsoft.com/en-us/download/details.aspx?id=11800)：`nt.lib`、`ntdll.lib`、`ntdllp.lib`、`BufferOverflow.lib` 和 WDK 7 头文件。
- [WDK 的 Build 工具文档](https://learn.microsoft.com/en-us/windows-hardware/drivers/develop/)：`sources`/`makefile` 旧构建系统；本模板默认不用，但在 [02-toolchain-and-build.md](02-toolchain-and-build.md) 第 5 节有兼容性说明。
- [WinDbg 文档](https://learn.microsoft.com/windows-hardware/drivers/debugger/)：内核/启动调试、符号路径。
- [BCDEdit 命令行选项](https://learn.microsoft.com/windows-hardware/drivers/devtest/bcdedit--set)：`/debug`、`/bootdebug`、`/dbgsettings` 等。

## 备注

- 本文档中的链接内容可能随时间变化；WDK 7.1.0、WinDbg、phnt 的用法请以对应项目/文档的当前版本为准。
- Native API 多数没有官方文档，代码中应优先参考头文件、示例项目，并在目标 Windows 版本上实测。
