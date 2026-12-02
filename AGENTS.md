# 项目手册

本文件是本项目持续遵循的规范守则。每次需求讨论、规格整理、开发与验收都以本文件为准；与用户当次明确指令冲突时，以用户指令优先，并在完成后回写到本文件。

## 1. 项目定位与当前阶段

- 产品：舞台走位导演助理，Flutter Windows 桌面端（v1.0 规划 Android 手机竖屏版），用自然语言完成角色站位、机位取景、分镜编排与导出。
- 使用者：单人编排的导演或舞台编排者，本地使用，不涉及多用户与账号体系。
- 已完成并归档：v0（`spec/done/v0/`）、v0.1（`spec/done/v0.1/`，T01–T20）、v0.2（`spec/done/v0.2/`，T21–T33）、v0.3（`spec/done/v0.3/`，T34–T42）、v0.4（`spec/done/v0.4/`，T43–T53）、v0.5（`spec/done/v0.5/`，T54–T64）、v0.6（`spec/done/v0.6/`，T65–T74）。
- 当前阶段：v1.0 开发中，T75–T80、T84–T88 已完成：Android 竖屏、手势、数据/分享、移动端 AI 与聊天/分镜 Tab、角色/控制面板侧栏、自动备份与恢复、姿态资源打包均已实现；Windows AI 保持可用。规格在 `spec/doing/v1.0/behavior_spec.md`，T81–T83 待开始；v1.1 公开运营与收费规划见 `spec/planning/v1.1/behavior_spec.md`。Windows 自动化 389 项通过。
- 运行依赖新增 `path_provider`（Android 应用文档目录）。
- v0.4 已完成实现、自动化测试与人工验收（预览区快捷键 T50 除外，本阶段不再修复），规格归档至 `spec/done/v0.4/behavior_spec.md`。
- v0.3 已完成实现、自动化测试与人工验收，规格归档在 `spec/done/v0.3/behavior_spec.md`（v0.3.1）。
- 未列入规格的行为不提前实现；验收与用例的最新状态见 `test/test_cases.md` 第 9–10 节。

## 2. 技术栈与运行环境

- Flutter 3.50.0，Dart SDK `^3.14.0`；当前实现面向 Windows 桌面端，v1.0 规划 Android 手机竖屏，iOS/平板/横屏暂不做。
- 运行依赖：`flutter`、`material_ui`、`path`、`path_provider`（Android 应用文档目录）、`archive`（xlsx/zip 打包）、`file_selector`（背景图选择与导出路径选择）。
- 开发依赖：`flutter_test`、`flutter_lints ^6.0.0`。
- 新增依赖需说明用途；无用依赖及时清理。禁止为本可手写的小功能引入新包。
- 系统环境为 Windows，shell 为 PowerShell 5：不支持 `&&`、`||` 与三元运算符，命令串联用 `;`，需要断言成功时用 `if ($LASTEXITCODE -eq 0) { ... }`。
- Flutter 安装在 `C:\src\flutter`，在 PowerShell 中用 `& "C:\src\flutter\bin\flutter.bat" <子命令>` 调用；`run.bat` 依赖 PATH 中的 `flutter`。

## 3. 目录结构

