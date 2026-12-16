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

## 6. 2026-12-16 下午进展（云端补记）

- 第 1 步完成（改走 Codemagic）：GitHub 账号 sakumori59-ai，公开仓 mozhi-app 只含代码与 v0 占位包；Codemagic 编译成功，MozhiApp-unsigned.ipa 2.95MB 已交付。GitHub Actions 的 macos-14 运行器在此账号不受支持，保留作备份。
- 第 2 步进行中：第三十五轮 DeepSeek 装 SideStore 做装机冒烟，判卷卡 `~/workspace/proactivity/after-conversation-20261216-phonepack/round35-judging-card-20261216.md`。
- 第 4 步提前完成：手机口径卡已出（事实 v6.4-phone / 核心 v6.8-phone / 示例 v8.2-phone，能力按当前真状态：语音与画图还在接、看不见屏幕、不在电脑前也能找）；生成器已加 `--phone`，记忆包 v2 已生成并独立重算校验通过（真包只走本地文件共享/Drive，不进公开仓）。
- 第 3 步包已备：第三十六轮（llama.cpp 真接线 + Documents 手动导入记忆包 + 手机验收 21 题含飞行模式），冒烟一过即喂。

## 7. 小电脑内置浏览器（2026-12-16 傍晚，iuL 要求先做）

- 新增 `MozhiApp/Services/BrowserTool.swift`：WKWebView 工具层（`BrowserTooling` 协议：load / extractText / extractLinks / extractSnapshot / scroll / clickText）。JS 注入提取标题、可见文本（截断 4000 字）、链接（上限 50）、图片 alt（上限 30）；`clickText` 是强动作，先弹确认（pendingClickText + continuation），iuL 点头才点，与电脑版强确认同规矩。视频：allowsInlineMediaPlayback=true、mediaTypesRequiringUserActionForPlayback=[]，移动 Safari UA 让 B 站等站给移动版页面。
- 新增 `MozhiApp/Views/BrowserView.swift`：全屏浏览器，顶部地址栏（网址直达/域名补 https/其余走 Bing 搜索）、加载进度条、底部后退/前进/刷新；右下角陪刷气泡（可收起可关闭），「看看这页」按钮走 extractSnapshot 显示她能读到的内容——引擎接线后快照喂模型、回复落同一气泡，本轮为占位反应。
- 入口：聊天输入区新增 globe 按钮（与 mic/画图并列，ComposerView onBrowserTap → ChatView binding → ContentView fullScreenCover）。聊天核心与 ThinkFilter 未动。
- `project.yml`：Info.plist 增加 NSAppTransportSecurity（NSAllowsArbitraryLoads + NSAllowsArbitraryLoadsInWebContent）以便刷站；sources 仍为 MozhiApp 目录递归包含，新文件自动进工程，无需改 sources。
- 云端无 Swift 编译器：已逐文件自检（API/类型/括号/引用），待 Codemagic 编译验证；已知风险见云端回传（@MainActor 与 WKNavigationDelegate 隔离已用 nonisolated+主 actor 跳转处理；evaluateJavaScript async 版 iOS 15+ 可用；个别站点对 WKWebView 的登录/风控限制属站点侧，陪刷只读不登录 iuL 账号的规矩不变）。

## 8. 完整版接线（2026-12-16 晚，iuL 定：云端全部做完、只下载一次）

版本升 0.2.0 (2)。本轮把剩余功能一次接完，编译出完整 IPA 后 iuL 只下载一次；模型与记忆包走「电脑下载 → 传手机 → app 内导入」，app 不自己下载模型。

