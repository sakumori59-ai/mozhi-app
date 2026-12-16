# 构建与验收报告（手机 app 骨架，2026-12-16）

范围：按定版规格 `phone-app-spec-final-20261216.md` 搭出的初始骨架。未建任何 GitHub 账号/仓库（等 iuL 的账号），未装真模型（等 llama.cpp 接线轮次）。

## 1. 交付文件

```
phone-app/
  project.yml                        XcodeGen 工程规格（.xcodeproj 由 CI 生成，不入库）
  MozhiApp/
    MozhiApp.swift                   入口，注入三个 Store
    ContentView.swift                导航壳：画图页/设置入口
    Models/ChatMessage.swift         消息模型（mozhi/iuL/system 三角色）
    Models/MemoryPack.swift          记忆包结构（与生成器逐字段对应）
    Views/ChatView.swift             聊天主界面（滚动、生成中占位、自动滚底）
    Views/MessageRow.swift           她的消息无气泡全宽、他的右侧气泡、系统小字行、图消息渲染
    Views/ComposerView.swift         胶囊输入 + 麦克风占位 + 画图按钮 + 发送
    Views/SettingsView.swift         设置桩：记忆包版本/同步、模型档位、昼夜状态
    Views/DrawView.swift             独立画图页桩：Draw Things 全参数集，生成待 CoreML 包
    Theme/DayNightTheme.swift        06:30–18:30 白天、其余夜里，每分钟重判
    Services/ChatStore.swift         对话编排：组装→生成→过滤→重试→落盘（JSONL）
    Services/PromptBuilder.swift     ChatML 组装：事实卡 system、示例 few-shot、核心卡 depth1、v2.6 中文锚点 prefill
    Services/ThinkFilter.swift       代理 v2.6 后处理等价物：切 think、泄漏检测、3 句收口、去重、兜底
    Services/LlamaEngine.swift       ChatEngine 协议 + GenerationParams（PC 定版参数）+ StubEngine
    Services/MemoryPackStore.swift   内置包加载、checksum 校验、同步热替换桩
    Resources/memory-pack.json       内置记忆包 v1（生成器产出，23 KB）
    Assets.xcassets/                 AppIcon（头像居中裁剪 1024）
  docs/llama-integration-plan.md     模型进机三条路、llama.cpp 接法、提示组装对照、验收线
  docs/memory-pack-spec.md           包格式、checksum 规范、生成/同步/回写、手机口径差异
  tools/make_memory_pack.py          记忆包生成器（读事实卡 v6.4/核心卡 v6.8/示例 v8.2/MEMORY.md/状态文件）
  .github/workflows/build-ipa.yml    macos-14 + XcodeGen + 无签名 archive + IPA artifact
```

## 2. 验证做了什么

- **无 Swift 编译器可用**（云端 Linux 无 swiftc），结论是「概念可编译」：已逐文件人工复核类型与 API 可用性（部署目标 iOS 17；`onChange` 双参闭包、`LabeledContent`、`.topBarLeading` 均在 17 内），括号平衡检查全过，`project.yml` 与 workflow YAML 解析通过。
- 记忆包生成器实跑：解析出 32 组示例（全部带 `<think>` 前缀），源哈希与轮次记录一致（事实卡 `845311…`、核心卡 `d18853…`、示例 `da0000…`），checksum 独立重算一致，包大小 23.4 KB。
- ThinkFilter 算法用 Python 等价移植跑了 9 个用例（缺开头标签、英文泄漏、约束句泄漏、粘连重复、截断尾巴、4 句收 3 句、去重、think 未闭合、正常回复），行为与电脑版代理 v2.6 规则一致。
- 复核中修掉三处：MemoryPackStore 补 `@MainActor`（防后台线程发 @Published 警告）、同步时当前包为空的边界、project.yml 去掉会与 sources 重复添加资源的 `resources:` 段。
- **未验证**：真机/模拟器编译与运行（等 GitHub Actions 第一次跑或本地 Xcode）；StubEngine 下的端到端 UI 流程要等第一次 IPA 装上手机看。第一次 CI 若报编译错，错误日志发回云端修——这是骨架阶段的预期流程，不算返工。