| 路径                 | 用途                                                                                                                                                             |
| -------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `lib/domain/`        | 领域模型与契约：项目、会话、分镜、角色、机位、九宫格几何、取景求解、JSON 契约、ID 生成、画幅                                                                     |
| `lib/data/`          | JSON 存储层：原子写入与单写入队列                                                                                                                                |
| `lib/tools/`         | 工具层：舞台（角色与机位）、分镜、导出，统一返回结构 `StageToolOutcome` 风格的 result + warnings                                                                 |
| `lib/agent/`         | Agent 编排、工具 schema、规则兜底、上下文构建                                                                                                                    |
| `lib/ai/`            | DeepSeek 客户端、配置读取、连接检测                                                                                                                              |
| `lib/rendering/`     | 顶视图、透视图、缩略图生成                                                                                                                                       |
| `lib/export/`        | 分镜表 xlsx/zip 导出、保存路径选择                                                                                                                               |
| `lib/storyboard/`    | 分镜表全屏页                                                                                                                                                     |
| `lib/chat/`          | 聊天面板组件                                                                                                                                                     |
| `lib/*.dart`         | 入口 `main.dart`、`project_list_page`、`session_page`、`settings_page`、`actor_panel`（角色浮动面板），以及 `project_manager`、`session_manager`、`undo_manager` |
| `spec/`              | 规格文档，按状态子目录管理，见第 4 节                                                                                                                            |
| `test/test_cases.md` | 测试用例文档，与规格 AC 一一对应                                                                                                                                 |
| `android/`           | Android 平台工程（v1.0 竖屏手机端；debug APK 交付）                                                                                                              |
| `test/`              | Flutter 自动化测试，按模块分目录：`app/`、`managers/`、`domain/`、`data/`、`tools/`、`agent/`、`ai/`、`rendering/`、`chat/`、`platform/`、`acceptance/`                     |
| `run.bat`            | Windows 快速启动脚本（`flutter run -d windows`）                                                                                                                 |
| `windows/`           | Windows 平台工程，由 Flutter 生成，非必要不手改                                                                                                                  |
| `skills/`            | 本地技能目录，不属于应用代码                                                                                                                                     |

根目录下的 `*.log`、`build/`、`.dart_tool/` 为调试与构建产物，不属于交付内容。

## 4. Spec 管理

- 状态目录依次为：`spec/planning/`（规格整理）、`spec/todo/`（待开发）、`spec/doing/`（开发中）、`spec/done/`（已完成）、`spec/canceled/`（已取消）。
- 版本目录格式 `spec/<状态>/v<版本>/`，主文件为 `behavior_spec.md`；状态变化时移动文件，不复制多份。
- 主体确认后不再新建补充文件，补充内容追加到同一份规格；重大改动写进文档头的修订记录。
- 编号顺延不复用：功能 `F-xx`、行为 `B-xx`、验收 `AC-xx`、待确认问题 `Q-xx`、开发任务 `T-xx`。
- 规格区分「已确认」「建议」「待定」：未确认的规则不写成既成事实，保留为 Q 项，只暂停依赖它的部分。
- 规格结构固定为：文档信息与标记规则、场景与操作链、范围（含明确不做）、功能清单、关键行为、已确认决定、待确认问题、验收条件、技术约定、与上一版的承接关系、开发任务清单、后续版本计划。
- 新开发版本在讨论完成后将规格写入 `spec/planning/v<版本>/ `，此时规格中不含开发任务 `T-xx`，并更新本文件第 1 节的当前阶段。
- 待确认问题全部确认后将规格从 `spec/planning/v<版本>/` 移到 `spec/todo/v<版本>/`，补充开发任务 `T-xx`，并更新本文件第 1 节的当前阶段。
- 开始执行开发任务时，将规格从 `spec/todo/v<版本>/` 移到 `spec/doing/v<版本>/`，并更新本文件第 1 节的当前阶段。
- 验收通过后把规格从 `spec/doing/v<版本>/` 移到 `spec/done/v<版本>/`，并更新本文件第 1 节的当前阶段。

## 5. 测试与验收

- 校验用例统一固化在 `test/test_cases.md`，与规格 AC 一一对应，注明检查方式（程序断言 / 真实模型 / 人工）、状态与未执行原因。
- 自动化测试代码放 `test/`，只覆盖已固化的用例；用户未明确要求时不额外编写临时脚本或调试程序。
- 用例预期来自规格，不从当前代码或框架默认行为倒推；当前实现与规格冲突时以规格为准并修实现。
- AI 相关验收分开报告：程序逻辑用确定性断言（模型替身只验证分支，不证明模型效果）；模型效果需真实调用并由用户授权；界面效果按实际操作人工复验。
- 任务完成的定义：对应用例实际执行通过；数据字段与规格契约一致；未验证项如实标注为待执行，不得默认通过。
- 出网的真实模型验收必须在用户明确指令后才执行，不自动发起。