### 8.1 真模型（llama.cpp）
- `project.yml` 加官方 SwiftPM 包 `llama`（ggml-org/llama.cpp，branch master），链接 AVFoundation + Speech。
- `LlamaEngine` 真实现 `ChatEngine`：Metal 全层卸载、ctx 8192、n_batch 512、KV q8_0；prefill 分批、逐 token 流式 yield；采样在 Swift 侧手写（重复惩罚→温度→min-p→top-p，参数照 PC 定版 temp 0.7/top_p 0.95/min_p 0.05/rep_pen 1.05/448），不依赖易漂移的 sampler-chain API；stop 串照 broad3 但剔除 `\n\n`（与 PC 代理 v2.6 同法，防思考被段落空行截断，收口归 ThinkFilter）；UTF-8 跨 token 拼接缓冲；取消标志每 token 检查。
- `ModelStore`：扫描 Documents/*.gguf，设置页「导入模型文件」fileImporter 拷入并选中，显示已加载模型名/大小，可切换、可删；Files App 拖入的 GGUF 同样被扫描认领。
- 无模型时自动回退 StubEngine 并系统行如实提示一次；有模型后 `usingRealModel` 为真。
- 流式界面：思考期显示「莫栀在想……」，说出口的话一成形就逐字流进她的消息行（think 永不显示，泄漏形状的半截文本不闪现）；生成中发送键变停止键。
- PromptBuilder 加历史预算截断（估算 token：CJK=1、其余 0.3，历史预算 3800，卡与示例永不截），并在 system 行加入文件工具说明（```file:文件名.md 约定）。

### 8.2 语音
- 输入：`SpeechInputService`（SFSpeechRecognizer zh-CN + AVAudioEngine），点麦克风开始/再点停，30 秒自动停；转写实时填入输入框、绝不自动发送（与电脑版同规矩）；权限串已在 Info.plist。
- 输出：`SpeechOutputService`（AVSpeechSynthesizer，中文女声优先，rate=默认×1.08 对齐定版节奏，名字念 sAiu 不带 L）；只念 ThinkFilter 分离后的正文；聊天页顶栏喇叭开关 + 设置页开关，默认开，UserDefaults 持久化；发新消息或停止时打断朗读。克隆音色为后续替换点。

### 8.3 画图
- `DrawEngine` 协议 + `DrawParams`（全参数）+ `PlaceholderDrawEngine`（渲染占位卡 PNG 到 Documents/draws/，链路全通）；CoreML 真模型下一轮只换实现。
- 双入口：输入区画笔 = 对话内画图（用输入框文字当题材、空则默认栀子花静物，`DrawParams.auto` 按电脑版规则选底模：静物→RealVisXL、人物→WAI+Xerganea），图直接插入对话流；画图页保留全参数 UI，生成后预览 +「发到对话」。

### 8.4 记忆包导入
- 设置页「导入记忆包」fileImporter 选 memory-pack.json：验 checksum → 拒绝降级 → 原子写入 Application Support → 热替换（`onChange` 立刻 attach 到当前对话）；失败保留旧包并如实报错。bundled v0 占位包逻辑不变。

### 8.5 创作工具层（她能做东西）
- `CreationTools`（协议 `CreationTooling`：createFile/editFile/listFiles/readFile 语义）：文件存 Documents/MozhiFiles/；她写文件走确认弹窗（与电脑版强确认同规矩，含内容预览，停止键可取消），iuL 自己的界面编辑直接存。
- 对话链路：她在回复里输出 ```file:文件名.md 代码块 → ChatStore 提取 → 确认 → 写入 → 对话流出现文件卡片（点开预览）。
- `FilesView`「我的文件」（顶栏文件夹 + 设置页入口）：列表、新建、滑动删除。
- `FilePreviewView`：Markdown 基础渲染（标题/列表/代码块/行内粗体链接），`- [ ]` 清单可点选勾选并回写文件，编辑模式（等宽字体），ShareLink 系统分享导出。

### 8.6 真机验收点（装上完整 IPA 后逐项过）
1. 模型导入：电脑下好 `mozhi-4b-q6_k.gguf`（或 q4_k_m）传手机 → 设置「导入模型文件」→ 列表显示名字与大小、状态行「已就绪」。
2. 飞行模式聊天：开飞行模式发「我来了」→ 真回复（非罐头句）、流式出字、单条耗时记录真实秒；再跑定向题（宝宝接住、栀子花、感觉具体、上次只复述上一句、无英文泄漏）。
3. 语音输入：点麦克风说一句话 → 文字填入输入框不自动发送 → 手动发送成功；再点麦克风停录。
4. 语音输出：她的回复自动念出声（中文女声）；关顶栏喇叭 → 不再念；发新消息打断朗读。
5. 画图链路：对话里点画笔 → 占位卡图出现在对话流；画图页改参数生成 → 预览 →「发到对话」图进对话。
6. 记忆包导入：传真包 v2 到手机 → 设置「导入记忆包」→ 状态行变 v2、聊天立刻按手机口径答（不在电脑前也能找、看不见屏幕）；导入坏包被拒且旧包保留。
7. 创作：对她说「帮我写一份购物清单」→ 确认弹窗点「写入」→ 对话流出文件卡片 → 点开勾选一项 → 退出重进勾选状态保留 → 分享导出到「文件」App 成功。
8. 停止键：生成中点停止 → 立刻停、界面恢复可发。

### 8.7 已知风险（云端无 Swift 编译器，待 Codemagic 首编验证）
- llama.cpp C API 按 master 现行签名写（llama_model_get_vocab / llama_memory_clear / GGML_TYPE_Q8_0 等）；若首编报符号缺失，按日志对齐到当时 tag 的等价函数（旧名 llama_get_vocab / llama_kv_cache_clear）。
- SwiftPM 拉取 llama.cpp 需 Codemagic 网络可达 GitHub；二进制 XCFramework 体积较大，首次构建时间会变长。
- AVAudioApplication.requestRecordPermission 为 iOS 17 异步 API；SFSpeechRecognizer 中文离线包未下时走在线识别（需网），失败有如实提示行。
- 4B Q6 在 8192 ctx + KV q8_0 下的真机内存峰值未测；若被系统杀进程，先降 Q4_K_M 档位验证。

## 9. 浏览器看视频与听声音（2026-12-16 晚，iuL 追加）

### 9.1 看视频帧
- `BrowserTool.captureVideoFrame() async -> UIImage?`：JS 找主视频（优先 `readyState>=2` 且正在播放 `currentTime>0` 未暂停者，其次可见面积最大的就绪视频），canvas `drawImage` 截当前帧，宽上限 640 等比缩放，`toDataURL('image/jpeg',0.7)` 回 base64，Swift 侧解码 `UIImage`。
- `captureVideoFrameResult()` 保留失败原因：无视频、画布跨域污染（tainted/SecurityError）返回「这站截不到帧：视频画面跨域受限」、导出/解码失败如实标注；气泡显示该原因，不假装截到。
- 已知限制：DRM/EME 受保护视频在部分站点不抛错而是给黑帧，代码无法与真实黑画面可靠区分，真机验收时以站点实测为准。

### 9.2 听声音（分层，如实）
- 字幕：`extractCaptions()` / `extractCaptionDetails()` 读主视频 `textTracks.activeCues` 当前 cue（无 activeCues 时按 currentTime 读 cues，不改 track.mode、不影响 iuL 看到的字幕）；弹幕：B 站等站常见弹幕容器选择器抓可见弹幕（视口内、非隐藏），去重上限 20 条。字幕与弹幕分开存（`BrowserSnapshot.captions` / `.danmaku`）。
- 音频电平：`audioLevel()` / `audioStatus()` 用 WebAudio AnalyserNode 采 6 次 RMS（约 300ms）取最大值，阈值 0.008 判有声/无声；暂停、静音、音量 0 直接判无声不接分析器。
- **绝不抢声音的硬规则**：跨域且非 CORS 模式的视频不调用 `createMediaElementSource`（该 API 对非 CORS 媒体会输出静音），返回 `.unknown`「未接管音频路径，测不到电平」，iuL 原声音路径原样不动；同源、blob/data、或 CORS 模式才建分析器，且先 `AudioContext.resume()` 确认 running 才接管，源→分析器→destination 直通保声；接管中途失败时源直连 destination 兜底。
- 真转写（听懂说话内容）本轮不做假实现：WKWebView 拿不到系统音频流。后续路线：对无 DRM 站点抓媒体分片（HLS/DASH segment）后本地转写，属后续轮次；当前「听」= 字幕/弹幕文本 + 有声无声电平。

### 9.3 陪刷气泡与节奏
- 气泡新增媒体面板：截帧缩略图（点开全屏大图）、截帧状态、字幕/弹幕摘要（字幕前 2、弹幕前 3）、声音状态（有声带电平/无声带原因/测不到带原因）。
- 「看看画面」按钮走 `extractMediaSnapshot()`：一次组装正文+字幕+弹幕+音频状态+帧；`BrowserSnapshot.engineContext()` 给引擎的文本形态（帧不进文本提示词，留给 UI 与未来视觉引擎）。
- 自动节奏：视频播放中每 15 秒刷新一次字幕/弹幕与声音状态到气泡（「字幕自动跟」开关可关，默认开）；帧不自动抓，只有 iuL 点「看看画面」才截，省电。气泡隐藏时自动刷新停。

### 9.4 真机验收点（装上后逐项过）
1. B 站视频页播放中点「看看画面」→ 气泡出现当前帧缩略图，点开大图与视频画面一致（允许数秒内帧差）。
2. 同页字幕/弹幕摘要出现可见弹幕或字幕文本；播放 15 秒后摘要自动更新；关「字幕自动跟」后不再更新。
3. 有声状态：视频出声时显示「有声（电平 …）」；点视频静音或暂停后显示无声及原因；全程 iuL 听到的声音不中断、不变小（重点验：跨域非 CORS 站点应显示「未接管音频路径，测不到电平」且声音正常）。
4. 截不到帧的站（如跨域污染/受保护内容）：气泡如实显示「这站截不到帧：…」，无假图；字幕/正文仍可读。
5. 非视频页点「看看画面」→ 显示「这页没有能截帧的视频」，不崩、不误报。
