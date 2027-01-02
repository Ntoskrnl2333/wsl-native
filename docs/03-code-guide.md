# 代码与 Native API 入门

## 1. 文件与调用关系

| 文件 | 内容 |
| --- | --- |
| `src/main.c` | `main`、打印命令行、5 秒等待 |
| `src/native_io.c` | `NativePrintA` / `NativePrintf` 的实现 |
| `include/native_io.h` | 输出辅助函数声明 |
| `include/native_api.h` | 最小 NT 类型定义 + 本项目用到的 Native API 声明 |
| `scripts/stub-rangecheck.c` | `/GS` 所需的 `__report_rangecheckfailure` |
| `scripts/build.ps1` | 编译、链接、检查 |

调用关系：

```
NtProcessStartup (WDK nt.lib)
  └─ main
       ├─ NativePrintf
       │    ├─ _vsnprintf (ntdll 中的老式 CRT 导出)
       │    └─ NativePrintA
       │         ├─ RtlCreateUnicodeStringFromAsciiz
       │         ├─ NtDisplayString
       │         └─ RtlFreeUnicodeString
       └─ NtDelayExecution
```

## 2. 入口、`main` 和退出

本模板链接 WDK 7.1.0 的 `nt.lib`。它提供的启动代码负责：

- 作为 PE 入口 `NtProcessStartup`；
- 从 PEB/进程参数整理命令行、环境；
- 调用用户的 `main`；
- 把 `main` 的返回值交给 `NtTerminateProcess`。

所以模板的入口是一个普通的 C `main`：

```c
int __cdecl main(int argc, char **argv)
{
    ...
    return 0;
}
```

- `__cdecl` 要保留。如果以后改用 `/Gz`（默认 stdcall）的构建环境，启动代码和 `main` 的调用约定会不匹配。
- 也可以声明成四参数形式，接收环境和调试标志；WDK 的启动代码支持 `main(argc, argv, envp, debugflag)` 风格。需要时自行改签名并使用 `envp`，本模板只用了前两个参数。
- 返回值就是进程退出码；对于 BootExecute 条目，退出码通常不用于决定启动结果，但调试时有用。
- 程序返回后，`smss.exe` 继续执行下一个 BootExecute 条目。

命令行参数来自启动它的进程。`BootExecute` 条目里程序名后面的词会变成 `argv[1]`、`argv[2]`……，模板会把它们打印出来，方便验证注册表条目和参数传递。

## 3. 类型与 `include/native_api.h`

WDK 7.1.0 的 `windows.h` 不会自动包含 `ntdef.h`，所以默认只能看到 `NTSTATUS`、`UNICODE_STRING` 之类的 Win32 侧类型中的一部分。模板的 `native_api.h` 自己定义了最小集合：

```c
typedef LONG NTSTATUS;
typedef const char *PCSZ;

typedef struct _UNICODE_STRING {
    USHORT Length;
    USHORT MaximumLength;
    PWSTR Buffer;
} UNICODE_STRING, *PUNICODE_STRING;
```

以及本模板用到的 Native API 声明：

```c
NTSYSAPI NTSTATUS NTAPI NtDisplayString(PUNICODE_STRING String);
NTSYSAPI BOOLEAN NTAPI RtlCreateUnicodeStringFromAsciiz(
    PUNICODE_STRING DestinationString, PCSZ SourceString);
NTSYSAPI VOID NTAPI RtlFreeUnicodeString(PUNICODE_STRING UnicodeString);
NTSYSAPI NTSTATUS NTAPI NtDelayExecution(
    BOOLEAN Alertable, PLARGE_INTEGER DelayInterval);
```

其中：

- `NTSYSAPI` 在 `winnt.h` 中是 `DECLSPEC_IMPORT`（`__declspec(dllimport)`）；
- `NTAPI` 在 x86 上是 `__stdcall`，x64 上被忽略；
- 返回值 `NTSTATUS` 是有符号 32 位；`>= 0`（例如 `STATUS_SUCCESS`）通常表示成功；
- `STATUS_*` 常量由 `winnt.h` 提供，因为本模板没有定义 `WIN32_NO_STATUS`；
- `UNICODE_STRING` 的 `Length` 是**字节数**（不是字符数），`MaximumLength` 是缓冲区字节容量；缓冲区不一定以 NUL 结尾。

**注意**：如果把 `ntdef.h` 直接包含在 WDK 7 的 `windows.h` 之后，会和 `winnt.h` 里的定义冲突。模板因此自己定义这几个类型。如果你引入 phnt、NativeShell 的 NDK 等完整头文件集，请删掉 `native_api.h` 里的这段最小定义，避免重定义；那些头文件会提供自己的 `NTSTATUS` / `UNICODE_STRING` / `PEB` 等定义。

## 4. 启动屏幕输出

```c
NTSTATUS NativePrintA(const char *text);
NTSTATUS NativePrintf(const char *format, ...);
```