## 6. 开发流程

1. 先读当前规格与既有实现，确认本次范围、验收依据与依赖任务。
2. 规格或行为变更先改 `spec/` 文档与 `test/test_cases.md`，再改代码。
3. 按 TDD 推进：先写对应用例并实际运行确认失败，再补最小实现到通过，最后整理代码并回归相关用例。
4. 每个任务完成即更新用例状态；规格中的任务状态与实际实现保持一致。
5. 收尾执行 `flutter analyze` 与全量 `flutter test`，记录真实结果；人工复验通过后再归档规格。

## 7. 硬性技术约束

- AI 统一使用 DeepSeek 的 OpenAI 兼容接口 `https://api.deepseek.com`，模型 `deepseek-chat`。
- API Key 只从系统环境变量 `DSH_DEEPSEEK_KEY` 或构建时 `--dart-define=DSH_DEEPSEEK_KEY=...` 读取；不写入用户数据、不写日志，不提供应用内输入。Android v1.0 采用构建时注入，密钥会进入测试 APK，不对外分发。
- Android 构建使用 Flutter 配置的 JDK17；本机 Gradle 访问 `storage.googleapis.com` 曾出现 SSL reset，可用 `FLUTTER_ENGINE_REPO` 指向本地 Maven 缓存后构建。
- 用户数据（项目、会话、消息、分镜、舞台状态）以 JSON 文件持久化，不使用 SQLite；写入采用原子写入与单写入队列。
- 草稿契约（v0.2 起）：编辑只改内存中的会话草稿；落盘点为「保存当前分镜」与「保存项目」，保存项目同时提交项目配置（舞台尺寸、画幅、背景图）；聊天消息即时持久化，但写盘时不得携带未保存的舞台草稿。
- 聊天记录（v0.3 起）：只清 `messages`，不动分镜与缩略图；返回项目列表时清空当前会话，进入项目加载时清残留，项目列表「清理缓存」全量清理。
- 分镜只用离散序号 1、2、3 标识，不保存时长字段。
- 画质可降级，取景结果不得降级；坐标、机位、取景距离由确定性代码计算，不交给模型。
- 分镜缩略图在会话加载、Agent 执行结束、新建分镜等触发点自动补全，避免长期显示占位图。
- 界面入口遵循 v0.2 约定：只显示图标 + tooltip，同一功能不在界面上出现两个入口。

## 8. 代码约定

- 注释使用中文，文件编码 UTF-8；代码中不使用 emoji。
- 不重复造轮子：已有实现优先理解并复用，在原有基础上修改完善。
- 迁移或改写既有代码时先复制再修改，避免漏改与重写偏差。
- 不写 fallback 与旧版兼容分支，也不考虑老数据迁移；通过消除异常触发场景解决问题，而不是叠加兜底。
- 不过度设计：只实现当前规格要求的能力，不提前抽象、不预留假设性扩展；方案清晰合理，不凑折中。
- 异常只在系统边界（用户输入、外部接口、文件读写）处理，内部调用按契约信任。
- 不主动创建说明文档（`*.md`）或测试脚本，除非用户明确要求。

## 9. 常用命令

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
flutter build apk --debug
flutter run -d emulator-5554
```

- 也可双击 `run.bat` 启动桌面端。
- 沙箱内执行 `flutter test` 会因无法写入 Flutter SDK 缓存而挂起，需使用非沙箱模式执行。
- PowerShell 5 中不要写 `cd project && flutter test`，改用 `;` 或将工作目录直接设为项目根目录。
