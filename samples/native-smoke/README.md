# native-smoke

Windows Native Mode 构建冒烟示例：一个 Subsystem=Native、只依赖 `ntdll.dll`、`main` 返回 42 的最小程序。它用于验证工具链（不用于真实运行）。

## 构建

```cmd
:: WDK 7.1.0 路线（sources + makefile + build.exe）
..\..\scripts\wdk\build-native.cmd . x86 WIN7
..\..\scripts\wdk\build-native.cmd . x64 WIN7

:: 现代 MSVC 路线（VS 2022/2026 + Windows SDK）
build-modern.cmd x86
build-modern.cmd x64
```

产物：

| 路线 | 产物 |
| --- | --- |
| WDK x86 | `objfre_win7_x86\i386\native-smoke.exe` |
| WDK x64 | `objfre_win7_amd64\amd64\native-smoke.exe` |
| MSVC x86 | `build\modern-x86\native-smoke.exe` |
| MSVC x64 | `build\modern-x64\native-smoke.exe` |

## 验证

```cmd
dumpbin /headers objfre_win7_x86\i386\native-smoke.exe | findstr /i subsystem
dumpbin /imports objfre_win7_x86\i386\native-smoke.exe | findstr /i dll
```

期望：`1 subsystem (Native)`，导入表只有 `ntdll.dll`。

> Native Mode 程序无法从 cmd/Explorer 启动（"此应用程序无法在 Win32 模式下运行"）。真实运行需要在虚拟机的 BootExecute 中由 `smss.exe` 启动。详见 `..\..\docs\windows-native-mode.md`。
