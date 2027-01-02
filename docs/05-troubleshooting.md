# 排错与常见坑

## 1. 构建阶段

### 脚本报 `WDK 7.1.0 not found`

- 确认 WDK 7.1.0 已解包，并包含 `inc\api\winnt.h`、`inc\crt\stdio.h`、`inc\ddk\`、`bin\setenv.bat` 和 `lib\win7\<arch>` 下的库；
- 脚本依次查找 `WDK_ROOT`、`C:\WinDDK\7600.16385.1`、`<项目>\tools\wdk\7600.16385.1`；
- 路径里可以有空格（脚本直接调用 cl/link，不需要 `setenv.bat`），但环境变量值要完整。

### 脚本报 `vswhere.exe not found` / `No Visual Studio installation ...`

- 需要安装 Visual Studio 的“使用 C++ 的桌面开发”工作负载（或至少 MSVC C++ 生成工具 x64/x86）；
- 可以用 `-VsInstallPath <VS目录>` 指定某个安装；
- 本机同时有 VS 2022 和 VS 2026，默认会选最新（当前为 VS 2026）。要固定版本就加 `-VsInstallPath`。

### `C1083: Cannot open include file: 'windows.h'`

- WDK 的 `inc\api` 没有找到。检查 WDK 路径，或不要手工覆盖脚本里的 `/I` 路径；
- 脚本会清空 `INCLUDE`，所以不要在外部依赖 Visual Studio 的 Windows SDK 头文件；本模板故意只用 WDK 7 头文件。

### `C2065: 'NTSTATUS' : undeclared identifier` 或 `PUNICODE_STRING` 未知

- WDK 7 的 `windows.h` 不包含 `ntdef.h`。本模板在 `include\native_api.h` 中定义了 `NTSTATUS`、`UNICODE_STRING`、`PCSZ`；不要删除这些定义；
- 如果你引入 phnt/NDK 后删掉了它们，请按新头文件的包含顺序使用。

### `C2011: 'LIST_ENTRY' : struct type redefinition`（或 `_UNICODE_STRING` 等重定义）

- 典型原因是把 WDK 7 的 `ntdef.h` 直接包含在 `windows.h` 之后。后者的 `winnt.h` 已经定义了不少同名结构，WDK 的 `ntdef.h` 又不是为这种顺序设计的；
- 解决：使用本模板的最小类型定义；或者采用 phnt 等自成体系的头文件并按它的说明包含，不要混用两套定义。

### 编译时报很多 `excpt.h` / `winnt.h` 语法错误

- 常见诱因是头文件或注释被破坏（例如 `/* ... Nt*/ ... */` 这种注释里的 `*/` 提前结束了注释），导致后续解析错乱；
- 本模板的注释避开了 `*/` 序列；改注释时注意；
- 如果错误确实来自 WDK 头文件，请先确认没有混入其他头文件集。

### `LNK2001: unresolved external symbol __report_rangecheckfailure`

- 新版 MSVC 的 `/GS` 会为某些数组访问生成这个调用，而 WDK 7.1.0 的库没有这个符号；
- 保留 `scripts\stub-rangecheck.c` 并确保它参与编译（脚本会自动做）。

### `LNK2001: unresolved external symbol __security_check_cookie` / `__security_init_cookie`

- `/GS` 的运行时支持来自 `BufferOverflow.lib`（以及 `nt.lib` 的启动代码）。不要把 `BufferOverflow.lib` 从库列表里删掉；
- 现代 MSVC 运行库（UCRT/VCRUNTIME）或其他 Win32 运行库会引入额外的 DLL 依赖，不要在 Native 程序里使用。

### `LNK2001: unresolved external symbol ...`（`isspace`、`memcpy`、`_chkstk`/`__chkstk` 等）

- 这些通常由 `ntdllp.lib` 或 `BufferOverflow.lib` 提供（经由 ntdll 导出）。检查 `$requiredLibs` 是否仍包含 `ntdll.lib`、`ntdllp.lib`、`BufferOverflow.lib`；
- 如果引入了新的 C 函数，先确认它是否由 `ntdll.dll` 导出（`dumpbin /exports C:\Windows\System32\ntdll.dll`）。例如 `printf`、`malloc`、`free` 都不导出。

### `LNK2001: unresolved external symbol printf` / `malloc` / `free` / `fopen`

- Native 模式下没有完整 C 运行时。`ntdll.dll` 只导出一部分老式 CRT 符号（例如 `_vsnprintf`、`sprintf`、`memcpy`、`isspace`）；
- 改用 native API：输出用 `NtDisplayString`/文件日志，内存用 `RtlAllocateHeap`，文件用 `NtCreateFile`/`NtReadFile`/`NtWriteFile`；
- 不要链接 msvcrt/ucrt/kernel32 来“补”这些函数。

### 导入表出现 `kernel32.dll` 或程序启动时报错

- 构建脚本只允许导入 `ntdll.dll`；
- 不要添加会引入 Win32 依赖的库；用 `dumpbin /imports build\x64\native-starter.exe` 检查；
- `CreateFile`、`RegOpenKeyEx`、`CreateProcess`、`WriteConsole` 等是 Win32 API，Native 程序里不可用。

### 脚本报 `unexpected PE subsystem ...` 或 `unexpected import DLLs ...`

- 检查是否无意改了 `/SUBSYSTEM:NATIVE` 或加入了新库；
- 如果你确实要引入其他 DLL，需要修改脚本中的检查逻辑，并确保该 DLL 在启动阶段可加载（通常不应该这样做；Native 程序只依赖 ntdll）。

### `C2039`/`C2065` 等关于 `_NO_CRT_STDIO_INLINE`、`__imp___stdio_common_vsprintf`

- 这类错误出现在把现代 Windows SDK/UCRT 头文件和 WDK 7 头文件混用时；本模板不走那条路线；
- 若以后要迁移到纯现代 SDK，需要单独的适配（见 `wsl-native` 仓库文档），不要直接把 VS 的 `INCLUDE` 加回本模板的构建。

### 使用 WDK 7 自带 `build.exe` 时的坑（可选路线）

- `sources` 不支持 `src\main.c` 这样的子目录源文件（会报 `don't know how to make ...\main.obj`）；把源文件平铺到构建目录；
- `setenv.bat` 的 WDK 路径不要加引号，且路径不能有空格；
- x86 的 `WXP` 目标可能缺少 `ntdll.lib`/`nt.lib`；用 `WIN7` 目标；
- OACR 会尝试写 `HKCU\Software\Microsoft\OACR`，在受限环境里会失败；`setenv` 时加 `no_oacr`；
- 如果 WDK 是从 DSH 沙箱工作区解包后复制出来的，文件可能带有低完整性/特殊 ACL，导致 `nmake` 无法创建内联临时文件（`U1054: cannot create inline file ...`）；使用 `robocopy` 的默认 ACL 模式重新复制一份，或修复 ACL；
- 这些只是兼容性说明；日常请使用 `scripts\build.ps1`。

