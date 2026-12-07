# Moler for macOS

Moler 是以 [tw93/Mole V1.76.0](https://github.com/tw93/Mole/tree/bea2c13846adee95017f175df1fe44d04ee9a80f) 为后台的原生 macOS 工具。首版使用简体中文，面向 Apple Silicon，部署目标 macOS 14+。支持逐项清理、磁盘分析、状态与菜单栏、软件盘点和历史。

## 逐项清理

打开 Moler → 逐项清理 → 扫描 → 勾选文件 → 审查所选项 → 移入废纸篓。预览时所有候选均未选中，审查窗口显示本次确认的完整清单。首版扫描用户目录 `Library/Logs/DiagnosticReports`、`Library/Logs/DiagnosticReports/Retired` 的旧诊断报告，以及 `Library/Logs` 顶层的旧轮转日志、各普通 App 日志目录直属的旧日志。Codex 和 Mole 的日志目录保留，App 日志在移动前检查同用户的文件占用。候选上限 250 项，预览有效期 10 分钟。

清理入口复用 Mole 的白名单、路径保护、身份检查和审计。输入只有扫描进程签发的项目 ID。发生权限错误、文件替换、白名单改变、卷或父目录变化时，结果标明保留、失败或待核对。成功项可在系统废纸篓中恢复。删除审计复用 `~/Library/Logs/mole/deletions.log`，可在操作历史中查看。

## 构建与安装

在 Apple Silicon macOS 上准备 Swift 6 与 Go 1.26.10。构建脚本自行下载并校验固定 Mole 源码，编译所需 Go 后端、Swift App 和 Trash 适配器。可通过 `MOLER_GO` 指定 Go 的绝对路径。

```sh
cd Moler_MAC
./Scripts/build-app.sh
python3 Tests/check-selective.py .build/Moler.app
test ! -e "$HOME/Applications/Moler.app" &&
  ditto .build/Moler.app "$HOME/Applications/Moler.app"
codesign --verify --deep --strict "$HOME/Applications/Moler.app"
open "$HOME/Applications/Moler.app"
```

上面的安装命令针对首次安装。升级时先退出 Moler，并把现有 App 移到备份路径，再放入新 App。本地包为 ad hoc 签名，尚无 Developer ID 公证。在 Git 中分发源码，构建产物位于忽略的 `.build`。

集成测试在临时目录生成样本，只将确认的合成报告移入真实废纸篓并恢复。其余断言覆盖无确认、无效或重复 ID、替换、软链接、白名单、父目录变更、并发批次、文件占用、同批未选与扫描后新增文件。实测机器为 Apple Silicon，macOS 26.6.2。最低系统版本为构建声明，尚未在 macOS 14 实机验证。产品范围和实测结果见[实施计划](../docs/PLAN.md) · [官方 Mole 对比](../docs/MOLE_SCAN_COMPARISON.md)。
