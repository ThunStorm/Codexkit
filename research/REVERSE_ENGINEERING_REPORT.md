# Mole for Mac 1.22.0 逆向分析报告

2026-12-07 · 以用户提供的 `Mole.dmg` 为静态样本，对同一版本正在运行的 App 做 REA 界面行为观察，并验证指定后端 [tw93/Mole](https://github.com/tw93/Mole) 的机器接口。结果用于确定[GUI 实施计划](../docs/PLAN.md)的工程边界。[共享对话中的原始计划](https://chatgpt.com/share/6b161f07-66d4-83e8-ac1d-7ad455141930)

## 样本与方法

| 证据 | 可复核结果 |
| --- | --- |
| DMG | `Mole.dmg`，SHA-256 `9c0cf5c32c9caca2e1548c37f6c096b8e0415c766c37292e789220ab9aba61ba`。只读挂载，镜像 CRC 校验通过 |
| 主程序 | `com.tw93.MoleApp`，版本 **1.22.0 (417)**，stable，最低 macOS 14.0，arm64 + x86_64。主可执行文件 SHA-256 `a6daed8af5a1b99c3d934639a92d9b550e497066b0463f66a788eb14583e13aa`，包内 `MoleSourceRevision` 为 `552ef8f5244c5c6350f0fe28d1c4cd99b6fd0779` |
| 签名 | Developer ID Application，Team ID `5EH69Y5X38`，Hardened Runtime，装订公证票据。App 及独立 Helper 的本地严格签名校验均通过。主程序签名中 App Sandbox 为 false |
| 独立 Helper | `Contents/Library/LaunchServices/com.tw93.MoleApp.systemhelper`，arm64 + x86_64，同 Team ID，SHA-256 `e9a73cb58395d3a621635cf3c9d7bbdfb92cd2be8df5c551b87390684879d70c` |
| REA | 本机 **6.10.1**，执行了 `inspect-macho`（主程序与 Helper）及 `inspect-native-dispatch-metadata`（主程序 arm64）。另用 `plutil`、`codesign`、`otool`、`nm`、`swift-demangle`、`strings` 交叉核对。Dispatch 解析有记录上限与未解析的绑定，所得类型和导入证据不代表完整调用链 |
| CLI | 本机 Homebrew **1.76.0**。同版本源码标签 `V1.76.0` 解析到 `bea2c13846adee95017f175df1fe44d04ee9a80f`，发布归档 SHA-256 `a16274ee1bdcc2f62150fd40a41c5bde32780c9070231ed57348b48fb2039301` 与 Homebrew 公式相符。已比较包内的 `file_ops.sh` 和 `uninstall.sh`，两者均与归档逐字节一致 |

证据等级使用 **静态已验证**、**GUI 实测**、**CLI 实测**、**公开说明**、**静态推断**、**待动态验证**。运行时观察复用已启动的本机 App，主可执行文件哈希与 DMG 一致。仅执行导航操作并回到分析页。官方版本历史另列 1.23.0，以下二进制和 GUI 行为结论限于 1.22.0。包内源码版本字段和 CLI 发布提交独立记录。[Mole 版本历史](https://mole.fit/releases) · [CLI 源码基线](https://github.com/tw93/Mole/tree/bea2c13846adee95017f175df1fe44d04ee9a80f) · [REA](https://github.com/morluto/rea)

## REA 完整包清点与 GUI 行为

| 探针 | 实测与可用边界 |
| --- | --- |
| `inspect-artifact` → `project-apple-application-graph` | DMG 清点覆盖完整，有 429 个条目。投影得到一个 App 根、五个包、七个可执行文件和一个特权 Helper。JavaScript 组件为 0。逐路径比对本机安装和 DMG 的七个可执行文件及五个包的元数据，SHA-256 一致 |
| `inspect-plist`、`inspect-signature`、`trace-dylib-resolution`、`inspect-native-initializers` | 取得独立 Info.plist、签名和 arm64 动态依赖记录，验证 Sparkle 是包内依赖。分析得到 113 条依赖边，包外系统依赖未随包遍历。初始化清点解析到 0 条可识别的初始化表入口 |
| `inspect-native-dispatch-metadata` | 在 20,000 记录上限内取得 717 条 Swift 类型声明、255 个 Swift dispatch slot、246 个 Objective-C 方法实现记录，定位 `CacheScanner.ScanEvent`、`CleanViewModel.Flow`、`CleanViewModel.ProgressEvent`、`DeletionExecutor`、`DiskScanner.DirectChildListing`。类型和实现记录提供了可追踪入口。泛型与 resilient/async 分派仍为部分覆盖或不受支持 |
| `observe-native-ui` 与 `capture-native-ui-scenario` | 采集分析页截图及 60 个 AX 节点。按清理 → 软件 → 优化 → 状态 → 分析运行导航脚本，逐次取得截图和 AX 结果，最后回到分析。清理页可进入独立 AI 清理页面，该页显示工具占用与需确认提示。只观察页面，未触发清理、优化、卸载或授权 |
| REA + Ghidra 12.2 反编译 | 在临时研究目录用发布包同版本源码构建 macOS ARM64 反编译器，并通过 REA Provider 检查。对 Helper 的 ARM64 入口从 LC_MAIN 对应文件偏移定位并反编译，得到 Mach service 的 NSXPCListener 创建、设置 delegate、启动监听的静态证据 |
| REA MCP 原生函数及引用 | 主程序默认全量自动分析在 330 秒时超时。用 Dispatch 返回的三个 ObjC 实现地址建立 ARM64 定点分析项目，由 REA MCP 分别对 App 启动回调、菜单栏面板切换和菜单打开标签生成反编译及出向引用。三个入口分别取得 13、11、13 条引用，另有未解析调用。结果确认启动和两种菜单栏动作有独立入口，覆盖限于选定函数及已解析引用 |
| `trace-native-ui-action` | 另一轮使用关闭 Objective-C Message Analyzer、Decompiler Switch Analysis、Decompiler Parameter ID 的配置完成导入。REA 从 `togglePanel` 追踪到匹配的原生入口，按深度 2 返回 10 个节点、10 条边及 1 个未解析间接调用。该图为限定深度的静态图，未核验运行时分派或跨函数数据流 |

**实测交互对产品的影响。** 分析页的树图与列表共存，条目有 Finder 定位、复制路径等动作，部分条目还提供废纸篓操作。软件页由初始加载进入应用列表，150 个 AX 节点的采集上限在该页达到。状态页有指标卡片及进程列表。顶栏按钮在此应用版本的 AX 采样中无独立标题，Moler 的标签由自身实现。原始截图与本机路径不纳入仓库。

**后端边界。** 检查了 CLI 标签和上游 main 提交 `3ec208a1ceeaff65d595fd3a6de51b214cf91de1`。现有机器入口足以直接实现 Analyze、Status、History 与软件盘点。Clean 的候选登记及底层保护可以复用，现有预览与执行各自走一次扫描，缺少绑定同一次选择的接口。上游 `mole_delete` 有废纸篓模式、文件身份校验和审计，而 Clean 缓存路径并未普遍调用这一入口。首版只读 GUI 可直接使用原版 CLI，逐项写入需要在 Mole 加最小机器接口。[上游 main 检查点](https://github.com/tw93/Mole/tree/3ec208a1ceeaff65d595fd3a6de51b214cf91de1) · [删除入口源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/lib/core/file_ops.sh#L2478)

## 架构与功能映射

主程序直接链接 SwiftUI、AppKit、Combine、IOKit、ServiceManagement、SQLite 和 Sparkle 2.10.0。ARM64 导入表可见目录枚举 `getattrlistbulk`、`readdir`，以及监控所需的 `host_processor_info`、`host_statistics64` 和 `proc_listallpids`。这些导入与扫描器、采集器的原生类型相互印证。包内可执行代码由 Swift 主程序、独立 Helper 和 Sparkle 组件组成，未发现内置的 `mo` 脚本或 Analyze、Status Go 二进制。个别功能是否调用外部命令需要相应运行证据。[官方文档](https://mole.fit/docs)

| 功能 | 1.22.0 静态定位证据 | 公开交互或推断 |
| --- | --- | --- |
| 主窗口与任务 | `AppState`、`RootShell.swift`、`OperationLock`、`OperationsLog`及相应本地化分组 | 已实测五个顶栏功能切页。扫描中切页及关闭窗口后的任务生命周期待验证 |
| Clean | `CacheScanner`、`CleanViewModel`、`CleanReviewView.swift`、`DeletionExecutor`、`PathGuard`、`WhitelistStore` | 公开流程为扫描、按分类逐项审查、选择、执行及报告。发布说明确认该版有审查列表导出和全选行为。默认勾选集合、失败回退及运行中应用的精确例外待验证 |
| AI 工作区 | `AIDataScanner`、`AIDataViewModel`、`AIDataReviewOverlay.swift`，另有会话占用、工作树保留原因和正在使用提示 | 公开流程区分缓存与旧版本、会话与 Worktree、整套工具移除。1.22.0 发布说明明确外置项目目录中的 Codex Worktree 也可列出且默认未选，实际判定算法待验证 |
| Software | `SoftwareViewModel`、`RemnantScanner`、`UninstallCoordinator`、`UpdatesCoordinator`、`StartupItemCoordinator`，包内有应用文件目录数据 | 应用盘点、残留审查、更新与启动项是不同任务。共享容器、第三方卸载器与后台服务的授权和恢复边界待验证 |
| Optimize | `OptimizeViewModel`、`OptimizeResultOverlay.swift`、`OptimizeWhitelistStore` 和任务、跳过原因文案 | 可确认存在任务和结果展示。哪些任务走普通权限、单次授权或独立组件，需要按任务验证 |
| Analyze | `DiskScanner`、`AnalyzeViewModel`、`TreemapChartSnapshot`、目录树缓存和增长记录类型，包内有文件夹说明数据 | 公开交互支持树图下钻、Finder 定位、可用时移入废纸篓。硬链接计量修正在 1.22.0 发布说明中有记录。克隆、卷跨越、缓存失效和扫描取消时序待验证 |
| Status 与菜单栏 | `SystemMetricsCollector`、`StatusSnapshotStore`、`StatusViewModel`、`MenuBarViewModel`、`MenuBarPopover.swift` | 原生采集与快照组件存在。主窗口和菜单栏是否共享采样、各指标的真实刷新间隔与开销待验证 |
| 权限与更新 | `PermissionCoordinator`，Info.plist 有 Apple Events、用户文件夹和管理员用途说明，配置 Sparkle feed 和签名公钥，App 同时声明 `SMPrivilegedExecutables` | Helper 内嵌 launchd 配置，静态可见 NSXPC、风扇、充电和 Wi‑Fi 相关标识，可据此规划独立的特权能力边界。它们的实际调用、注册与授权时序仍需验证 |

类型名、框架加载项、资源键及帮助文档分别证明相应结构或公开行为。依据名称或多类证据归纳的职责是静态推断，具体数据流和运行结果以动态记录为准。[官方产品说明](https://mole.fit/) · [官方文档](https://mole.fit/docs) · [v1.22.0 发布记录](https://mole.fit/releases)

## 开源引擎接入核查

| 入口 | 取得的证据 | GUI 结论 |
| --- | --- | --- |
| `mo analyze --json <path>` | 实测合成目录 2 个文件共 8198 B，`complete`。受限子目录样本退出 0，父层 `partial`、可读下界 4096 B，受限项为 `unavailable`、`size: 0`。不存在路径退出 1，stdout 为空，stderr 给出错误。部分字段可省略 | 支持按选定根和按层下钻。大小为扫描口径，部分结果当下界，不能把未知画成空目录。进程错误进入独立状态。[Analyze 源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/cmd/analyze/json.go) |
| `mo status --json` 与 `--watch --interval 1s` | 单次 JSON 和 2 帧 NDJSON 实测可解析，首帧没有进程排行，次帧有。主机数据只在本地短暂处理 | 采样字段允许缺省或不同步，按采集时间和可用性更新，从单一采样流分发。[Watch 源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/cmd/status/watch.go) |
| `mo history --json --limit 1` | 退出 0，含 `logs`、`limit`、`sessions` 和 `deletions`。本机样本的会话与删除数组均为空 | 读取空态已实测，带历史事件的兼容性仍需 fixture。首版直接展示引擎历史，后续用批次 ID 对应引擎逐项结果。[History 源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/bin/history.sh) |
| `mo uninstall --list` | 非 TTY 返回 JSON 数组，实测键为 `name`、`bundle_id`、`source`、`uninstall_name`、`path`、`size`。源码中列表分支先于卸载流程返回 | 可接软件盘点。残留明细、默认选择和实际移除须另建契约，不能从应用列表推导。[Uninstall 源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/bin/uninstall.sh#L1973) |
| Clean | 源码有 `register_dry_run_cleanup_target`、`record_dry_run_cleanup_target` 和预览渲染，`--dry-run` 会生成 `clean-list.txt`，正式运行按当次扫描规则执行。保护及删除走 `lib/core/file_ops.sh` 等入口 | 优先复用候选登记，扩大覆盖前验证每类规则都走登记路径。应用确认与执行绑定到项目 ID。CLI 默认永久删除及废纸篓处理不适用首版 GUI 策略。[Clean 源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/bin/clean.sh#L217) · [文件操作](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/lib/core/file_ops.sh#L1563) |
| Optimize、Purge | 源码有维护任务目录及结果，Purge 有终端交互及预览。未执行维护或清理命令 | Optimize 提取稳定任务 ID 和逐任务结果。Purge 先复用规则和预览，根据重建成本建立单独审查，执行仍基于有效计划。[Optimize 任务目录](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/lib/optimize/catalog.sh) · [Purge 源码](https://github.com/tw93/Mole/blob/bea2c13846adee95017f175df1fe44d04ee9a80f/bin/purge.sh) |

## 剩余动态验证与实施影响

| 顺序 | 隔离测试的动作与取证 | 影响 |
| --- | --- | --- |
| 1 · Clean、AI、卸载 | 在独立测试账户或恢复点明确的 VM 用合成目录、测试 App 和 Git 仓库记录首屏、结果、默认勾选、二次确认、拒绝权限及取消。写入测试比较运行前后文件清单，记录卷、选中项及保留原因 | 固化交互规范。官方行为超出本项目保护边界时直接记录产品差异 |
| 2 · Analyze、Status、菜单栏 | 用 APFS 文件、硬链接、不可读目录、可拔测试卷检查下钻和失效。窗口显示和隐藏时分别测冷启动、树图交互、采样周期、CPU 和内存 | 第一版可由开源 CLI 直接支持。新增证据用于校正性能与背景采样策略 |
| 3 · Optimize、权限 | 按任务记录实际提示和授权拒绝结果，先覆盖无副作用路径。需要管理员的变更只在独立的测试环境验收 | 决定普通权限、按次授权和独立 Helper 的最小支持范围 |

## 复核记录

| REA 证据 | 记录 ID |
| --- | --- |
| DMG 清点 | `ev_de1a526d42d72e69aa8571b0fa07c2fed071f196c2fe804beff79955cbb0d490` |
| DMG 的 Apple App 图 | `ev_d65830523f19766e9e000eda05d53de5e1027c53c0229e2566f8b55ba9373cb8` |
| 主程序 Mach-O | `ev_455a34625e1b60ca137b8ba4093e83f31589945b5fae6519b7b14efa7f6c9457` |
| Helper Mach-O | `ev_61c13bb6568013071074e199506b3cacd1365b3447473a32b9827024c67f73f9` |
| ARM64 动态依赖 | `ev_9d219290ca4efbbd086aa527aa240fe7f4b8bc41c05008eaa7e5e0ec98e4599f` |
| 扩展 Dispatch | `ev_7c41a20b1c9543d801761150763ba19424020e1a1b63c11dba8da77f3b901249` |
| Helper Dispatch | `ev_f33068eb359dc127aab7f1047add896322dd424a560381d448dfc99daff741bf` |
| Helper 启动入口反编译 | `ev_69f4d11daafdeea3f57c90c6812f88c7dd8f384846b085fdb2e3f37fc0cb743e` |
| App 启动回调反编译与引用 | `ev_78e68e757de1ce2693440fabc821731701d9b300543515b895afdce9f79a8ec7` / `ev_98c14130c5b672f3d21e36cdfeea0b42d944dfa90a6622fecbcf6a055aadb5f4` |
| 菜单栏切换面板反编译与引用 | `ev_5b4122c1d25d0c0b85a317cf5765f691686238a5f1d9a6db695db50617ddd301` / `ev_21e96d2d7da9c2fc3989e722a6761b354dccea82edfc7a368b24aac7dcaf39be` |
| 菜单打开标签反编译与引用 | `ev_57bac994079d37c0093bc33b6b75a806b063673bd17b66e44711167ec0811406` / `ev_f96787e7c33c475b015dba899155ec3afda01923df73e08765ad52ff24f21a33` |
| 菜单栏动作调用图 | `ev_d042331e411b2f5a663f68dbb17039b57a3f5a48feb82e18b2b1195e20bc7b04` |
| 分析页观察 | `ev_9c859ca93a78c88d8e05dbcc75120203a7aadb827c21841a676b38742eabbbf7` |
| 顶栏导航和返回分析 | `ev_cced5bc15f55dfc3cdf306ecad7913326b3664437c1ff50ef99373b7e93d2c90` |
| AI 页面导航 | `ev_06b84e75acbbf21997916b1045ba19d43f96a598ead411e1593e87cb37645ebf` |

可在同一 DMG 上复跑静态证据。GUI 场景使用运行当时的 PID 和窗口 ID，控件路径按每次 AX 采集确认。定点 ARM64 分析以 `0x10031abb8`、`0x1008dc1b4` 和 `0x1008ea300` 为入口。导入 Ghidra 后将这三个地址定义为函数，再用 REA 的本地项目模式读取 `procedure_pseudo_code` 和 `procedure_references`。专有伪代码、应用截图、路径与采样数据在本地研究目录保留。

```sh
# DMG 是样本文件。APP 指向只读挂载中的 Mole.app
plutil -p "$APP/Contents/Info.plist"
codesign --verify --deep --strict --verbose=2 "$APP"
otool -arch arm64 -L "$APP/Contents/MacOS/Mole"
rea inspect-macho "$APP" --detail summary --evidence_output ./mole-app-evidence.json --format json
rea inspect-macho "$APP/Contents/Library/LaunchServices/com.tw93.MoleApp.systemhelper" --detail summary --evidence_output ./mole-helper-evidence.json --format json
rea inspect-artifact "$DMG" --detail summary --evidence_output ./mole-dmg-evidence.json --format json
rea trace-dylib-resolution "$APP" --architecture arm64 --format json
rea inspect-native-dispatch-metadata "$APP/Contents/MacOS/Mole" --max-records 20000 --format json
```