### PowerShell 相关

- 脚本兼容 Windows PowerShell 5.1 和 PowerShell 7；`build.cmd` 会优先用 `pwsh`，没有则用 `powershell`；
- 如果执行策略阻止直接运行，用 `build.cmd`，或 `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1`；
- 参数值含空格时加引号，例如 `-VsInstallPath "C:\Program Files\Microsoft Visual Studio\2022\Community"`。

## 2. 运行阶段

### “此应用程序无法在 Win32 模式下运行”

- **这是预期行为**。Native 映像只能由启动阶段的 `smss.exe`（或其他 Native 进程）启动；
- 不要试图用 `CreateProcess`、双击、`Start-Process` 等方式运行；
- 在虚拟机里按 [04-debugging-and-testing.md](04-debugging-and-testing.md) 配置 `BootExecute`。

### 重启后没有看到程序输出

依次检查：

1. 注册表条目是否真的写进了当前 ControlSet 的 `Session Manager\BootExecute`？用 `reg query` 确认；
2. 文件名是否与 `System32` 中的 exe 一致？条目里写 `native-starter` 时，程序必须是 `C:\Windows\System32\native-starter.exe`；
3. 使用的 exe 位数是否与系统一致？
4. 用的是“重启/关机再开机”而不是休眠？快速启动可能跳过 BootExecute；
5. `NtDisplayString` 在该系统/固件的启动画面上是否可见？换个显示模式，或改用文件日志/调试器验证；
6. 程序是否在输出前就失败了？检查 PE 头（Subsystem、入口）、导入表，或使用调试器。