## 3. 需要 iuL 的 GitHub 账号做的事（约 10 分钟）

1. 登录 GitHub，新建仓库（建议私有）：`mozhi-phone-app`，不要勾选初始化 README。
2. 把本目录内容推上去（云端可代推，只需 iuL 在仓库页给一次授权方式：网页上传 zip 解压后提交，或给云端一个 fine-grained token 只开这个仓库的 Contents 权限；token 不进聊天明文，走安全输入）。
3. 仓库 Actions 页 → 启用 workflows → 手动跑一次「Build unsigned IPA」（workflow_dispatch 已配）。
4. 跑完在该次运行页底部 Artifacts 下载 `MozhiApp-ipa`（`MozhiApp.ipa`，保留 14 天）。

仓库里不需要任何证书、密钥或 Secrets：CI 只产无签名 IPA，签名在手机上由 SideStore 用 iuL 的 Apple ID 完成。

## 4. SideStore 安装与 7 天续签（iPhone 15 Pro）

前置：电脑装 AltServer（SideStore 首次安装需要电脑配对一次；之后续签在手机上完成，但仍需同一 Wi-Fi 下有配对文件/或用 SideStore 的本地续签条件，首次配对不可省）。

1. 电脑装 AltServer（altstore.io 下载），iPhone 用数据线连电脑、信任此电脑，AltServer 菜单选 Install SideStore → 选设备，输入 Apple ID（免费账号即可）安装。
2. iPhone 设置 → 通用 → VPN 与设备管理 → 信任该开发者 App。
3. 把 `MozhiApp.ipa` 传到 iPhone（隔空投送/「文件」App 均可），打开 SideStore → My Apps → 左上「+」→ 选 IPA → 用同一 Apple ID 签名安装。桌面出现「莫栀」。
4. 首次打开：设置页应显示「记忆包 v1（内置版，事实卡 v6.4 / 核心卡 v6.8）」；聊天页她先开口一句。此时引擎还是 StubEngine（回罐头话），真模型接线在下一轮——装上先验证界面与记忆包链路。
5. **7 天续签**：免费签名有效期 7 天。到期前打开 SideStore → My Apps → 莫栀 → Refresh（需 iPhone 与配对电脑在同一 Wi-Fi 且 AltServer 在运行；或按 SideStore 当时版本支持的本地续签方式操作）。过期未续的 app 打不开，续签后恢复，数据不丢（Documents 不受签名过期影响）。免费账号同时最多 3 个侧载 app，莫栀占 1 个。
6. 换新 IPA（云端发新版时）：SideStore 里直接装新 IPA 覆盖，签名重新计 7 天，聊天记录与模型文件保留。

## 5. 下一步（按顺序，每步可独立验收）

1. **第一次 CI 编译**：iuL 建仓推代码，Actions 跑出 IPA；编译错回云端修到绿。
2. **装机冒烟**：SideStore 装上，验证界面、昼夜切换、记忆包版本显示、Stub 对话全流程。
3. **llama.cpp 真接线**：按 `docs/llama-integration-plan.md` 第 6 节施工；模型先走手动塞入兜底路（GGUF 拖进 Documents），定向 15 题真机验收。
4. **手机口径卡**：云端出核心卡 v6.8-phone（能力句改手机口径：能听语音、能画、看不见屏幕、不在电脑前也能找），生成器切源文件出 packVersion 2。
5. **模型内置下载 + 记忆包同步 URL**：定托管地址后填 `MemoryPackStore.syncURL` 与下载逻辑，journal 候选回写接通。
6. **语音输入**：麦克风按钮接 iOS Speech 框架（权限串已声明），转文字填输入框不自动发送（照电脑版规矩）。
7. **画图 CoreML 包**：云端转 WAI+Xerganea（后加 RealVisXL），DrawService 接入双入口，自动选模型规则照规格二。
