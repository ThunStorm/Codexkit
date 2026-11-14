# 测试

在 `CodexMenuMeter_WIN` 目录运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Clean
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Test
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Live
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
```

`-Test` 覆盖百分比计算、额度文字、窗口选择、JSON 响应解析、状态点默认值、七档原生尺寸选择、无 `%` 的全尺寸数字布局与实际像素输出、颜色优先级、任务行上限、官方桌面进程识别和 CLI 路径选择。

`-Live` 不注入 fixture：它发现本机官方桌面应用和 CLI，启动真实 App Server，读取真实额度并输出窗口分钟数。未登录、接口错误或无额度都会失败，不能作为成功验收。任务数量只记录独立 App Server 的真实返回；它不等同于桌面任务。

手工检查：Codex 未运行时无图标；启动后两秒内出现；退出后隐藏，再次启动后正常恢复且无 Icon 已释放异常；额度为 0 时数字完整；菜单刷新和启动项开关可用。

## 2026-08-08 本机结果

- `-Test`：`PASS 57 tests`。
- `-Live`：失败，真实响应为 `Codex 尚未登录`。该结果证明没有用 fixture 冒充额度；完成 `codex login` 后需再次运行，只有输出 `LIVE quota: <数字>% remaining` 才算真实额度验收通过。
- 活动桌面任务存在时，独立 App Server 返回 0 个桌面任务，因此任务状态功能未启用。
- Windows UI：检查上移后的纵向增强 Segoe UI Bold 大数字无 `%` 且无裁切；开启预留点后只增加灰点；右键菜单没有任务状态行；菜单和设置字体在当前 DPI 下边缘清晰。
- Per-Monitor V2 视觉探针：生产渲染器的 16px `39` 使用 55 个可见单色像素，较 Regular 的 33 个更粗；无 ClearType 彩边或描边。当前自动化会话无法连接用户 Explorer 的托盘窗口，因此最终任务栏位置仍以用户桌面目视为准。

## 2026-11-14 修复验收

- `-Test`：`PASS 288 tests`。新增测试在修复前分别捕获 `NotifyIcon.Icon` 残留引用和 16px 的 `0` 实际绘制高度达 30px 的问题。
- 在放大的透明画布上直接调用生产绘制方法，不借助图标边缘裁切，检查 `0/1/9/10/39/99/100/--` 在七档尺寸、状态点开关两种模式下所有着色像素均位于数字区域内。
- 使用真实 WinForms `NotifyIcon` 和生产 `Deactivate` 方法完成三轮隐藏、释放和重新显示，并验证重复停用安全；测试跳过应用构造函数，避免改写启动项或启动 CLI。
- `-Live`：通过，真实 App Server 返回 `29% remaining (300 minutes)`；独立 App Server 活动任务为 0。
- Windows EXE 编译通过；已检查生产渲染器生成的七档图标预览，`0` 字形闭合且完整。
- 未关闭当前正在使用的 Codex 桌面应用，完整进程退出/重启及 Explorer 托盘最终视觉效果尚需桌面实测；真实额度归零的显示由渲染回归覆盖。

## 2026-11-14 真实重启与一键替换复验

- 独立进程加载实际安装 EXE 内的 `TrayApplicationContext`，执行原始 2 秒定时器、官方进程识别、真实 App Server 和 WinForms 托盘逻辑；不替换进程探测结果、不模拟额度。验证期间暂时停止常驻计量器，完成后恢复正常 EXE，并保留原有启动项路径。
- `build/lifecycle-20261114-160145.log`：16:01:47 READY（真实额度 91%）；16:01:48 HIDDEN（实际 Codex 进程终止，图标引用已清空）；16:02:03 PASS（实际 Codex 重新启动，图标句柄有效，真实额度恢复为 91%）。同时保存恢复后的图标 PNG。此次控制验证保留 8 秒退出空档，使用进程终止方式，未覆盖所有正常退出菜单路径。
- 第一轮手工重启未观察到隐藏状态而超时，第二轮探针受宿主退出影响中断，均不计为通过；第三轮从独立 WMI 进程启动后完成上述真实退出/恢复。
- 从 `cmd.exe` 实际运行 `Update-Windows.cmd` 通过：288 项断言、编译、替换真实安装路径、备份、哈希一致、启动存活检查均成功。默认安装目录含空格，已覆盖该路径情况。
- `tests/Check-Update.ps1` 通过：保持真实计量器持有单实例互斥量，给临时旧 EXE 添加不影响加载的 PE 尾部标记，执行更新并触发新版启动失败；验证旧 EXE 的不同哈希被完整恢复且 `.new` 清除。
- 真实接口当前额度非零，未人为耗尽账户；`0` 完整字形仍由七档像素边界回归验证。Explorer 最终托盘视觉未截图确认。

回滚测试（先保持安装版计量器运行）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Check-Update.ps1
```

真实生命周期复验会退出当前 Codex，先保存工作。为避免测试随宿主退出而被终止，从独立进程启动（在仓库根目录运行）：

```powershell
$script = (Resolve-Path '.\CodexMenuMeter_WIN\tests\Verify-Lifecycle.ps1').Path
$command = 'powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $script + '" -RestartDesktop'
Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{CommandLine=$command}
```

结果写入 `CodexMenuMeter_WIN/build/lifecycle-<时间>.log`，必须包含 READY、HIDDEN、PASS 才通过。省略 `-RestartDesktop` 可手工退出 Codex，探针检测隐藏后自动重开。三分钟内未完成则失败并恢复计量器。