### 启动卡住/无法进入系统

- 立即恢复虚拟机快照；
- 检查程序是否死循环/等待过久（默认等待 5 秒；生产版本应移除或缩短）；
- 检查是否把 BootExecute 的其他条目误删；
- 如果虚拟机没有快照，按 04 文档的 Windows RE/离线注册表方法恢复；
- **永远不要**在宿主机上做这类测试。

### `NtDisplayString` 返回错误或没有输出

- 在正常 Win32 会话中调用 `NtDisplayString` 没有控制台语义，不要指望它输出；本模板只在 BootExecute 启动阶段使用；
- 启动阶段也可能因为显示初始化/固件原因看不到，改用文件日志或调试器；
- 检查传入的 `UNICODE_STRING` 的 `Length`、`Buffer` 是否正确（本模板使用 `RtlCreateUnicodeStringFromAsciiz`，正常）。

### 程序在启动时崩溃

- 检查导入表是否只含 `ntdll.dll`；
- 检查入口是否仍为 `NtProcessStartup`（x86 `NtProcessStartup@4`）；不要去掉 `/SUBSYSTEM:NATIVE`、`/ENTRY`；
- 检查是否误用了 Win32 API/库或未初始化的运行时；
- 用虚拟机快照 + 调试器/日志定位；
- 确认代码没有依赖 Win32 会话中才存在的状态（例如控制台、窗口站、用户配置文件）。

### 找不到文件/路径失败

- Native 程序使用 NT 路径；Win32 路径（`C:\...`）需要转换，如 `\??\C:\...` 或通过 `RtlDosPathNameToNtPathName_U`；
- 启动阶段某些盘符/目录可能尚未准备好，使用绝对路径并在目标 VM 测试；
- 检查 `OBJECT_ATTRIBUTES`、访问掩码、共享方式和创建方式。

### 内存相关失败

- `RtlAllocateHeap` 需要有效的堆句柄；参考 [03-code-guide.md](03-code-guide.md) 创建私有堆或使用 PEB 的进程堆；
- 不要使用 `malloc`/`free`；
- 检查分配大小/溢出、释放顺序和堆损坏。

### 退出/重启相关

- `NtTerminateProcess`/`NtShutdownSystem` 等需要正确权限/参数；BootExecute 阶段通常是 SYSTEM，但不要依赖未文档化的行为；
- 如果程序需要等待，使用 `NtDelayExecution` 并确保最终会返回，避免永久阻塞启动；
- 不要在 BootExecute 程序里调用 `ExitProcess`（Win32）或依赖 CRT 的退出处理。

## 3. 一张速查表

| 现象 | 优先检查 |
| --- | --- |
| 构建找不到 WDK | `WDK_ROOT`、默认路径、目录结构 |
| 找不到 VS | vswhere、C++ 工作负载、`-VsInstallPath` |
| 头文件/类型错误 | 是否混用 ntdef/现代 SDK 头文件 |
| `__report_rangecheckfailure` | `stub-rangecheck.c`、`/GS` |
| cookie/CRT 符号未解析 | `BufferOverflow.lib`、`ntdllp.lib` |
| 出现 kernel32 导入 | 删掉 Win32 库/API |
| 不能在本机运行 | 预期；用 VM + BootExecute |
| 重启没有输出 | 注册表、文件名、位数、重启方式、显示可见性 |
| 启动卡住 | 恢复快照；检查等待/循环/注册表条目 |
| 文件/注册表访问失败 | NT 路径、权限、启动时机、对象属性 |