实现：

- `NativePrintf` 用 `_vsnprintf` 把格式化结果写入 1024 字节的栈缓冲区（`_vsnprintf` 是 ntdll 导出的老式 CRT 函数，`ntdllp.lib` 提供导入）；
- `NativePrintA` 用 `RtlCreateUnicodeStringFromAsciiz` 把 ANSI 文本转成 `UNICODE_STRING`，调用 `NtDisplayString`，再释放；
- 输出显示在**启动屏幕**，不是 Win32 控制台；在正常登录会话中没有控制台语义；
- 如果格式化失败或超出缓冲区，内容会被截断到 1023 字符（加结尾 NUL）。

限制和注意：

- 没有 `printf`、`stdout`、`std::cout`；`ntdll.dll` 不导出 `printf`；
- `NtDisplayString` 只适合启动阶段；在正常会话中不要依赖它的可见性；
- 输出性能不是重点，大量日志更适合写文件或调试器；
- 这是一个“够用”的辅助层，不是日志框架。需要级别、时间戳、文件日志时，在它基础上扩展。

## 5. 等待/延时

`NtDelayExecution` 的延时单位是 100ns，**负值表示相对当前时间**。模板中：

```c
LARGE_INTEGER delay;
delay.QuadPart = -10000000LL * STARTER_BOOT_DELAY_SECONDS;
NtDelayExecution(FALSE, &delay);
```

`STARTER_BOOT_DELAY_SECONDS` 默认 5（见 `src/main.c`）。它只是为了让启动屏幕上的输出停留一会儿；发行版本可以把它改成 0，或删掉整个 `#if` 块。

更长的等待、等待键盘输入、等待对象等需要更多 Native API；键盘输入一般要打开 `\Device\...` 设备读取扫描码/键码，NativeShell 的 `input.c`/`keytrans.c` 可以作为示例。

## 6. 内存

Native 程序没有 `malloc` / `free`。`ntdll.dll` 导出的堆管理 API：

```c
NTSYSAPI PVOID NTAPI RtlAllocateHeap(PVOID HeapHandle, ULONG Flags, SIZE_T Size);
NTSYSAPI BOOLEAN NTAPI RtlFreeHeap(PVOID HeapHandle, ULONG Flags, PVOID BaseAddress);
```

堆句柄从哪里来？

1. **进程堆**：PEB 中的 `ProcessHeap`。NDK 里的 `RtlGetProcessHeap()` 其实是宏：

   ```c
   #define RtlGetProcessHeap() (NtCurrentPeb()->ProcessHeap)
   ```

   `ntdll.dll` 并不导出名为 `RtlGetProcessHeap` 的函数。若用这种方式，需要 `PEB`/`NtCurrentPeb` 的定义（phnt 提供）。注意在 `BootExecute` 阶段进程堆是否已经可用需要自行验证；更保守的做法是创建自己的堆。
2. **自己的堆**：`RtlCreateHeap` / `RtlDestroyHeap`。NativeShell 的 `InitHeapMemory` 就创建了私有堆：

   ```c
   hHeap = RtlCreateHeap(HEAP_GROWABLE, NULL, 0x100000, 0x1000, NULL, &heapDef);
   ```

   对应的释放是 `RtlDestroyHeap`。使用私有堆时，要自己选好 flags、保留/提交大小和锁参数。

使用示例：

```c
MYDATA *data = (MYDATA *)RtlAllocateHeap(heap, HEAP_ZERO_MEMORY, sizeof(*data));
if (data == NULL)
{
    return STATUS_INSUFFICIENT_RESOURCES;
}

/* ... */

RtlFreeHeap(heap, 0, data);
```

`HEAP_ZERO_MEMORY` 等常量在 `winnt.h` 中。`RtlAllocateHeap` 分配失败返回 `NULL`；`RtlFreeHeap` 返回 `BOOLEAN`，失败时可能表示堆损坏/参数错误。分配前检查乘法是否溢出。

不要链接 `msvcrt` / `ucrt` 去获得 `malloc`：会引入 Win32 依赖，破坏 Native 程序的运行环境。需要 C 运行时函数时，先确认它是否由 ntdll 导出。

## 7. 字符串

- `UNICODE_STRING` 的具体用法见上一节；
- `RtlInitUnicodeString`（注意 `ntdef.h` 中的注释不是声明，模板的极简头也没有声明它）可以初始化一个不复制缓冲区的 `UNICODE_STRING`，适合指向静态字符串或自动存储期字符串；
- 需要复制 ANSI 字符串并自动分配缓冲区时，模板使用的是 `RtlCreateUnicodeStringFromAsciiz`，配合 `RtlFreeUnicodeString`；
- Win32 风格的 `L"..."` 字符串是 UTF-16，可直接用于需要 `PCWSTR` 的 API；
- 注意 `UNICODE_STRING` 的 `Length` 以字节计；构造时 `Length` 常常是 `wcslen(s) * sizeof(WCHAR)`，`MaximumLength` 是缓冲区大小（含结尾 NUL 的话要乘上字符数+1）。

