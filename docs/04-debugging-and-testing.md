# 调试与测试

## 1. 最重要的规则

- Native 程序**不能在宿主机的 Win32 会话里运行**。双击或在 cmd/PowerShell 中启动会提示“此应用程序无法在 Win32 模式下运行”。
- 它必须由启动阶段的 `smss.exe`（`BootExecute`）或其他 Native 进程启动。
- `BootExecute` 条目出错、程序崩溃或挂住会阻塞启动。**只在虚拟机里测试，并且在修改前创建快照。**
- 不要修改宿主机的 `BootExecute`。

## 2. 测试环境

- 一个 Windows 10/11 虚拟机（Hyper-V、VMware、VirtualBox 均可），x64 系统使用 `build\x64\native-starter.exe`；x86 系统才用 x86 产物。启动早期没有 WOW64，x64 系统不要指望能运行 x86 Native 映像。
- 虚拟机内需要管理员权限（修改 `System32` 和注册表）。
- 每轮测试前创建快照。快照是最简单、最可靠的恢复手段。

## 3. 用 BootExecute 运行

### 3.1 复制程序

把 `build\x64\native-starter.exe` 复制到虚拟机中的：

```
C:\Windows\System32\native-starter.exe
```

（如果只写文件名，`smss.exe` 会从系统目录查找，和 `autochk` 一样。）

### 3.2 查看当前的 BootExecute

在虚拟机中管理员 cmd：

```cmd
reg query "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager" /v BootExecute
```

默认值是 `autocheck autochk *`。记下当前值；如果系统里已有其他条目，测试时要保留它们，不要直接覆盖。

### 3.3 添加测试条目

下面是一个可直接导入的 `.reg` 文件样例。它把 `BootExecute` 设为：

```
autocheck autochk *
native-starter Hello World
```

```reg
Windows Registry Editor Version 5.00

[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager]
"BootExecute"=hex(7):61,75,74,6f,63,68,65,63,6b,20,61,75,74,6f,63,68,6b,20,2a,00,6e,61,74,69,76,65,2d,73,74,61,72,74,65,72,20,48,65,6c,6c,6f,20,57,6f,72,6c,64,00,00
```

- `hex(7)` 就是 `REG_MULTI_SZ`；`native-starter Hello World` 中的 `Hello` 和 `World` 会出现在程序的 `argv[1]`、`argv[2]` 中。
- 这个文件是**整值替换**。如果虚拟机原来的值不是仅有 `autocheck autochk *`，请把原有条目也编码进去，或在 regedit 里手动编辑多字符串值。
- 保存为 `.reg`（例如 `add-native-starter.reg`），在虚拟机中双击导入，或者：

  ```cmd
  reg import add-native-starter.reg
  ```

- 也可以手动在 `regedit` 中给“多字符串”值追加一行 `native-starter Hello World`。

### 3.4 重启并观察

使用“重启”而不是休眠/睡眠。开启了快速启动的 Windows 上，混合关机可能恢复内核会话而不重新执行 BootExecute；测试时建议关闭快速启动。

启动时，程序会在**启动屏幕**上输出类似：

```
native-starter: hello from Windows Native Mode (x64)
argc = 3
  argv[0] = native-starter（或启动器传入的完整路径）
  argv[1] = Hello
  argv[2] = World
Holding the screen for 5 seconds...
Returning 0; the boot process continues.
```

然后启动继续。默认 5 秒的停留是为了让输出可见；可以在 `src/main.c` 中把 `STARTER_BOOT_DELAY_SECONDS` 改成 0。

> 如果在你的固件/Windows 版本上启动屏幕的文字一闪而过或看不见，先确认程序确实执行了（见下一节的调试/日志方法）；`NtDisplayString` 的可见性受启动画图和固件影响。

### 3.5 移除条目

恢复默认值（或导入你之前备份的 `.reg`）：

```reg
Windows Registry Editor Version 5.00

[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager]
"BootExecute"=hex(7):61,75,74,6f,63,68,65,63,6b,20,61,75,74,6f,63,68,6b,20,2a,00,00
```

最简单的做法仍然是恢复虚拟机快照。

### 3.6 出问题时的恢复