## 8. 文件与注册表

文件、注册表 API 的完整声明不在本模板的最小头里；用 phnt 等头文件后可以直接引用。核心 API：

**文件**

- `NtCreateFile` / `NtOpenFile`：打开或创建文件/目录；
- `NtReadFile` / `NtWriteFile`：读写，配合 `IO_STATUS_BLOCK`；
- `NtClose`：关闭句柄；
- `NtQueryInformationFile` / `NtSetInformationFile`：文件信息；
- `NtQueryDirectoryFile`：枚举目录。

关键差异：

- 使用 NT 路径（如 `\??\C:\logs\app.log`、`\SystemRoot\...`），不是 Win32 路径；可以用 `RtlDosPathNameToNtPathName_U` 等函数转换；
- `OBJECT_ATTRIBUTES` 描述对象名、属性、根目录和安全描述符；
- 打开模式/共享模式/创建方式要显式指定；
- 句柄是 Native 句柄，不是 `HANDLE` 的 Win32 API 语义（虽然类型相同），不要传给 kernel32；
- BootExecute 阶段可以访问文件系统，但部分文件可能被占用/尚未挂载，路径和时机要测试。

**注册表**

- `NtOpenKey` / `NtCreateKey` / `NtQueryValueKey` / `NtSetValueKey` / `NtEnumerateKey` / `NtEnumerateValueKey`；
- `KEY_VALUE_PARTIAL_INFORMATION` 等结构承载值；
- `OBJECT_ATTRIBUTES` 的根键/路径使用 NT 注册表路径。

**进程/线程/系统信息**

- 创建 Native 子进程：`RtlCreateUserProcess`（NativeShell 的 `process.c` 是参考）或 `NtCreateUserProcess`；
- 线程：`NtCreateThreadEx` / `RtlCreateUserThread`；
- 进程/模块列表：`NtQuerySystemInformation`（`SystemProcessInformation`、`SystemModuleInformation` 等）；
- 关机/重启：`NtShutdownSystem`（需要相应权限）；
- 调试输出：`DbgPrint`（需要内核调试器/启动调试配置）或自己写文件日志。

这些 API 的参数、结构和常量在不同 Windows 版本可能有差异；不要只看 Win32 文档。参考 phnt 的头文件、NativeShell 的源码，并在目标 Windows 版本上测试。

## 9. 头文件选择

本模板的 `native_api.h` 只是一个最小集合。随着开发进行，你会需要更多声明。常见选择：

- **phnt**（[winsiderss/phnt](https://github.com/winsiderss/phnt)）：目前最完整的社区 NT API 头文件集，支持较新的 Windows 版本。推荐认真开发时使用。
- **NativeShell 的 `ndk/`**：该项目自带的 NDK（TinyKRNL）头文件，覆盖 NativeShell 用到的 API。注意它有独立的许可证（GPL/LGPL 等条款），复制到自己的项目前先确认许可兼容性。
- **WinNative 的 Include**：另一个 Native 程序示例项目的头文件，可以参考。

用法大致是：

1. 把选定的头文件放到 `third_party\` 或类似目录；
2. 在 `scripts\build.ps1` 的 `$includeDirs` 中加入该目录；
3. 删除 `include\native_api.h` 中重复的 `NTSTATUS` / `UNICODE_STRING` / `PCSZ` 定义，改为包含完整头文件；
4. 注意头文件可能要求某些宏（例如版本宏、`WIN32_NO_STATUS`）以及头文件包含顺序，按它们的说明调整；重新验证导入表仍然只有 `ntdll.dll`。

## 10. 编码约定与检查清单

- 源文件按 C 编译；保持 C89 风格（变量声明在块首、使用 `/* */` 注释）可以让同一份代码也能被 WDK 自带的旧 `cl` 编译；
- `main` 保持 `__cdecl`；
- 检查所有可能失败的 `NTSTATUS`；区分 `STATUS_SUCCESS`、`STATUS_PENDING` 等；
- 检查分配结果、整数溢出、字符串长度；
- 不要引入 kernel32/user32 依赖；构建脚本的导入检查会失败；
- 不在正常 Win32 会话中运行；不要修改宿主机的 BootExecute；
- 代码里尽量把“纯逻辑”和“Native 系统调用”分层，方便在宿主上测试逻辑、在虚拟机里做集成测试；
- 重要路径用绝对路径 `\??\...` 或 `\SystemRoot\...`，并明确测试启动阶段文件系统是否就绪。

下一步阅读：[04-debugging-and-testing.md](04-debugging-and-testing.md)（如何在虚拟机里运行和调试）和 [05-troubleshooting.md](05-troubleshooting.md)（常见错误）。