- 首选：关闭虚拟机，恢复修改前的快照。
- 如果没有快照并且系统卡在启动阶段：用 Windows 安装介质/Windows RE 启动，加载离线注册表 `SYSTEM`  hive，修改对应 ControlSet 下的 `Session Manager\BootExecute`，再卸载 hive。这是高级恢复步骤，务必在测试 VM 上先练习。
- 测试镜像放进 `System32` 之前，先确认它在虚拟机位数下能被加载；构建脚本已经检查了 Subsystem 和导入表。

## 4. 调试

Native 程序运行在 Win32 和常规用户态调试环境建立之前，所以不能像普通程序那样在桌面上附加 Visual Studio/WinDbg 用户态调试器。常见手段：

### 4.1 启动屏幕 + 文件日志

- `NativePrintf` 的输出直接出现在启动屏幕（本模板默认停留 5 秒）；
- 如果输出不可见或不方便观察，把关键信息写到文件：在 `%SystemRoot%` 或某个固定路径用 `NtCreateFile`/`NtWriteFile` 写日志，重启进入系统后读取；这比文本输出可靠；
- 也可以把状态写入注册表值；
- 文件/注册表 API 的清单见 [03-code-guide.md](03-code-guide.md)。

### 4.2 内核调试器

启动阶段的程序也可以借助内核调试器/启动调试观察。大致流程（具体参数取决于虚拟机配置和调试传输方式）：

1. 在虚拟机里启用调试：
   ```cmd
   bcdedit /debug on
   bcdedit /bootdebug on
   bcdedit /dbgsettings net hostip:<宿主机IP> port:<端口> key:<密钥>
   ```
   （也可以用串口等其他传输方式；参考 Microsoft 的 WinDbg/BCD 文档。）
2. 宿主机上用 WinDbg（或 WinDbgX）通过网络/串口连接；
3. 启动 VM，在需要的位置中断；
4. 本模板的 PDB 在 `build\x64\native-starter.pdb`，构建时嵌入的 PDB 路径也是本机路径；把符号路径指向构建目录。可以用 `native-starter!main` 之类的符号；
5. 在代码里调用 `DbgBreakPoint()` / `__debugbreak()`，或调用 `DbgPrint`（需要内核调试器可见）来辅助定位。

注意：启动调试、用户态断点的行为与配置相关；如果不熟悉 WinDbg 的内核/启动调试，优先用“启动屏幕 + 文件日志 + 虚拟机快照”的方式迭代。

### 4.3 逐步调试的替代方案

- 把纯逻辑（解析、算法、数据结构）放在不依赖 Native API 的模块里，在宿主机上用普通 MSVC 单元测试；
- 把系统调用层做薄，在 VM 里通过日志验证；
- 如果确实需要频繁运行 Native 程序，可以开发一个 Native 的“启动器/外壳”作为 BootExecute 条目，再由它创建子进程；但第一层仍需要通过 BootExecute 启动，而且启动器本身也需要测试。NativeShell 是一个可参考的 Native shell 实现。

## 5. 测试策略

1. **构建检查**（宿主机）：脚本已经验证 `Subsystem=Native` 和只导入 `ntdll.dll`；如果修改了库或链接选项，再次检查。
2. **VM 冒烟**：快照 → 复制 exe 到 System32 → 添加 BootExecute 条目 → 重启 → 观察启动屏幕/日志 → 恢复快照。
3. **兼容性检查**：在目标 Windows 版本（而不只是开发所用的版本）上测试；Native API 的结构/行为可能随版本变化。
4. **失败路径**：故意测试缺失文件、非法路径、权限不足等情况，确认程序不会挂住启动流程，而是返回错误（但注意：BootExecute 中的程序应避免长时间阻塞）。
5. **不要**在宿主上运行，也不要把测试用的 BootExecute 条目留在正式系统中。

## 6. 快速检查清单

- [ ] 使用的是与 VM 位数一致的产物；
- [ ] exe 已放在 `System32`，BootExecute 条目名称正确；
- [ ] VM 已快照；
- [ ] 使用完整重启（或关闭快速启动）；
- [ ] 测试后恢复 BootExecute 或快照；
- [ ] 需要的改动/说明已写入可复制的脚本或文档，不依赖手工记忆。
