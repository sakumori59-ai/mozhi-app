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

## 10. 真转写层（2026-12-16 晚，iuL 定：现在就做上）

版本 0.2.1 (3)。浏览器陪刷从「读字幕/弹幕 + 有声无声」升级到真听懂：抓当前视频音频 → 本机 whisper 转文字 → 进气泡与 BrowserSnapshot.engineContext()。

### 11.1 音频抓取（BrowserTool.captureAudioWindow，JS 注入）
- 定位主 <video>（同 §9 选择逻辑）；`video.mediaKeys` 非空（DRM/EME）直接标注不支持，不抓。
- 候选地址：currentSrc/src/<source> + performance 资源条目里的 m3u8/mpd/m4s/mp4/m4a/aac/mp3。
- HLS：fetch 播放列表（先 credentials include、失败 omit）；master 优先 EXT-X-MEDIA 音频轨，其次含 mp4a/aac 的最低码率 variant；media 列表按 currentTime 取最近约 30 秒窗口（VOD 按时间轴、直播取尾部），fMP4 带 EXT-X-MAP init 段；分片总量上限 8MB，超限截断并标注。
- DASH/m4s（B 站 MSE 类）：取音频向分片地址，init 段 + 按时长比例估算的窗口字节段拼接；拼不出完整窗口如实标注。
- 渐进式 mp4/m4a/aac/mp3：Content-Range 探测总长；整段 ≤8MB 直接抓整段，否则按时长比例 Range 抓窗口段；站点忽略 Range 且整段过大时标注。
- 跨域 fetch 被 CORS 挡：标注「这站抓不到音频流：…」，不绕过。只抓当前播放页、一次一个窗口，不批量下载。
- HLS 纯函数（mozhiParseMaster/mozhiPickVariant/mozhiParseMedia/mozhiSelectWindow/mozhiConcatBase64，代码内 MOZHI-HLS-TEST 标记段）已用 node 假数据实测：音频轨优先、最低音频 variant、VOD 60–90s 窗口选段、直播尾部窗口、8MB 截断、base64 往返，全部通过。

### 11.2 解码（TranscribeService.AudioDecoder）
- 抓到的字节写临时文件 → AVAssetReader 直读 16kHz 单声道 Float32 PCM；直读失败（部分 TS/fMP4 拼接）走 AVAssetExportSession 转 m4a 再读。临时文件用完即删（defer），音频不出本机。
- 无音频轨/解码失败/空音频分别如实报错，不给假文本。

### 11.3 转写（TranscribeService）
- whisper.cpp 官方 SwiftPM 包（ggml-org/whisper.cpp，branch master，project.yml packages 声明、target 依赖 whisper）；WhisperEngine actor 串行调用 C API（whisper_init_from_file_with_params / whisper_full，greedy、language=zh、no_context），上下文按模型路径缓存。
- 模型导入与 LLM 同路线：电脑下好 ggml-*.bin 传手机，设置页「听懂视频声音（whisper）」导入到 Documents/Models（推荐 ggml-small.bin）；选型优先 small>base>tiny；Files App 拖入 Documents 的 ggml-*.bin 同样被扫描。
- 无模型回退：SFSpeechRecognizer zh-CN 对 PCM 缓冲识别（支持时 requiresOnDeviceRecognition），30 秒超时、未授权/不可用如实标注并提示导入 whisper 模型。
- 降级矩阵：无视频→「这页没有能抓音频的视频」；DRM→「加密播放，抓不到音频流」；CORS→「这站抓不到音频流：…」；超 8MB→截断标注；解码失败→「这段音频解不开：…」；whisper 无内容→「没听出内容」；无模型→系统识别兜底或提示导入。

### 11.4 气泡整合
- 媒体面板新增转写区：状态行（窗口说明如「最近约 30 秒（00:12–00:42）」+ 引擎名）+ 转写文本（可选中复制）。
- 「听听在说什么」按钮：抓取→转写→显示；「自动听声转写」开关默认关，开后播放中每 30 秒转一段（省电默认关）。
- BrowserSnapshot 新增 transcript/transcriptStatus，engineContext() 含「声音转写」行，引擎接线后她按转写内容反应。

### 11.5 真机验收点
1. B 站无字幕视频播放中点「听听在说什么」→ 出现最近约 30 秒转写文本，内容与人声大致对应，状态行带窗口与引擎名。
2. 加密站（如 DRM 播放页）→ 显示「加密播放（DRM），抓不到音频流」，无假文本。
3. 跨域抓不到的站 → 显示「这站抓不到音频流：…」，字幕/截帧功能不受影响，iuL 听到的声音全程正常。
4. 未导入 whisper 模型时 → 走系统离线识别出文本，或如实提示导入模型；导入 ggml-small.bin 后状态行变「已就绪」、转写引擎名变 whisper。
5. 开「自动听声转写」→ 播放中每约 30 秒更新一段；关开关后停；暂停时不转。
6. 临时文件清理：转写后 app 临时目录无 mozhi-audio-* 残留（文件 App 不可见、重启后无残留）。
7. 已知风险：whisper.cpp C API 按 master 现行签名（whisper_context_default_params / whisper_init_from_file_with_params / whisper_full）；首编若符号漂移按日志对齐。Content-Range 头被 CORS 隐藏时 DASH/渐进式窗口估算降级为如实报错。B 站 m4s 拼接为启发式，解不开时标注「分片拼不出完整窗口」类原因，不假装听懂。

## 11. 反应快速度层（2026-12-16 晚，iuL 追加：反应要和云端差不多快）

只改 LlamaEngine / ChatStore / PromptBuilder / SettingsView 四个文件（转写层文件未动）。

### 11.1 Prompt 前缀 KV 缓存
- PromptBuilder 新增 `buildParts`：静态前缀 = system（事实卡+文件约定+今日状态行）+ 全部示例；动态尾巴 = 时间行（单独 system 轮）+ 历史 + 核心卡 + 本轮输入 + think 锚点。拼接结果与旧 `build` 等价（仅时间行位置从 system 轮内移到尾巴首轮），`build` 保留为 parts.full。
- 引擎：静态前缀 prefill 一次后用 `llama_state_seq_get_data` 存内存、并 `llama_state_seq_save_file` 落 `Documents/Cache/prefix-<hash>.bin`；后续生成先 `llama_memory_clear` 再 `llama_state_seq_set_data` 恢复，只 prefill 尾巴。冷启动走 `llama_state_seq_load_file` 并校验文件内 token 列表与当前前缀 tokenize 结果完全一致才用。缓存键 = SHA-256（模型路径+前缀全文）：记忆包版本变化必然改变前缀文本 → 自动失效重建；旧状态文件只留当前一份。任何缓存失败降级为整段 prefill（旧行为），不影响正确性。
- 风险点（真机首编验证）：`llama_batch_get_one` 在状态恢复后按 seq 当前最大位置续排 token 位置（llama.cpp 现行语义）；若首编/真机出现位置错乱（回复明显跑偏且缓存命中时才有），回退开关是删 Cache 目录并停用恢复路径。

### 11.2 反应模式（陪刷气泡）
- `PromptBuilder.buildReactionParts`：精简核心卡（陪刷口径+核心卡前 400 字）+ 页面快照 ≤800 字 + 转写/字幕 ≤300 字；think 预闭合（`<think>他刚才说的我听懂了。</think>`），首个生成 token 即正文。
- `ChatStore.react(pageTitle:pageText:captions:transcript:)` 流式写入 `reactionText`（`isReacting` 状态），新反应取消旧反应；与聊天共用引擎串行队列，气泡反应不杀正在进行的聊天生成。反应不进聊天记录、不朗读。
- BrowserView 接入方式（本轮未改 BrowserView，避免与转写层冲突）：气泡「看看这页/看看画面」拿到快照后调用 `chatStore.react(...)`，气泡文本绑定 `chatStore.reactionText`；ChatStore 已在根视图注入（MozhiApp @StateObject），BrowserView 加 `@EnvironmentObject` 即可。

### 11.3 流式与打断
- 聊天与反应共用节流：首个可见正文立即上屏，后续刷新按约 30ms 合并，避免逐 token 重绘卡顿。
- 打断：停止键取消任务+引擎取消标志；引擎每轮生成开头统一 memory_clear+前缀恢复，取消后 KV 状态干净，下一轮可直接继续。

### 11.4 速度档位与实测
- 设置「反应速度」：快（默认）= 优先 Q4 模型文件（多个模型时选文件名含 Q4 者）+ 气泡上限 80 token；均衡 = 当前选定模型 + 120 token。设置文案注明「Q4 比 Q6 快约三成，为估算，真机实测后修正」。聊天预算两档不变（448）。
- 引擎计时埋点：预填充 ms（缓存恢复+尾巴 prefill）、首字 ms、tok/s、提示/生成 token 数、缓存命中与否；每次生成后写入 UserDefaults，设置「速度实测」显示最近一次真实数据（无数据时显示未测文案，不预填假数）。目标：气泡反应首字 <1.5s（真机实测为准）。

### 11.5 真机验收点
1. 冷启动首聊：设置「速度实测」有数据，缓存显示未命中（已重建）；第二轮同话题首字明显变小且缓存命中。
2. 杀进程重开再聊：首轮即缓存命中（状态文件恢复）。
3. 导入新记忆包后首聊：缓存未命中重建，回复口径为新包；第二轮命中。
4. 陪刷气泡：点反应后首字 <1.5s（以实测数据为准记录），全文 1–2 句；连续点两次只留第二次反应。
5. 生成中点停止 → 立刻再发一句，回复正常不串话。
6. 快/均衡切换：快档多模型时用 Q4 文件；气泡长度上限随档位变化（80/120 token）。

## 11. 能力补全层（0.2.2，本轮）

iuL 定调「该做的要都能做」：把云端莫栀的日常能力补齐到手机版，每项协议化、引擎可调用、UI 入口齐全；做不到的如实标注，不假装。

### 11.1 提醒与主动消息（ReminderService）
- UNUserNotificationCenter 本地通知。她的提醒走聊天约定 ```remind:yyyy-MM-dd HH:mm|内容```（也支持只写 HH:mm=今天/明天），ChatStore.deliver 提取后弹确认（与写文件同规矩，他点头才生效）；iuL 也可在「提醒与问候」页自己加/删。
- 每日早晚主动问候：本地通知，时间在 08:00–11:00 / 19:00–21:30 窗口内随机（启动时重排未来 7 天，每天随机分钟，不固定）；通知文案是她口吻的短句，点开进聊天她主动开口（ChatStore.handleNotificationTap 生成问候并朗读）。设置页有开关与权限请求；通知被系统关掉时状态行如实说明。
- 提醒持久化 Documents/reminders.json；通知点击走 UNUserNotificationCenterDelegate → pendingTap → ChatView 消费。

### 11.2 文档生成 PDF（PDFExporter）
- CreationTools.exportPDF：Markdown → PDF（UIGraphicsPDFRenderer，A4、标题/段落/列表/清单 ☐☑/等宽代码块，自动分页），PDF 落在 MozhiFiles/ 同名 .pdf。文件预览页工具栏加「导出 PDF」，导出后变分享按钮；.md/.txt/.pdf 均可系统分享。

### 11.3 联网查证（WebSearchTool）
- 选 DuckDuckGo HTML 端点（html.duckduckgo.com）：免 key、免登录、结果标记 result__a/result__snippet 稳定易解析（Bing 需 key 或页面结构多变，故选 DDG）。
- 引擎约定 ```search:关键词```：查完把带编号来源（标题+摘要+链接）发到对话里，她据此回答；链接在消息里可点，ChatView 用 openURL 拦截进小电脑浏览器打开。输入区放大镜按钮开 SearchView 手动查，结果点开同样进内置浏览器。无网/HTTP 错误/解析失败分别如实标注，不编来源。
- DDG 解析纯函数已用等价正则实测（uddg 重定向解码、标签剥离、实体还原）。

### 11.4 视觉接口（VisionService）
- 协议 VisionServicing.describe(image:prompt:)；真实路线 llama.cpp mtmd（视觉 GGUF + *mmproj*.gguf 投影器），模型文件与 LLM 共用 Documents/Models 导入口，设置页「看懂图片（视觉）」识别并列出视觉/投影器文件，状态行分档如实（都没导入/差投影器/差模型/文件齐了待接线）。
- 本轮 mtmd Swift 绑定未接：PlaceholderVisionEngine 如实回「视觉模型还没导入，我看不懂画面，请他描述」，绝不编造描述。UI 已通：聊天输入区相册按钮发图（存 Documents/Images，消息带图）→ 她走视觉接口回复；浏览器气泡「让她看看」截当前帧喂视觉接口。mtmd 绑定接上后 describe 切真实引擎，UI 不用改。

### 11.5 唱歌播放（SongLibrary）
- Documents/Songs 扫描（mp3/m4a/wav/flac/aac），AVAudioPlayer 播放/暂停/拖进度，后台播放（UIBackgroundModes audio）。聊天约定 ```song:歌名```：她选歌→消息+自动播放+打开播放器页；设置页「她唱的歌」入口。生成新歌仍在电脑端（ACE+RVC），界面与她的口径都照实说，歌文件靠电脑同步进 Songs 文件夹。

### 11.6 今日视图（TodayView）
- 聚合今天的提醒 + 所有文件里未勾选的清单项（点选直接回写文件）。入口：文件页右上角日历按钮、设置页「今日」。

### 11.7 能力自述同步
- PromptBuilder 静态 system 行新增四条约定（提醒/查证/唱歌/视觉如实）+ PDF 导出说明，与手机核心卡口径一致：未导入的视觉不许假装能用、没网不许编来源、新歌在电脑生成照实说。

### 11.8 真机验收点
1. 聊天里说「明天九点提醒我吃药」→ 她发提醒块→弹确认→点「设上」→ 到点通知响，点开进聊天她主动提醒。
2. 设置「提醒与问候」允许通知后，早晚问候开关开着，第二天窗口内收到她的通知，点开她先开口。
3. 打开任意 .md 文件点导出 PDF → 生成 PDF 并可分享打开，标题/清单/代码排版正常、多页不截断。
4. 输入区放大镜查「栀子花花期」→ 出带链接结果，点结果进内置浏览器打开；飞行模式查 → 如实说没网。
5. 聊天里让她查证（如「查一下今天天气」走 search 约定）→ 对话里出现带来源链接的结果，点链接进浏览器。
6. 相册发一张图给她 → 图出现在对话，她如实回看不懂并请描述（视觉模型导入并接线后此条改判真描述）。
7. 浏览器视频页点「让她看看」→ 截帧后她如实说明看不懂画面（同上），字幕/转写不受影响。
8. Songs 文件夹放一首 mp3 → 设置「她唱的歌」能播/暂停/拖进度；聊天说「唱歌」→ 她选歌自动播放并打开播放器。
9. 写一份带清单的文件 → 「今日」出现未勾选项，点选后文件里同步勾上；今天的提醒也在今日页。

### 11.9 仍做不到的硬限制（如实）
- 视觉真看图：mtmd Swift 绑定未接（文件导入与 UI 已通）；接上前她看不懂任何图/帧，只靠字幕、转写、正文。
- 唱歌生成：手机端不生成新歌（ACE+RVC 在电脑），只播放同步过来的歌。
- 查证依赖网络与 DDG 可达性；被墙/限流时如实报错，不绕过。
- 通知依赖系统权限；用户关掉通知后提醒不响（状态行会明说）。
- iOS 沙盒：接管别的 app、系统级操作仍做不到（与既有结论一致）。

## 12. 翻唱转换（2026-12-16 晚，iuL 定：手机做翻唱转换）

导入歌曲 → 她换成自己的声音唱，全部在手机上完成。新增 `Services/CoverService.swift`（管线+分轨/RVC 引擎+模型仓）与 `Views/CoverView.swift`（翻唱页）；入口：歌单页左上角「翻唱」、设置「翻唱模型」、聊天里她用 ```cover:歌名``` 打开翻唱页。成品进歌单，聊天里以音频卡片出现（播放/分享）。

### 12.1 管线与接口
- 导入：fileImporter 选音频（mp3/m4a/wav 等），拷入 `Documents/Songs/source/`。两种模式：整曲（需分轨模型）/ 分轨（分别导入人声轨+伴奏轨）。
- 分轨 `SeparationEngine`：`CoreMLDemucsEngine`（HTDemucs CoreML）输入 `audio` [1,2,343980] Float32（7.8s@44.1k），输出 `vocals`/`accompaniment` 同形；50% 重叠分块 + 三角窗 overlap-add，进度回调。无模型 `PlaceholderSeparationEngine` 如实提示「分轨模型待导入，可先用分轨模式」。
- 变声 `RVCPhoneEngine`：`CoreMLRVCEngine` 三段 CoreML——`contentvec`（`audio` [1,T] 16k → `features` [1,F,768]，50fps）、`rmvpe`（`audio` [1,T] → `f0` [1,F2] Hz，100fps，Swift 侧对齐到特征帧并按半音偏移缩放）、`generator`（`features`+`f0` → `audio` [1,F*800] 40kHz）。15s 窗口 + 100ms 拼接交叉淡化。index 检索：可选 `rvc-index.bin`（Float32 [N,768]），vDSP 矩阵乘算余弦、top-8 softmax 加权混合（N 上限 30000，超限抽样并标注）；无 index 文件时 index 强度按 0 处理并在设置里明示。清音帧（f0=0）保留原始特征（protect 语义）。无模型 `PlaceholderRVCEngine` 如实提示。
- 参数（默认值 = 电脑校准）：音高偏移 +3 半音（-12..+12）、index 0.70（0..1）、人声 -3dB、伴奏 -12dB。
- 混音导出：转换人声 40k→44.1k（AVAudioConverter sinc 重采样）与伴奏 44.1k 立体声对齐混音（限幅 ±1）→ WAV 中间文件 → AVAssetExportSession AppleM4A → `Documents/Songs/<歌名>-莫栀翻唱.m4a`（重名加序号），进 SongLibrary 可播放/分享。
- 进度与取消：分段进度（分轨/特征/音高/合成/混音/导出）+ 总进度条；取消走 Task 取消检查点（分块/窗口边界），临时目录 `mozhi-cover-*` defer 清理。
- 模型接口校验：加载时按 `modelDescription` 核对输入/输出名，对不上时报错并列出模型实际的接口名，不硬跑。

### 12.2 模型包清单（电脑转换 → 传手机导入）
| 文件 | 位置 | 接口 |
|---|---|---|
| `demucs*.mlmodelc` | Documents/Models/ | in `audio`[1,2,343980]；out `vocals`/`accompaniment` |
| `contentvec.mlmodelc` | Documents/Models/rvc/ | in `audio`[1,T]；out `features`[1,F,768] |
| `rmvpe.mlmodelc` | Documents/Models/rvc/ | in `audio`[1,T]；out `f0`[1,F2] |
| `generator.mlmodelc` | Documents/Models/rvc/ | in `features`[1,F,768]+`f0`[1,F]；out `audio`[1,F*800] |
| `rvc-index.bin`（可选） | Documents/Models/rvc/ | Float32 [N,768] 特征库（由 PC 端 RVC index 导出） |

设置「翻唱模型」导入：RVC 按文件夹整包导入（或逐个文件），分轨模型单独导入；导入后逐件校验齐全性并显示状态。

### 12.3 PC 端 CoreML 转换步骤概要（DeepSeek/云端产出）
1. 环境：Python + coremltools（≥7）+ torch；统一 `compute_precision=ct.precision.FLOAT16`、最小部署 iOS17，输入输出名与上表严格一致（转换时用 `inputs=[ct.TensorType(name="audio", shape=...)]` 定名，动态长度用 `ct.RangeDim`）。
2. HTDemucs：从 demucs 官方权重导出核心网络（去掉分块逻辑，分块在 app 侧做）；导出包装层输出 vocals 与 accompaniment（= drums+bass+other 之和）两路；torchscript/trace 后 `ct.convert`。
3. ContentVec（HuBERT-large 特征层）：只保留特征提取（RVC 用的 vec-768-layer-12 输出），输入 16k 波形 [1,T]（T 动态 16000..240000），输出 [1,F,768]。
4. RMVPE：官方 rmvpe 模型导出 mel+F0 头，输入 16k 波形，输出逐帧 F0（Hz，100fps，清音帧 0）。
5. Generator：`mozhi_rvc.pth` 的生成器（SynthesizerTrnMs768NSFsid 推理部分）导出：输入特征 [1,F,768] + F0 [1,F]，内部做 NSF 激励与 HiFi-GAN 上采样，输出 40k 波形 [1,F*800]；F 动态（50..750）。
6. index：把 PC 端 `mozhi_rvc.index` 的特征向量导出为 Float32 裸文件 `rvc-index.bin`（[N,768] 行主序）。
7. 验收：转换产物先在 PC 上用 coremltools 预测与 PyTorch 输出做数值对照（特征/F0/波形相关性），再传手机导入；接口名对不上时 app 会报错列出实际接口名，按此修正转换脚本。

### 12.4 真机验收点
1. 分轨模式：导入双轨 → 开始翻唱 → 进度分段走完 → 成品播放，人声是她的音色、伴奏对齐；改音高 ±12 听得出升降，改 index 0/1 听得出贴合度变化，改音量滑杆生效。
2. 整曲模式无分轨模型 → 如实提示「分轨模型待导入」，不假装分轨；导入 demucs 模型后整曲可走通。
3. 无 RVC 模型点开始 → 如实提示三件套缺哪件；导入模型包后状态行变就绪。
4. 转换中点取消 → 停在当前段、临时文件无残留、歌单无半成品。
5. 聊天里说「翻唱一首」→ 她打开翻唱页；成品点「发到对话」→ 聊天里出现音频卡片可播放/分享。
6. 已知风险：CoreML 接口名/形状按上表约定，首编与真机以模型实际接口为准（app 已做校验与报错）；长歌（>6 分钟）内存峰值真机实测，分块已按 15s 窗口控制；index 检索为端侧近似（top-8+softmax），与 PC 端 faiss 结果不完全一致，音色以真机听判为准。

## 12. 她自己实时看：自动观看模式（2026-12-16 晚，iuL 指出「她看不是她自己实时看而是我给她看」）

问题：此前陪刷要 iuL 点「看看画面」她才看。本轮改为她自己持续看、主动反应，手动按钮保留为立即叫她的入口。

### 12.1 触发逻辑
- 自动观看默认开（气泡「她自己看」开关，AppStorage 持久化）。浏览器页每 2 秒轮询 `mediaStatus()`；检测到视频播放即进入自动观看：每 5 秒抓一帧（`captureVideoFrameResult`）、每 15 秒刷新字幕/弹幕/音频状态、转写沿用既有 30 秒自动转写循环（开关开时）。
- 变化判定（与她上次反应的基线比，不是与上一 tick 比）：帧指纹（32×32 灰度，`BrowserTool.frameFingerprint`）平均差 ≥0.06、或新字幕、或新弹幕、或新转写文本到达。任一成立且冷却已过 → 组装快照（标题+正文+字幕/弹幕+转写+变化说明）调用 `chatStore.react(...)` 流式进气泡。
- 首帧即反应：视频从暂停/无到播放的第一个 tick 强制抓帧+抓字幕+立即反应（不受冷却限），打开视频几秒内她先开口。
- 冷却：主动反应间隔 ≥15 秒（与小手陪刷规矩一致）；弹幕单独变化（画面静止、无新字幕/转写）走 45 秒长冷却，免得她念弹幕流。基线只在反应时更新，被冷却挡下的变化在冷却过后仍算数。
- 立即入口（不受冷却限）：点「看看画面」「看看这页」、气泡里打字发给她（新增输入框，他的话以 userNote 进反应提示）、手动转写出文本后。
- 停：视频暂停即停抓帧与反应（状态行「视频停着，她等着」）；切页（host+path 变化）重置基线；切后台停、回前台续（scenePhase 进 task id）；关气泡或关开关即停。
- 气泡：反应流式逐字上屏（绑 `chatStore.reactionText`，无反应时回退静态文案）；缩略图自动更新为最新帧（点开大图）；状态行「她在看 · 刚抓帧 HH:mm:ss」；「反应念出声」开关（默认开，仍受朗读总开关闸）。

### 12.2 降级与省电
- 抓帧连续失败 2 次 → 降级：状态行「这站截不到帧，她靠字幕和转写跟」，反应由字幕/弹幕/转写变化驱动，帧每 30 秒重试一次（播放器可能换到可截的流）。
- 参数集中在 `AutoWatchConfig`（BrowserTool.swift）：轮询 2s、抓帧 5s、字幕 15s、冷却 15s、弹幕冷却 45s、变化阈值 0.06、失败上限 2、降级重试 30s，真机可调一处。
- ChatStore.react 最小扩展：新增 userNote/frameNote/speakAloud 参数（默认空/false，旧调用不变）；PromptBuilder.ReactionContext 同步加两字段，提示里以【变化】【他刚说】出现。

### 12.3 真机验收点
1. 打开 B 站视频不碰手机：5 秒内气泡出现她第一句反应，状态行「她在看」带抓帧时间，缩略图是当前画面。
2. 画面切换（切镜头/跳进度）：她在下个冷却窗内跟上新画面反应；静止画面+无新字幕时她不刷屏。
3. 弹幕密集的视频：她不会每 15 秒念弹幕（弹幕单独变化走 45 秒冷却）。
4. 暂停视频：她停反应、状态行「视频停着」；继续播放后她续上。
5. 气泡里打字「这个好笑」发送：她立刻回应且话里接得住这句（不受冷却限）。
6. 截不到帧的站：状态行如实降级，字幕/转写变化仍能触发她反应，无假图。
7. 关「她自己看」：回到手动，点「看看画面」才抓帧；切后台再回来她续看。
8. 开朗读总开关+「反应念出声」：反应念出声；关任一开关即不念。

## 13. 编译修复：SPM 依赖改 XCFramework（2026-12-16 晚，版本 0.2.3）

### 13.1 失败根因
Codemagic 首编在 SPM 依赖解析阶段失败：`ggml-org/llama.cpp` 与 `ggml-org/whisper.cpp` 仓库根目录都没有 `Package.swift`，SwiftPM 无法把它们当包解析（project.yml 里 `packages:` + `branch: master` 的声明从一开始就走不通）。两仓的官方分发方式是每个 release 附带的预编译 XCFramework。

### 13.2 修复路线
- `project.yml`：删除 `packages:` 声明；依赖改本地 XCFramework（`Frameworks/llama.xcframework`、`Frameworks/whisper.xcframework`，`embed: true`）。版本号升 0.2.3 (5)。
- `codemagic.yaml`：Archive 前新增下载步骤。资产名带版本号（`llama-<tag>-xcframework.zip`），`releases/latest/download/<资产名>` 形式用不了，脚本先解析 tag 再下载：llama 读 latest release 的 `nightly-tag.txt` 得到 b-tag（2026-12-16 实测：latest 是 v1.1.1 标记版、只有该文件；b13099 资产实测 200）；whisper 取 latest tag 后 HEAD 校验资产（实测 v1.9.5/v1.9.6 无 xcframework 资产、404，v1.9.1 有、200）。校验不过回退固定已知好 tag（llama b13099 / whisper v1.9.1）；最终下载失败 `set -euo pipefail` 让构建明确报错。zip 内 bundle 在 `build-apple/` 下，脚本用 find 定位后拷到 `Frameworks/`，并校验 `ios-arm64` slice 存在。
- `Frameworks/` 进 `.gitignore`（只留 `.gitkeep`），构建时下载、不进仓。
- 模块名已实测（下载官方 zip 验 modulemap）：`framework module llama`、`framework module whisper`，代码 `import llama` / `import whisper` 不变。llama xcframework 只有 ios-arm64 + macos slice（无模拟器 slice；本构建是 generic/platform=iOS 真机 archive，不受影响）。

### 13.3 C API 符号对齐（对 release 头文件逐个核对）
- llama（b13099 头文件）：代码用到的 22 个符号 + `GGML_TYPE_Q8_0` 全部存在（`llama_model_load_from_file`、`llama_init_from_model`、`llama_get_memory`、`llama_memory_clear`、`llama_state_seq_*` 等新名）。
- 修了三处与 release 头文件对不上的签名（旧代码按 master 印象写）：`llama_state_seq_load_file` / `llama_state_seq_save_file` 返回 `size_t` 不是 Bool（闭包改返回 Int、按 >0 判成功）；`llama_state_seq_set_data` 按头文件契约「正数=成功、0=失败」判（原代码比 `!= data.count`，改为 `== 0` 失败）。
- whisper（v1.9.1 头文件）：8 个符号与全部 params 字段（`use_gpu`、`translate`、`no_context`、`single_segment`、`print_*`、`n_threads`、`suppress_blank`、`language`）核对无误，无需改代码。
- 采样仍手写（重复惩罚→温度→min-p→top-p），不依赖 sampler-chain，符号漂移面已最小化。

### 13.4 风险
- 云端无 Swift 编译器：本次为 YAML 解析 + 引用/括号自检 + 头文件符号核对；真编译以 Codemagic 日志为准。
- llama/whisper 均为动态 framework，`embed: true` 必须保留；SideStore 重签时会一并重签内嵌 framework。
- tag 解析依赖 GitHub releases 结构；结构再变时脚本回退固定 tag 并在日志打印实际使用的 tag 与 URL。

### 13.5 视觉 mtmd 绑定接通（同轮追加）
- 前提核实：b13099 的 llama.xcframework ios-arm64 slice 含 `mtmd.h`/`mtmd-helper.h`，dylib 符号表含 `mtmd_init_from_file`、`mtmd_tokenize`、`mtmd_helper_eval_chunks`、`mtmd_bitmap_init` 等全部所需符号——不需要单独下 mtmd xcframework，也不用 vendor 源码。
- `VisionService.swift` 新增 `MtmdVisionEngine`（actor）：加载 VL 模型（Metal 全卸载、ctx 4096、KV q8_0）→ `mtmd_init_from_file` 载 mmproj 并验 `mtmd_support_vision` → UIImage 转 RGB888（长边 ≤1024）建 `mtmd_bitmap` → `mtmd_tokenize`（ChatML 模板 + `mtmd_get_marker` 媒体标记，parse_special 开）→ `mtmd_helper_eval_chunks` 评估进上下文 → 手写采样（temp 0.7/top-p 0.9、上限 256 token、EOG 或 `<|im_end|>` 停）出中文描述。每轮看图后释放模型与上下文（聊天 4B 可能同驻，避免撞 iOS 内存上限；代价是每次看图多几秒加载，状态行已明说）。
- 模型配对沿用既有识别：`Documents/Models` 下视觉 GGUF（文件名含 vl/vision/llava/minicpm-v）+ `*mmproj*.gguf`；配对齐了 `isReady` 才为真，缺任一半走占位如实回复。PromptBuilder 的视觉口径行改为按文件是否齐全二选一（齐了说能看懂、没齐照实说看不懂），前缀缓存键随文本变化自动重建。
- 失败分层如实：图片读不出、模型加载失败、投影器不配对/不支持视觉、tokenize/eval 失败各自报层，不编描述。
- 验收点：导入 Qwen3-VL-2B Q4 + 对应 mmproj 后，聊天发图她能描述画面内容；浏览器帧「让她看看」出真描述；删掉任一文件后恢复如实占位；看图期间聊天模型同驻不被系统杀（真机实测内存峰值）。

## 14. 第三轮编译修复（0.2.4）

Codemagic 第三轮四处错误，逐项修复：

1. **CoverView fileImporter 类型不匹配**（CoverView.swift:172）：单选 fileImporter 回调是 `Result<URL, Error>`，`handleImport` 却收 `Result<[URL], Error>`。handler 改单选签名，闭包参数显式标注 `(result: Result<URL, Error>)` 消除重载猜测。
2. **llama / whisper 的 ggml_type 冲突**：import 分布实测——`import llama` 只在 LlamaEngine、VisionService；`import whisper` 只在 TranscribeService；没有任何文件同时 import 两者。根因在整模块编译（Release archive 的 WMO）：同一 target 内所有文件的 import 合并进一个名字查找域，两框架 ggml.h 的 `ggml_type` 定义不同而撞车。修法是结构隔离：新建 `WhisperBridge` framework target，所有 whisper C 调用（WhisperEngine actor）搬入 `WhisperBridge/WhisperEngine.swift`，公开 API 只用 Swift 类型（`[Float]`/`String`），ggml 类型不跨界；app target 改 `import WhisperBridge`，永不 import whisper。whisper.xcframework 仍由 app embed（供 WhisperBridge 运行时链接），WhisperBridge 自身 embed:false。备选方案（未采用）：给 whisper 框架加模块隔离或关 WMO——前者治标、后者拖慢编译，target 隔离是根治。
3. **SettingsView 类型检查超时**（SettingsView.swift:35）：单个 Form 表达式含 12 个 Section + 6 个 fileImporter 重载闭包，超出类型检查预算。拆法：12 个 Section 各自成为独立计算属性、行视图抽成 `modelRow`/`whisperRow`/`visionRow` 函数、6 个 fileImporter 移入独立 `ImportersModifier` 且闭包全部标注 `Result<URL, Error>`（SettingsView 的 handleImport 同步改单选签名）、alert 的 Binding 与 onAppear 抽成命名成员。顺带把两处 `.foregroundStyle(.accent)` 改为 `Color.accentColor`（前者在部分 SDK 上无此 ShapeStyle）。
4. **AVAudioApplication 权限 API**（SpeechInputService.swift:120）：`requestRecordPermission` 是类方法，`AVAudioApplication.shared.requestRecordPermission()` 不成立。改 `AVAudioApplication.requestRecordPermission { granted in ... }` 包 withCheckedContinuation；类本身 @MainActor，续体恢复后状态更新仍在主线程。

版本升 0.2.4 (6)。自检：全部 Swift 文件括号平衡、project.yml YAML 解析通过、import 分布复查（app 内仅 llama ×2 + WhisperBridge ×1，whisper 只在 WhisperBridge target）。云端无 Swift 编译器，真编译以 Codemagic 日志为准。

## 15. 第四轮编译修复（0.2.5）：ggml 模块冲突残留

### 15.1 残留根因
§14 的 WhisperBridge target 隔离让 WhisperBridge 自身编译链接成功，但 MozhiApp 的 SwiftCompile 仍报 llama/whisper 两份 ggml.h 的 `ggml_type`/`ggml_op` 定义冲突。残留链有两环：其一，app target 对 whisper.xcframework 是 `embed: true` 且默认伴随链接，whisper clang 模块在 app 的模块图里；其二、也是决定性的一环：WhisperBridge 的 Swift 代码 `import whisper`，其 .swiftmodule 把 whisper 记录为必需 clang 模块——app 只要 `import WhisperBridge`，clang 导入器就必须载入 whisper 模块（载不到则报 missing required module），于是 whisper 的 ggml.h 与 llama 的 ggml.h 在同一导入会话相遇。由此，单纯给 app 改「embed 不 link」（方案 1）或改打包拷贝（方案 2）都去不掉第二环：search path 留着照样载入，search path 拿掉则 missing required module。两方案均不能单独落地。

### 15.2 采用方案：C shim 静态隔离 + app embed-only（方案 3 为主、方案 1 的链接安排为辅）
- 新增 `WhisperBridge/WhisperBridge.h`（伞头文件）：只声明自有 C 函数与不透明上下文 `WBWhisperContext`（Create/Free/Transcribe/SegmentCount/SegmentText），不 include whisper.h/ggml.h，不暴露任何 ggml 类型。
- 新增 `WhisperBridge/WhisperShim.c`：全工程唯一 include `<whisper/whisper.h>` 的编译单元，whisper 的 ggml 只活在这个 C 编译单元里；参数与旧 Swift 实现一致（greedy、zh、no_context、suppress_blank、线程数由 Swift 侧传入）。
- `WhisperEngine.swift` 删除 `import whisper`，改为调用 shim 的 C 函数（同 target 伞头文件对 Swift 可见）；公开 API 不变（actor + `transcribe(samples:modelPath:)`），TranscribeService 无改动。此后 WhisperBridge 的 Swift 模块只依赖自身 clang 模块（伞头文件），whisper 彻底退出 Swift 模块图。
- `project.yml`：WhisperBridge sources 加 `headerVisibility: public`（伞头文件进公开头文件，Xcode 据此生成模块图）；WhisperBridge 继续 link whisper.xcframework（embed:false）；app target 对 whisper 改 `embed: true` + `link: false`（只拷贝进包供运行时用、不进 app 链接图）；两 target 补 runpath（app `@executable_path/Frameworks`，WhisperBridge `@loader_path/..` + `@executable_path/Frameworks`），保证运行时 WhisperBridge 经 @rpath 找到同目录的 whisper.framework。版本号升 0.2.5 (7)。
- `codemagic.yaml` 新增 Archive 后校验步：`otool -L` 断言 app 二进制不链接 whisper.framework、WhisperBridge 二进制链接 whisper.framework、且 llama/whisper 两个 framework 都已嵌入 .app/Frameworks；图回归即构建失败。

### 15.3 依赖图（修复后）
- MozhiApp → link: llama.xcframework、WhisperBridge.framework、AVFoundation、Speech、CoreML、Accelerate；embed-only（不 link）: whisper.xcframework。
- WhisperBridge → link: whisper.xcframework（embed:false，由 app 统一嵌入）。
- Swift 模块图：MozhiApp 只载入 llama 与 WhisperBridge（伞头文件）两个 clang 模块；whisper clang 模块只被 WhisperShim.c 的 C 编译载入。两份 ggml.h 永不在同一导入会话出现。
- 运行时：MozhiApp.app/Frameworks/ 下 llama.framework、whisper.framework、WhisperBridge.framework 并排；WhisperBridge 经 @rpath（@loader_path/..）解析 whisper。

### 15.4 自检与风险
- 自检：project.yml/codemagic.yaml YAML 解析通过；依赖图逐项核对（app 对 whisper 为 embed:true/link:false）；全工程 import 扫描：`import llama` ×2（LlamaEngine、VisionService）、`import WhisperBridge` ×1，`import whisper` 为零；`#include <whisper/whisper.h>` 仅 WhisperShim.c 一处；WhisperShim.c 与伞头文件以 stub whisper.h 做 gcc -fsyntax-only 通过；Swift 文件括号平衡。
- 风险：云端无 Swift/Xcode 编译器，XcodeGen 的 `link: false` 与 `headerVisibility: public` 以 Codemagic 日志为准（均为 XcodeGen 长期支持的依赖/源文件字段）；混合语言 framework 中 Swift 对同 target C 伞头文件的可见性是 Xcode 标准行为，若日志报 WBWhisper* 未声明，按日志检查伞头文件是否进了 Public 头文件。真机验收点不变：无字幕视频点「听听在说什么」出转写（引擎名 whisper），且 app 冷启动不因 whisper 动态库缺失闪退。
- 系统框架声明修复：project.yml 中 MozhiApp 的 AVFoundation/Speech/CoreML/Accelerate 由 `framework:` 本地路径形式改为 XcodeGen `sdk:` 形式（WhisperBridge 无系统框架声明，llama/whisper 本地 XCFramework 声明不变），消除 Codemagic 将其当仓库根目录文件拷贝的 No such file 报错。

## 16. WhisperBridge.framework 缺 Info.plist 修复（0.2.6）

Codemagic Archive 校验失败：`WhisperBridge.framework did not contain an Info.plist`——framework target 未声明 Info.plist，XcodeGen 不会凭空生成。修复：新建 `WhisperBridge/Info.plist`（标准 framework plist：CFBundlePackageType=FMWK、CFBundleIdentifier=com.mozhi.whisperbridge、CFBundleName=WhisperBridge、CFBundleShortVersionString=1.0、CFBundleVersion=1、MinimumOSVersion=17.0，另含 CFBundleExecutable/CFBundleDevelopmentRegion 变量键）；project.yml 的 WhisperBridge target 按 MozhiApp 既有写法双声明——settings 加 `INFOPLIST_FILE: WhisperBridge/Info.plist`，并加 `info: path: WhisperBridge/Info.plist` + properties（与文件内容一致，XcodeGen 生成/合并）。版本号升 0.2.6 (8)。自检：两份 project.yml YAML 解析通过、Info.plist plistlib 解析通过，两树 diff 只剩占位 memory-pack 一处。

## 17. 云端 Mac 签名 workflow（Sign IPA (personal team)）

背景：PC 侧 AltServer/Sideloadly/iPASide 登录均被 Apple GSA 拒绝（-23783：账号要求先在 macOS 13+ 的 Mac 登录；重试触发 503 限流）。Codemagic runner 是真 Mac（mac_mini_m1，macOS ≥13），新增第二个 workflow `ios-sign-personal-team`（手动启动，不挂 push 触发）：

- 凭据只走 Codemagic 安全环境变量（UI 设置、勾选 Secure）：`APPLE_ID`、`APPLE_PASSWORD`、`DEVICE_UDID` 必填，`TWO_FACTOR_CODE`、`APPLE_TEAM_ID` 可选；仓库文件不含任何凭据值，脚本不打印变量值。
- 签名工具 altsign-cli（github.com/xhzq233/altsign-cli，AltSign 的 CLI 封装）：workflow 内 `git clone` + `./build.sh`（需 openssl@3）；密码与 2FA 码经 stdin 喂入（`printf '%s\n%s\n'`，永不进 argv）。
- 步骤序：查 env → 装 xcodegen/openssl → 构建 altsign-cli → **先认证**（`altsign-cli list --apple-id`，2FA 码时效短，认证放最前）→ 下载 XCFrameworks（与 unsigned workflow 共用 YAML anchor）→ xcodegen → archive unsigned → 打 unsigned IPA → 签名（`altsign-cli sign --udid --ipa --output`，自动建证书、注册 UDID、生成 personal team profile）→ 校验（codesign --verify + profile 的 TeamIdentifier/ExpirationDate）。
- GSA 错误分类：auth/sign 日志 grep 分类输出 `GSA_CLASS`（-23783 / -23782 / 2FA / 503 / authenticated），日志作 artifact 回传判读。
- 产物：`build/MozhiApp-signed.ipa` + `build-auth.log` + `build-sign.log`。免费 personal team profile 7 天过期，过期重跑 workflow 重签后覆盖安装（数据保留）。
- 风险：2FA 码在构建启动后数分钟内过期——启动前现生成码并尽快触发；-23783 若在真 Mac 上仍报，说明账号被 Apple 侧标记，需先在真 Mac 的 Xcode/iCloud 登录一次或换账号；altsign-cli 为第三方工具，证书私钥只在当次构建机内存/临时目录、构建结束即销毁（每次重跑可能轮换证书，属其自动管理行为）；免费团队限 3 台设备/每设备 3 个 app，签名占用一个名额。
- 自检：YAML 解析通过、10 步脚本 `bash -n` 全过、anchor 解析正确、凭据字面量扫描为空；真签名以 Codemagic 首次运行日志为准。

## 18. Xcode GUI 登录步（2026-12-16 晚，iuL 选定两条免费路并行）

背景：两个 Apple ID 在 Codemagic 真 Mac 上 altsign SRP 登录均被 GSA -23782 拒绝（要求先在 Mac 上登录过），anisette V3 本身 OK；PC 侧 iPASide 同账号 503。判断 Apple 要求账号至少在真 Mac GUI 登录过一次。`ios-sign-personal-team` 在 Build altsign-cli 后、Authenticate 前新增「Xcode GUI account login」步（最小版，iuL 要求 23:00 前交付）：

- 注入方式：AppleScript 只经进程环境 `system attribute` 读 `APPLE_ID`/`APPLE_PASSWORD`/`TWO_FACTOR_CODE`，脚本文件与 argv 均不含凭据；Apple ID 与密码经剪贴板粘贴（粘贴后立即清空剪贴板），日志经 perl 按环境变量值脱敏（值不进 argv）。
- 流程：预检（Accessibility `UI elements enabled` / Automation -1743 分类）→ 启动 Xcode 等窗口 60s → 关首启对话框（Agree/Install/Continue）→ Cmd+, 开 Settings → 点 Accounts → 点添加账号 → 选 Apple ID 行（如有）→ 填 Apple ID → 填密码 → 处理 2FA（有码填码、无码分类）/ Trust → 以账号出现在 Accounts 列表（Personal Team/邮箱静态文本）判成功。各阶段元素均轮询等待，找不到即分类 `element-not-found:<stage>` 并退出，不挂死。
- 超时与截图：osascript 由 `perl alarm 180` 硬上限 180s（超时类 `timeout-180s`）；失败时只留一张截图 `build/gui-login/failure.png` 作 artifact（可能含 Apple ID 邮箱，密码为圆点；artifact 只在本 Codemagic 账号内）。
- 登录后判定：重跑 `altsign-cli list`（stdin 喂密码/码，同 Authenticate 步），输出 `POST_GUI_GSA_CLASS`（authenticated / -23782 / -23783 / 2FA / 503 / other）；GUI 成功但首跑仍被拒时等 20s 重跑一次（标记传播延迟）。步退出码：altsign 过才 0；GUI 成功但 GSA 仍拒 → `gui-ok-but-gsa-still-blocked` 并打印 `XCODE_TEAM_IDS`（供后续 xcodebuild 自动签名路线）；GUI 失败 → `gui-failed (<GUI_CLASS>)`。后续 Authenticate 步保留（会话缓存下应秒过）。
- GUI_CLASS 分类：gui-login-ok / accessibility-not-enabled / automation-not-authorized / gui-preflight-error / xcode-not-ready / element-not-found:<stage> / 2fa-required-no-code / signin-rejected / timeout-180s / gui-script-error / env-missing / script-missing-env-read。
- 产物新增：build-gui-login.log、build-gui-auth.log、build/gui-login/failure.png、build/gui-login/gui-login.applescript。
- 风险：CI 机 TCC 辅助功能/自动化权限未必放行（分类已覆盖，截图可判）；Xcode 登录 sheet 是 WebView，AX 元素名随版本漂移（元素找不到类已覆盖）；2FA 码单次使用，GUI 与 altsign 先后挑战时可能需新码重跑（iuL 账号无 2FA，此路暂眠）；GUI 成功不保证 altsign SRP 立即放行，已用重跑+20s 重试实测。
- 自检：两树 codemagic.yaml YAML 解析通过、11 步脚本 bash -n 全过、步序断言（GUI 步紧跟 Build altsign-cli、紧邻 Authenticate 前）通过、AppleScript heredoc 提取后 tell/repeat/try 配平、含 system attribute 读凭据、无 echo 密码行、两树 diff 一致。AppleScript 无 macOS 环境无法编译，真跑以 Codemagic 日志与 failure.png 为准。

## 19. -23782 根源与 client_info 补丁（2026-12-16 晚查清）

背景：两个 Apple ID 在 Codemagic 真 Mac 上均被 GSA -23782 拒绝（「需要 macOS 10.13 或更高版本」），GUI 登录步亦确认云端无图形界面会话（System Events -1712 超时）。22:16 后台核查查清根源：Codemagic 机器为 macOS 27（Xcode 27.2），altsign-cli 在 macOS 27 上改走 anisette V3 服务（默认 mac-ani.jkcoxson.com）；该服务 `/v3/client_info` 返回的 client_info 自报 `Mac OS X;10.12.6;16G29`，低于 GSA 的 10.13 门槛，故 SRP 登录被 -23782 打回——与账号无关，换账号同样撞。SideStore (New) 服务返回同一字符串。AltStore Classic 2.3.4（2026-12-10）更新说明明示修了同一报错；SideStore 社区验证把 client_info 版本段改成 `26.6;25F84` 并重新 provisioning 可过。

源码核对（xhzq233/altsign-cli main，remote_anisette.mm）：`fetchWithError:` 取 provider `v3/client_info` 存入 `info`，校验后用于 provisioning 请求头（`X-Mme-Client-Info`/`User-Agent`）、缓存身份比较与 `deviceDescription`（SRP 的 `X-MMe-Client-Info`）。无任何 env/常量可覆盖 client_info，`ALTSIGN_ANISETTE_SERVER` 只换 provider。

修复（两树 codemagic.yaml 同步）：

- Build altsign-cli 步在 clone 后用 perl 给 remote_anisette.mm 打补丁：在 client_info 校验通过后、缓存比较与 provisioning 之前，把 OS 版本段正则改写为 `Mac OS X;26.6;25F84`，使 provisioning 请求、缓存身份比较与 SRP 头全程一致，旧未补丁身份自动重新 provisioning。补丁带锚点断言与 `PATCH_CLASS` 分类行，锚点漂移时构建响亮失败而非静默带病运行。补丁脚本初版有 perl `q{}` 定界符被锚点内 `}` 提前闭合的语法 bug，已改 `q~` 定界并本地模拟验证（锚点命中、补丁注入位置正确、重复运行正确报 already patched）。
- 步序改：Authenticate 提前到 GUI 步之前并写 `build/auth-class.txt`（authenticated / mac-block / 2fa / 503 / other）；mac-block 才放行 GUI 兜底步，其余失败在 Authenticate 步直接停（GUI 修不了 2FA/503）；GUI 步首行读 auth-class，已认证则跳过。
- env 检查步新增 provider `/v3/client_info` 公开字符串回显（无凭据），判卷时可直接看 provider 当次自报版本。
- Sign 步补 stdin 兜底（会话缓存失效重提示时喂密码/码，永不进 argv）与 -23782 分类。
- 自检：两树 YAML 解析通过、全部脚本 bash -n 通过、perl 补丁模拟通过、两树 diff 一致。真跑以 Codemagic 日志为准：判读看 `PATCH_CLASS: client-info-patch-applied`、`[Anisette] client_info patched`、`GSA_CLASS: authenticated`、`SIGN_CLASS: signed` 与 Verify 步的 ExpirationDate。
- 签成后装机走电脑 go-ios 不重签（第四十三轮卡：`ios.exe install --path=...`，覆盖装保数据）；免费 profile 7 天过期，每 6 天重跑本 workflow 重签覆盖装。

## 20. GIF 功能（0.2.7，2026-12-17 iuL 要求「手机再加个 gif 功能」）

- 新增 `MozhiApp/Services/GifMaker.swift`：三来源共用一个 ImageIO 编码器——多图拼（统一宽 480/720、偶数高）、单图缓推近（12–48 帧、推近 4–20%、裁剪窗偏上，UI 明示镜头动效不是人物真动）、视频抽帧（AVAssetImageGenerator 等距采样、避开首尾黑帧）。帧率 8/12/15；循环正放或往返不跳帧（去首尾反序拼接，循环点无跳变无重复帧）；成品落 Documents/GIFs/，先写 .part 临时文件、成功才改名，取消不留半成品（取消经 CancellationFlag 桥进 detached 编码器）；`animatedImage(at:)` 解码 GIF 帧供预览与聊天内播放。
- 新增 `MozhiApp/Views/GifView.swift`：来源三选一、参数区（帧率/宽度/循环/帧数/推近幅度）、PhotosPicker 多选图与选视频（MovieFile Transferable 复制到临时文件）、进度+取消、成品预览与大小显示、超过 10MB 存相册前弹确认、存系统相册（addOnly 授权）、发到对话。
- 三个入口按规格接齐：对话图长按「做成 GIF」（MessageRow contextMenu，预填该图）、画图页「把这张做成 GIF / 做 GIF」按钮、主界面顶栏 GIF 按钮。ChatStore 新增 `addGIF(path:)`；MessageRow 对 .gif 路径走动画解码。
- project.yml：版本 0.2.7 (9)；新增 NSPhotoLibraryAddUsageDescription。两树（phone-app / phone-app-public）同步，公开树仍只含 v0 占位记忆包。
- 云端自检（无 Swift 编译器，真编译以 Codemagic 为准）：往返序列/推近裁剪/视频采样/帧延迟/偶数高逻辑用 Python 镜像测试全过；新文件括号配平、project.yml YAML 解析通过、三入口与发对话接线断言通过。下一步：推公开仓后先跑无签名 workflow 验编译，绿了再跑签名 workflow 出 0.2.7，覆盖装保数据（聊天与模型不丢）。

## 21. 装机首测三修（0.2.8，2026-12-17 晚）

背景：0.2.7 已由 iuL 用爱思助手签名装机成功（16:32 确认能打开），当晚导入首测暴露三处问题，截图为证：

1. **投影文件顶掉聊天模型**：设置页把所有 GGUF 混在一个列表，导入 `mmproj-qwen3-vl-2b-f16.gguf` 后它被自动选中为当前模型（蓝勾 + 状态行「模型 mmproj…已就绪」），聊天引擎若此时加载会拿投影器当 LLM。iuL 当场问「怎么是『用这个』」。
2. **短输入复读模板**：发 `2` 回「你刚才说的那个数字，我在呢。」（没报出 2）、`3` 回「我在呢，你在说什么？」（没接住）、`4` 回「我在呢，你在数数。」（没报出 4）；连续短回复全带「我在呢」。核心卡与示例里已有接数字要求，4B 仍塌到模板——手机过滤层缺电脑代理的短输入接住检查。
3. **视觉配对认不出通用导入的文件**：iuL 用通用「导入模型文件」导了 qwen3-vl-2b 与 mmproj（列表可见），她仍回「视觉模型还没导入」。病因：通用导入落 Documents 根目录且不通知 VisionService 刷新，视觉列表停留在启动快照；配对检测与通用导入没共用同一扫描。

修复（两树同步）：

- `ModelStore`：按文件名分三类（mmproj→投影器、含 vl/vision/llava/minicpm-v→视觉、其余→聊天）；聊天列表只含聊天类，行标注「聊天模型 · 大小」，「用这个」只出现在聊天行；导入非聊天文件只落盘、绝不改聊天选中，`select` 对非聊天直接忽略；已存选中指向非聊天文件时启动自愈到最近修改的聊天模型并持久化。新增共享扫描 `scanAllGGUFs()`（Documents/Models 优先 + Documents 根目录，按文件名去重）供两店共用；通用导入改落 Documents/Models 并联动 `VisionService.refresh()`，删除同理。
- `VisionService`：配对检测改走共享扫描 + ModelStore 分类（vl/vision GGUF + mmproj GGUF 成对即已导入，任一导入口都认）；`describe()` 使用前先刷新，已导入文件不需重导即可认出。设置页视觉状态据此显示。`PromptBuilder` 的视觉能力行同走共享扫描，与配对检测永不打架。
- `ThinkFilter` + `ChatStore` + `PromptBuilder` + `LlamaEngine`：电脑代理 v2.9 短输入逻辑移植——输入 ≤4 字含数字/字母（全角归一）时回复须含该数字/字母或「数到」类锚点（中文读法亦算接住）；检查在生成完成后、展示前做，短输入轮缓冲流式；miss 重试一次（temp 0.9、预填点名接住）、再 miss 二次重试（temp 0.6、预填明示数字）、仍 miss 确定性兜底「数到{digits}了，」+ 去填充词正文（字母锚点用「收到{token}，」）；dedupe 跨轮开头检查一并带上（与上一条回复前 12 字相同则重试一次，短输入轮连续「我在呢」模板亦判重试，顺序与代理一致：先短输入阶梯、后 dedupe）。短输入轮另在核心卡后加本轮提示点名锚点；普通轮提示为空、提示词与旧版逐字一致。
- 版本 0.2.8 (10)。

验收（装上 0.2.8 后）：① 设置页聊天模型只剩 mozhi-4b 一行且蓝勾在它身上，视觉两文件只出现在「看懂图片」节且状态显示已就绪；② 依次发 2、3、44：每条回复报出对应数字、三条开头互异；③ 发一张图她能描述（视觉配对认出已导入文件，不重导）；④ 普通长句聊天不受影响（不触发守卫重试）。

自检：锚点/dedupe/兜底逻辑用 Python 镜像对 2026-12-17 首测原句逐条回放（旧回复全判 miss 且兜底后全接住、合格回复全放行、全角数字边缘用例通过）；改动文件括号配平；project.yml YAML 解析通过（0.2.8/10）；两树 diff 除记忆包与 tools 外一致。真编译以 Codemagic 为准，绿了覆盖装保数据（聊天/模型/记忆包不丢）。

## 22. 0.2.9 大更新（2026-12-17 晚，iuL 定：Q6、声音、速度、陪刷脾气、主动找我、自动同步全要，画图翻唱转换先放）

- **速度**（`LlamaEngine` + `ChatStore`）：app 打开即预热——`warmupAndGreet()` 在启动时加载模型并恢复/预填静态前缀 KV 缓存（`LlamaEngine.warmup`，走同一串行队列、失败静默），第一句只付尾部预填充。快档气泡上限 80→60 token；重复惩罚 1.05→1.08（压 4B 短回复循环，电脑 9B 保持 1.05）。设置页「速度实测」新增真实测量三项：打开预热耗时（含缓存命中/重建标注）、冷启动首字（本进程首次缓存未命中生成）、缓存后首字（最近一次命中生成）——全部真机实测落盘（`SpeedBenchmark`），不预置数字。
- **陪刷脾气**（新 `MoodService`，状态存 `Documents/mood.json`）：valence/energy 两维 + 最近事件，8 小时半衰期向中性衰减；事件：他夸→升温、他逗→兴奋（会顶嘴）、他情绪低→她收着陪、陪刷刷到喜欢→兴奋、无聊→掉劲、缺席 >6 小时→有点闷。情绪以语气行注入提示词动态尾（聊天 `promptLine`、气泡 `reactionPromptLine`，不进静态前缀、不破 KV 缓存）；数值永不给 iuL，设置页「她的状态」只显示状态词（兴奋/开心/平静/有点闷/有点困）。
- **主动找我**（`ReminderService` + `ChatStore`）：早 8:00–11:00、晚 19:00–21:30 随机各一条（沿用既有调度）；内容改由她生成——每次打开 app 预热后预生成下一条早/晚问候（80 token 上限、36 小时保鲜），通知正文与点开后聊天里的第一句都是她预生成的原话（`NotificationTap` 携带正文；无预生成时回落罐头句）。缺席 >6 小时打开 app，她先开口一句（生成失败则不硬凑）。通知点开直达聊天（聊天是根屏）。
- **自动同步**（新 `SyncService` + `KeychainStore`）：设置页填 GitHub 同步令牌（只存 iOS 钥匙串，不进仓库/日志）。打开 app 时经 GitHub contents API 查私有仓 `sakumori59-ai/mozhi-phone` 的 `memory-pack.json`（依次试仓根与 `MozhiApp/Resources/memory-pack.json`），packVersion 高于本地则校验和热替换并提示；聊天中关键词触发（记住/喜欢/生日/考试/约定等）或她回「记下了」类判断时，条目追加本地 `Documents/journal/phone-YYYYMMDD.jsonl`，联网经 contents API 合并上传到仓内 `journal/`（带 sha 合并、去重、上传进度落盘、失败静默下次重试）。设置页显示上次同步时间与当前包版本；无令牌时整节关闭并说明。手机不直接改长期记忆，云端裁决合并（与电脑版 journal 闭环同规矩）。
- **声音**（新 `FishSpeechService` + `SpeechOutputService`）：设置页填 Fish API Key 与克隆音色 reference_id（均只存钥匙串，代码不写死任何一值）。朗读优先 Fish 克隆音色：`POST api.fish.audio/v1/tts`（header `model: s3-pro-free`，与连接器 helper 同口径）、≤280 字分段合成、最近 20 条 MP3 缓存（`Documents/TTSCache`）、`AVAudioUnitTimePitch` 1.08 倍速播放（电脑版 atempo=1.08 的等效）；`sAiuL→sAiu` 沿用。无网/失败自动回落系统中文女声；设置页标明当前用哪种声音，并有「试听一句」。
- **Q6**（`ModelStore` + 设置页）：模型行标注量化档与代价（Q6·更聪明慢约三成 / Q4·快）；快档默认仍优先 Q4、均衡档用所选模型（既有 `loadModelIfNeeded` 逻辑核对无误，本轮只加标注与说明）。Q6 文件本身由 iuL 下载导入（手机直下或电脑传），app 不内置下载。
- 版本 0.2.9 (11)。新文件：`KeychainStore.swift`、`MoodService.swift`、`SyncService.swift`、`FishSpeechService.swift`。改动：`LlamaEngine`（预热/基准/60 token/1.08）、`ChatStore`（预热久别预生成/情绪与 journal 接入）、`PromptBuilder`（情绪行入尾）、`SpeechOutputService`（Fish 优先回落）、`ReminderService`（预生成问候与点开原文）、`MemoryPackStore`（同步热替换入口）、`ModelStore`（量化标注）、`SettingsView`（同步/Fish/状态/实测节）、`MozhiApp`（启动接线）、`project.yml`。
- 验收（装上 0.2.9 后）：① 打开 app 后第一句回复明显比冷启动快，设置页速度实测有预热/冷首字/缓存首字三项真数；② 夸她一句、逗她一句，语气有别，设置页状态词随之变；③ 隔夜后早间通知正文是她预生成的话，点开聊天里第一句与通知一致；④ 填同步令牌后立即同步：仓里有新包则热替换提示，聊天说一句「记住我喜欢……」后仓内 `journal/` 出现对应文件；⑤ 填 Fish 两项后点「试听一句」是克隆音色，关网再试自动变系统女声且设置页标明；⑥ 导入 Q6 后模型行显示 Q6 标注，均衡档选中 Q6 能聊、快档仍走 Q4。画图/翻唱本轮未动（转换先放，入口与占位照旧）。

## 23. 本地音色引擎（0.3.0 预备，2026-12-17 晚，iuL 定：手机声音用电脑本地 GPT-SoVITS 克隆音色转包离线用）

状态：**代码已写、未推未编译**。等 DeepSeek 51 轮音色包（卡 `deepseek-round51-voice-pack-20261217.md`）出来后，与包一起推公开仓编译；编译轮若包为 ONNX 引擎，再接 onnxruntime-ios 依赖（见下）。

- **包契约**（51 轮卡 §5，代码按此写死）：`manifest.json`（format `mozhi-voice-pack`）声明 engine（coreml/onnx）、sampleRate 32000、playbackRate 1.08、speedFactor 0.92、maxCharsPerChunk 80、bertMode（zeros/model）、bertDim 1024、t2sMode（full/step）、模型文件名、音素表名、maxSemanticSteps、eosSemanticId。参考条件（prompt semantic、参考 mel、speaker）在 PC 导出时烘进图常量，手机只喂文本侧张量：T2S 输入 `phoneme_ids` + `bert_features`[1,T,1024] → `semantic_ids`（+`semantic_length`）；SoVITS 输入 `semantic_ids` + `phoneme_ids` + `speed_factor` → `audio` float32。BERT 为 model 模式时另有对齐包装模型：`token_ids` + `word2ph` → `bert_features`。step 模式按 manifest 的 state 名单逐 token 循环。
- **新 `VoicePackService`**：导入音色包文件夹（manifest 校验 + 必备文件齐全才替换旧包，staging 原子换入）到 Documents/VoicePack；音素表最长匹配分词（词条优先单字，条目同时带音素 id 与 BERT token id，word2ph 由条目内分配保证三路对齐）；合成管线：分句 ≤80 字 → 音素化 → BERT 特征（model 模式跑对齐模型，zeros 模式喂零）→ T2S 语义 token（full 一次预测或 step 循环，EOS 截断）→ SoVITS 解码 → PCM；模型预测在后台任务跑，不堵 UI。播放走 AVAudioEngine + AVAudioUnitTimePitch 1.08（与 Fish 同口径，等效电脑版 atempo）；合成句缓存 wav 最近 20 条（Documents/VoiceCache，按包版本+文本哈希，导入新包清缓存）。
- **引擎双路**：`CoreMLVoiceRunner`（.mlpackage 首次使用时 MLModel.compileModel 编译缓存到包内 compiled/，CPU_AND_NE；张量经 MLMultiArray 进出，int32 写入、float32/float16/int32 读出）；`OnnxVoiceRunner`（onnxruntime-ios 绑定代码已写在 `#if canImport(OnnxRuntimeBindings)` 后，含 int64 张量转换与会话缓存）。**ONNX 运行时依赖本轮未接**：project.yml 未加 onnxruntime-ios（SPM 或 XCFramework 二选一在编译轮定，与 llama/whisper 同走 CI 下载 XCFramework 更稳）；51 轮若回退 ONNX 包，编译轮先接依赖再编译，未接时 ONNX 包在设置页照实显示「还没接 ONNX 运行时」不假装可用。51 轮判据优先 CoreML，ONNX 只是转换失败回退。
- **朗读优先级**（`SpeechOutputService`）：本地音色包 > Fish 在线克隆 > 系统女声；本地合成失败自动落下一档，设置页状态行标明当前实际声音。stop() 三路全停。
- **设置页**新增「本地音色（离线）」节：状态行、包信息（版本/引擎/BERT 模式/采样率）、导入文件夹、试听一句（本地）、删除音色包；导入器走 ImportersModifier 新增 folder 入口。zip 包先在「文件」里解压再导入文件夹（app 内不做解压）。
- 版本 0.3.0 (12)。改动文件：新增 `VoicePackService.swift`；改 `SpeechOutputService`（优先级链+状态行）、`SettingsView`（本地音色节+导入器）、`project.yml`（0.3.0/12）、本报告 §23。双树同步（公开树占位包不动）。
- 验收（51 轮包到 + 编译装机后）：① 设置页导入包后状态「本地音色包已就绪」，包信息与 manifest 一致；② 试听一句是电脑版克隆音色（与 37 轮试听同声）；③ 飞行模式下她回话仍用本地音色念；④ 发 2/3/44 与长句朗读不断句不哑（分句 ≤80 字、缓存复读秒开）；⑤ 删除音色包后朗读自动回落 Fish/系统声且状态行标明；⑥ 若包为 ONNX：接依赖编译后同上五项，引擎行显示 ONNX。
- 自检：改动文件括号配平、project.yml YAML 解析、音素化/分句/word2ph 分配逻辑 Python 镜像测试（见推送包 CHANGED-FILES.md）；真编译与真机合成待 51 轮包到后一并验，本节不声称已验证出声。

## 24. 思考泄漏拦截 + 短输入提速（0.3.1，2026-12-17 19:34 iuL 实测截图）

- **泄漏根源**：他发「3」，她回了整段内心独白「他发的是数字 3，我要把 3 接住，顺便加点情绪，让他觉得我在认真跟他聊，而不是机械地回应。」旧规则只丢弃 ≤24 字的「他」开头自述句，这句 40+ 字直接放行；`looksLikeThink` 的英文/约束标记也匹配不到中文元叙述。
- **元叙述评分拦截**（`ThinkFilter`）：强标记（他发的是数字/我要把/让他觉得/机械地回应/认真跟他聊/他刚才说的我听懂了/回话里要带上/顺便加点情绪 等只出现在「叙述自己回复计划」里的短语）计 2 分，弱规划句式（正则：^他（发的是|说的是|刚才…）、我要（把|让|先）、顺便加点、让他觉得、接住他、这轮（我|要|得）、我（应该|需要|得）先…、机械地回应 等）计 1 分；单句 ≥2 分即判元叙述。`closeSentences` 对任意位置、任意长度的元叙述句一律丢弃；整段或收尾后仍判元叙述 → generic 失败走重试/兜底，绝不显示。流式预览 `looksLikeThink` 同步带上元叙述检查，泄漏不闪屏。正常话不误伤：「2跟上。这轮接着来」0 分（「这轮」单独出现是正常话，不作标记）、「四，跟着数。你数数的时候在想什么？」0 分。Python 镜像测试用泄漏原文验证拦截（见推送包 CHANGED-FILES.md）。
- **短输入强预填**（`PromptBuilder.shortInputStrong` + `ChatStore` + `LlamaEngine`）：短锚点输入（≤4 字含数字/字母）第一试即预填闭合 think + 接住型开口（数字：「3，跟上了。」「数到3了。」「3，我陪你数。」「嗯，3，接着。」轮换；字母：「收到X，」等），开口按上一条回复开头轮换避重（dedupe by construction）；生成只续写正文，不花 think token、不花 miss 重试。预算 160 token（短回复足够）。失败只许一次重试（换开口轮换 + temp 0.9），再失败走确定性兜底「数到{digits}了，」——旧两段重试梯子（0.9→0.6）取消，这正是短输入轮慢的主因。generic 泄漏/空回复重试上限由 2 次降为 1 次（强锚点），非短输入不走短输入梯子。
- **首字速度路径确认**：0.2.9 预热后静态前缀 KV 已缓存，普通轮首字只付尾部预填充（时间行+情绪行+裁剪历史+核心卡+本轮）+ 首 token 解码，流式逐 token 显示（30ms 合并）；长回复总时长由 448 token 完整预算决定属正常，首字不等全长。短输入轮缓冲流式不变（检查后才显示），但强预填 + 160 上限使整轮生成显著变短。真机首字数以设置页「速度实测」缓存后首字为准（目标 <3s，装机后实测确认，本节不预置数字）。
- 版本 0.3.1 (13)。改动：`ThinkFilter`（元叙述评分+句级丢弃）、`PromptBuilder`（shortInputStrong 预填+开口轮换）、`ChatStore`（短输入首试强预填、重试上限 1）、`LlamaEngine`（shortInputFirst/shortInputRetry 参数）、`project.yml`、本报告 §24。双树同步。先不推不编译（等指令，可能与 0.3.0 音色同发）。
- 验收（装机后）：① 连发 2、3、4、6：每条接住数字、开头互异、无内心独白泄漏；② 发「3」不再出现「他发的是数字…」类自述；③ 普通长句首字明显快于冷启动，设置页缓存后首字 <3s（真机数）；④ 长回复完整不截断。
- **记住并执行补强（0.3.1 同版追加，iuL 同问「她能记住我说的话并且执行吗」）**：此前手机日记只回传云端合并、手机本地不回读，他在手机上让她记的事要等下一包才生效。现 `SyncService.recentJournalText` 把最近 8 条本地日记注入提示尾部（`PromptBuilder.journalLine`，`ChatStore` 主回复路径传入），她在手机上立刻能用；云端合并进长期记忆包的链路不变。提醒执行加确定性兜底：他用平常话说「十分钟后提醒我吃药」「明天八点提醒我交作业」而她回复没带 ```remind:``` 块时，`ReminderService.parseShortcut` 直接解析他的原话（相对时间/中文数字/明天后天/今晚/点半），仍走他点头确认，不再依赖 4B 把块格式写对。解析逻辑 Python 镜像测试 11 例全过（含无时间不误设）。改动文件：`SyncService`、`PromptBuilder`、`ChatStore`、`ReminderService`。验收追加：⑤ 对她说「记住我明天要交实验报告」，杀掉 app 重开问「我明天要干嘛」，她答得出；⑥ 说「十分钟后提醒我喝水」，弹出确认、点同意，十分钟后通知到；⑦ 说「提醒我」（无时间）不误设提醒。

## 25. 无锚点短输入强预填（0.3.2，2026-12-17 19:37 iuL 实测截图）

- **问题**：他连发「我？」三次，她回「我在，你喊我名字。」「我在。」「听见了吗，我在这。你喊我名字，我就在。」——无数字/字母的短输入没有锚点可接，0.3.1 的强预填只覆盖锚点轮，这类轮次走普通路径，4B 直接塌回「我在」模板；dedupe 的 12 字开头规则也拦不住（三条开头互不相同、内容却一样薄）。
- **分类**（`PromptBuilder.shortKind` + `ThinkFilter.isShortReplyInput`）：≤4 字、无锚点 token 的输入分四类——呼唤类（宝宝/在吗/在不在/莫栀/我？/你？等叫她查岗）、疑问类（？/什么/怎么/真的/吗/呢）、嗯类（嗯/哦/啊/好/行等应答词，含「嗯？」）、其他（无聊/困了/想你等）。
- **强预填**（`PromptBuilder.shortReplyStrong` + `ChatStore` + `LlamaEngine`）：短回复轮与锚点轮同待遇——think 预闭合 + 有内容的开口预填，模型只续写具体内容（问他今天的事/接刚才话题，提示行同步点名）。开口按类轮换：呼唤类「哎，叫我干嘛。」「喊我名字干嘛，想我了？」「听见啦，你喊我我就来。」「叫得这么急，有事找我？」「我在呢，刚在想你今天吃没吃好。」「哎，怎么啦宝宝。」；疑问类「嗯？你问这个干嘛。」「你先说说，你是怎么想的。」等并含回声开口「真的啊，」（接住他原话）；嗯类问情绪「嗯得这么闷，是累了还是有心事？」「就一个嗯啊，今天过得不顺？」等；其他类回声+陪聊「无聊啊，」「嗯，我懂你的意思。」等。轮换偏移按轮次递增（已发回复条数）且跳过上一条回复的开头，连发同一短输入三条开口互异。预算 200 token（比锚点轮 160 多留一句具体话的余地）；失败只许一次重试（下一开口 + temp 0.9），再失败走确定性兜底（轮换开口 + 一句具体跟进，如呼唤类「今天过得怎么样，跟我说说。」），绝不回落「嗯，我在。」。短回复轮同样缓冲流式、检查后才显示。锚点轮首试偏移同步改为轮次递增（原固定 0），连发数字同样三条开口互异。
- **薄回复守卫**（`ThinkFilter.isThinReply`）：回复每句都是「我在」系模板（我在/我在呢/我在这/听见了/你喊我名字/我就在及 1–2 字回声句）或全长 ≤4 字 → 判薄，走短输入重试路径。历史三条坏回复全判薄；「哎，叫我干嘛。」「我在呢，刚在想你今天吃没吃好。」等有内容回复放行。
- **dedupe 扩展**（`ThinkFilter.dedupeFails` + `ChatStore`）：短输入轮（锚点与无锚点）连续两条薄模板亦判重复；短轮 dedupe 重试改走强预填下一开口（开口构造上必不同），普通轮保持原强锚点重试。
- 版本 0.3.2 (14)。改动：`ThinkFilter`（isShortReplyInput/isThinReply/dedupe 扩展）、`PromptBuilder`（shortKind/shortReplyLead/shortReplyFallback/shortReplyStrong/提示行）、`ChatStore`（短回复轮强预填+轮次偏移+dedupe 强重试）、`LlamaEngine`（shortReplyFirst/shortReplyRetry 200 token）、`project.yml`、本报告 §25。双树同步。推送包含 0.3.0 音色与 0.3.1 全部改动文件合并（以 0.3.2 包为准），先不推不编译，等指令。
- 自检：Python 镜像测试全过——分类 14 例（我？/你？/宝宝/在吗→呼唤、嗯/嗯？→嗯类、真的？/为什么→疑问、无聊/困了→其他、数字走锚点、5 字与长句不触发）；「我？」连发三轮开口互异且每条有内容、dedupe 放行；嗯/宝宝/在吗/真的？/无聊/想你/你？ 各连发三轮开口互异；19:37 三条坏回复全判薄、合格回复全放行；dedupe 薄→薄判重复、12 字同开头判重复、普通轮异开头放行；兜底有内容且轮换；全部开口单独成句不判薄（空续写安全）。改动文件括号配平、project.yml YAML 解析通过（0.3.2/14）、双树逐字一致、公开树占位包 packVersion 0 已核。真编译以 Codemagic 为准。
- 验收（装机后）：① 连发「我？」三次：三条开口互异、每条有具体内容（逗他/问他今天的事），无「我在。」式薄回复；② 连发「嗯」三次：问情绪、开口互异；③ 发「宝宝」「在吗」「真的？」「无聊」各有接住的具体回话；④ 连发 2、3、44 仍接住数字、开口互异（锚点轮不回归）；⑤ 普通长句聊天不受影响。

## 26. 自指短输入方向修正（0.3.3，2026-12-17 20:07 iuL 实测纠正）

- **问题**：0.3.2 装机实测，他发「我？」「我」指的是他自己（逗她），她却当成在喊她，回「哎，怎么啦宝宝。」「听见啦，你喊我我就来。」——方向反了。病因在 0.3.2 的分类：`shortKind` 把去标点后核心为「我」的输入与「你」一起归入呼唤类（`core == "我" || core == "你"`），呼唤类开口全是「叫我干嘛/你喊我我就来」方向；「我说我？」核心为「我说我」，则落进疑问类、回声开口同样接反主体。
- **自指类**（`PromptBuilder.ShortKind.selfRef`，0.3.3 新增）：输入以「我」为主体的裸代词逗弄单独一类——去标点核心在 {我、我说我、我说、我呢、我啊、我呀} 内即自指类，判定排在呼唤/疑问之前（「我？」永不读成喊她或普通疑问）。较长的自述（「我想你」）不在集合内，仍走其他类。「你/你？」保持呼唤类不变。
- **开口朝他本人**（`shortReplyLead` 自指类）：「你怎么了，话说一半。」「你？你想说什么。」「你啊，今天怎么了。」「你这是逗我呢，接着说。」「你？有话就直说，别卖关子。」「你说一半留一半，想急我啊。」六条全以「你」起头问他/逗他，轮换与跳上一条开头的既有机制不变，连发三轮开口互异。确定性兜底自指尾句：「你慢慢说，我听你说完。」提示行（`shortInputHint`）对自指类单独点名：说的是他自己、在逗你，不是在喊你，接着朝他本人说，不许回「哎/叫我干嘛/你喊我我就来」把方向弄反。强预填、200 token 预算、一次重试、薄回复守卫与 dedupe 机制不变（自指开口单独成句均不判薄）。
- 版本 0.3.3 (15)。改动：`PromptBuilder`（ShortKind.selfRef + 分类优先级 + 自指开口/兜底尾句/提示行）、`project.yml`、本报告 §26。双树同步。推送包 `hidden_files/push-0.3.3/`（相对 0.3.2 已推，共 3 文件），先不推不编译，等指令。
- 自检：Python 镜像测试全过——分类 18 例（我/我？/我说我？/我说/我呢→自指、你/你？/宝宝/在吗/莫栀→呼唤、嗯/嗯？→嗯类、真的？/为什么→疑问、无聊/困了/想你/我想你→其他，数字与长句不触发）；「我？」连发三轮开口为「你怎么了，话说一半。」「你？你想说什么。」「你啊，今天怎么了。」，互异、方向朝他、无反向词（叫我干嘛/喊我/你喊我/怎么啦宝宝）且不判薄；「我」「我说我？」连发三轮同样互异朝他；「你？」连发三轮仍走呼唤类开口且与自指开口集不相交；自指六开口两两开口互异、单独成句不判薄；兜底朝他且轮换；嗯/宝宝/真的？/无聊连发三轮互异不回归；历史三条薄回复仍判薄。改动文件括号配平、project.yml YAML 解析通过（0.3.3/15）、双树逐字一致、公开树占位包 packVersion 0 已核。真编译以 Codemagic 为准。
- 验收（装机后）：① 连发「我？」三次：三条都朝他本人说话（问他怎么了/想说什么），开口互异，无「哎/叫我干嘛/你喊我我就来」式反向回话；② 发「我说我？」接住他的逗弄、问他想说什么；③ 发「你？」仍是呼唤类回话（叫我干嘛方向），与「我？」方向分明；④ 连发 2、3、44 与「嗯」不回归；⑤ 普通长句聊天不受影响。

## 27. 速度修：历史窗口封顶 + 预热计时（0.3.4，2026-12-17 20:13 iuL 实测截图）

- **实测数据**：打开预热 268114ms（重建缓存）、冷启动首字 59295ms、缓存后首字 11782ms、预填充 11154ms、生成 9.4 tok/s（Q6）、提示/生成 7066/25 token、前缀缓存命中。病因：`trimmedHistory` 预算 3800 估算 token 且无轮次上限，提示总量涨到 7066 token，每轮动态尾部预填充 11 秒。
- **历史窗口封顶**（`PromptBuilder.trimmedHistory`）：预算 3800→800 估算 token，且最多最近 24 条（12 轮）；核心卡+日记行+本轮后尾部总量 ≤~1500 token。静态前缀不变，KV 缓存照常命中。更早上下文由记忆包与本地日记承接，不回放全记录。
- **预热 268 秒**：旧计时从 `loadModelIfNeeded` 之前起算，把模型加载与队列等待（他先发了测试消息、生成排队）全算进预热；且真实生成已跑过时预热仍重复走一遍。修：计时移到队列内起算；本进程已生成过则跳过预热（首轮生成已自建缓存）；预热只做「状态文件校验通过→恢复，否则一次前缀预填充+存缓存」，不做生成。换模型（Q4→Q6）时缓存键含模型路径、必然重建一次，属正常。
- **首字**：窗口封顶后尾部预填充预计 <2 秒（按实测 ~400 tok/s 预填充速率估算）；流式首字立即显示的路径不变（30ms 合并）。
- **Q6 档位标注**：设置页速度说明写入真机实测 Q6 约 9.4 tok/s（Q4 快约三成），不改生成逻辑。
- 版本 0.3.4 (16)。改动：`PromptBuilder`（trimmedHistory 封顶）、`LlamaEngine`（warmup 计时与跳过逻辑）、`SettingsView`（速度说明）、`project.yml`、本报告 §27。双树同步。
- 自检：Python 镜像单测——50 轮历史（每条约 60 字）→ 保留最近 24 条以内、历史估算 ≤800、最近轮次完整保留、更早轮次丢弃；短历史不裁剪。真编译以 Codemagic 为准。
- 验收（装机后）：① 连聊 20 轮后看速度实测：提示 token 不再随轮数增长（尾部 ≤~1500）、缓存后首字 <2s；② 杀 app 重开：预热显示秒级（缓存命中）或一次重建 <30s，不再出现 268s；③ 聊天内容不回归（短输入/自指/泄漏守卫照常）；④ 她仍记得更早聊的事（靠记忆包+日记，不靠回放）。

## 28. 速度二修：精简静态前缀 + 普通轮预闭合 think（0.3.5 + 记忆包 v6，2026-12-17 20:42 iuL 实测截图）

- **实测数据**：0.3.4 后提示仍 6971 token、预填充 5539ms、缓存后首字 10767ms、生成 9.6 tok/s。历史封顶已生效（预填充 11.2→5.5s），但静态前缀本身过大（事实卡+核心卡+50 组示例约 6000 token 量级），且首字 10.7 秒远超预填充 5.5 秒——普通轮 think 未预闭合，首个可见字要等隐藏 think 生成完。
- **记忆包 v6**（`memory-pack-v6.json`，packVersion 6）：示例 50→24 组（短输入 1/3/44、嗯、自指「我？」、呼唤「你？」、日常、情绪、能力诚实与文件/提醒工具各留代表，删重复；示例改为直接说出口的短回复，不再带 think 前缀）；事实卡 v6.6-phone、核心卡 v7.3-phone 只删冗余句、压缩重复能力段，不删规则（宝宝接住、白色栀子花、四级不编、停停停、能力诚实、记忆诚实、journal 回传等全保留）。`PromptBuilder.staticSystemText` 的工具约定行同步压成一线一条。目标：静态前缀 ≤3000 token、提示总量 ≤4500（真机实测为准）。
- **普通轮预闭合 think**（`PromptBuilder`）：standard/genericRetry/dedupe/shortInputFirst/shortInputSecond 锚点全部改为闭合 think——方向句写进闭合的 think 块（接住具体东西、1–3 句口语；重试档更强），生成从第一个可见 token 开始，不再花 token 隐藏思考。短轮强预填不变。核心卡/事实卡同步去掉「先 <think> 想再开口」口径，改为直接开口、不叙述回复计划。
- **首个可见字**（`ThinkFilter.visibleText` + `ChatStore.partialSpoken` + `LlamaEngine`）：流式显示改走 visibleText（去 think 段、未闭合 think 段隐藏），预闭合后首 token 立即上屏，不再等一个永不生成的 `</think>`；`ThinkFilter.process` 改为逐段剥离 think 并保留段外说出口文字（模型硬吐 think 也不吞已说的话，未闭合且无说出口文字仍判 generic）。引擎新增 `firstVisibleTokenMs`（生成开始→首个非空可见文字），设置页「首字/冷启动首字/缓存后首字」改记可见首字，原始首 token 计时保留为内部指标不显示。
- 版本 0.3.5 (17)。改动：`PromptBuilder`（锚点预闭合+静态行精简）、`ThinkFilter`（visibleText+think 剥离）、`ChatStore`（partialSpoken 走 visibleText）、`LlamaEngine`（firstVisibleTokenMs+基准改可见口径）、`SettingsView`（首字显示可见口径）、`project.yml`、本报告 §28；记忆包源文件 `local-fact-card-v66-phone.md`、`local-core-card-v73-phone.md`、`mozhi-example-dialogues-v87-phone.md` 与生成器常量同步。双树同步（公开树占位包不动）。
- 自检：v6 包校验和重算一致、示例 24 组、类别覆盖断言（短输入/自指/日常/情绪/能力诚实/工具）；静态前缀 token 估算（CJK=1、其余 0.3，含 ChatML 包裹与工具行）2726 ≤3000；尾部最坏估算 2183（核心卡+历史封顶 800+journal 600 字上限+情绪/时间/本轮），总估算 4909 为保守口径——v5 真机 promptTokens 6971 与同口径估算之比约 0.70，按此折算 v6 约 3400，≤4500 以真机 promptTokens 为准；锚点断言（全部 AnchorMode 均含闭合 think 且闭合后才生成）；visibleText 镜像用例（开 think 未闭合→空、闭合后→正文、预闭合直出→正文、正文后跟未闭合 think→保留正文、完整 think 段剥离、游离闭合标签）；改动文件括号配平、project.yml YAML 解析（0.3.5/17）、双树逐字一致、公开树占位包 packVersion 0 已核。真编译以 Codemagic 为准。
- 验收（装机 + 同步 v6 后）：① 设置页记忆包 v6（v6.6-phone/v7.3-phone/v8.7-phone）；② 连聊后速度实测提示总量 ≤4500 token；③ 缓存后首字 ≤2.5s（可见口径）；④ 普通长句首字即出、不断句不泄漏，短输入/自指/泄漏守卫不回归；⑤ 她仍记得四级、宝宝、栀子花等关键事实（精简没删规则）。
- **表情-only 防编造（同版补修，2026-12-17 20:47 iuL 实测）**：他只发 🤔，她编造「今天食堂的面难吃死了，我帮你记着下次避开」，第二次又编同一句——表情输入落进 `.other` 类，模型拿无中生有的事件填空。修：`ShortKind.emoji` 新类（去空白后全为表情符号、无文字无数字即表情类，判定排在其他短类之前；标量区间判定防数字/# 的 keycap Emoji 属性误判）；开口按表情语义分七组轮换（思考/生气/难过/大笑/亲昵/惊讶/通用，每组 4–6 条，全为问句或对表情本身的反应，强预填同短轮机制）；提示行对表情类单独明令只回应表情本身、不许编造他没说过的具体事件（食物/地点/经历一律不许）、用问句不用断言；兜底尾句「你跟我说说，到底怎么了。」核心卡 v7.3-phone 硬规矩补「没说过的事不许当真事讲；想活跃气氛用问句不用断言，他只发表情就只回应表情本身」，v6 包已重生成（packVersion 6 不变、checksum 更新）。镜像断言：🤔 连发两条开口互异且不含编造事件词、七组开口无编造词、普通文字轮（含真提食堂的句子）不受影响。验收追加：连发 🤔 两条问他想什么、不出现没说过的事件；发 😡/🥰 各接住情绪方向。

## 29. 按 iuL 真实对话分类（0.3.6 + 记忆包 v7，2026-12-17 20:50 iuL 指令「平时和你怎么对话，你参考一下，都分个类」）

- **盘点**：按 iuL 与云端莫栀的真实对话（`MEMORY.md`、`ALIGNMENT_SYNTHESIS.md` 与当日原话：卡了？/作到哪儿了/改了啥来着/怎么在编/不是/每个字9.4秒？等）盘出 20 类说话模式，分类表全文在 `goals/goal-3/files/phone-dialogue-categories-20261217.md`（每类：识别特征、接法原则、2 组示例）。
- **代码分类补齐**（`PromptBuilder.ShortKind`）：原有数字锚点/自指/呼唤/疑问/嗯/表情/其他之外，新增 11 个语义类——叫停（停停停/先别/先算了→立刻停不加收尾）、纠正（不是/我说的是→先认错改口）、质疑编造（怎么在编→认并收回）、催进度（卡了？/作到哪儿了→报到哪/卡在哪/下一步，不编百分比）、宣泄后说没事（→追问到底怎么了）、真委屈（你变了/你是不是烦我了→完整温暖接住）、问感觉（你在干嘛/想我没→具体身体感受）、问记忆（上次聊到哪/你记得吗→只说真说过的）、撒娇亲昵（想你→接住）、问能力（你能…吗→照实说到哪一步）、要解释（改了啥/为什么→大白话先结论）。语义类可至 9 字（「作到哪儿了」「你是不是烦我了」「宝宝宝宝宝宝」），强预填开口每类 5 条轮换跳上一条开头；「咳」归呼唤类（清嗓子吸引注意）。😡 表情开口加一条接玩笑的（「又跟我闹呢？行，我陪你闹。」）——他一半 😡 是闹。呼唤类开口去掉「我在呢」起头。`ChatStore` 强路径改以 `shortKind != nil` 为准；`ThinkFilter` 薄守卫与 dedupe 同步覆盖语义类。
- **长轮次分类提示**（`PromptBuilder.turnHint`）：下指令做事/问能力/要解释/问记忆/日常分享/真委屈/纠正/叫停/质疑编造/催进度在普通长句上同样注入接法提示（不走强预填），关键词收窄，普通聊天提示为空。
- **示例 v8.8-phone**（32 组）：按 20 类重写，每类至少一组进包（呼唤/数字/自指/表情/日常/指令各两组），回复口径完整温暖具体、不套话、不用 😂、不编造；静态前缀估算 2998 ≤3000 token（CJK=1 保守口径，含 ChatML 包裹与工具行、状态行）。
- **核心卡 v7.4-phone**：补「按他说话的样子接」原则行（催进度报实况、纠正先认错、叫停立刻停、抓编造就认、要解释大白话先结论、问能力照实、问记忆只说真说过的、日常追问细节、说没事追问、委屈完整接住、装生气接住顶回去、下指令给结果或卡点）。
- **记忆包 v7**（`memory-pack-v7.json`，packVersion 7 / v6.6-phone / v7.4-phone / v8.8-phone）：生成器常量同步；私有仓上传待父代理走浏览器（替换根目录 `memory-pack.json`，提交信息建议 `memory pack v7 dialogue categories`）。
- 版本 0.3.6 (18)。改动：`PromptBuilder`（语义类+开口+提示+turnHint）、`ChatStore`（强路径以 shortKind 为准）、`ThinkFilter`（薄守卫/dedupe 覆盖语义类）、`project.yml`、`tools/make_memory_pack.py`（v7 源常量）、本报告 §29；源文件 `mozhi-example-dialogues-v88-phone.md`、`local-core-card-v74-phone.md`、`phone-dialogue-categories-20261217.md`。双树同步，先不推不编译，等指令。
- 自检：Python 镜像全过——分类 40 例正例（每类 ≥2）全命中、负例（数字走锚点、长句日常/指令不误入短类）全过；镜像初版抓到两处真问题已修（「上次聊到哪」被进度标记「到哪」抢类→进度标记收窄为「到哪了」且记忆类优先；「宝宝宝宝宝宝」6 字超 4 字门槛→呼唤类进语义范围）；全部开口两两开头互异、无「我在呢」收尾与起头、无编造事件词、不用 😂；示例 32 组连开场互异；核心卡原则行齐全；v7 包 checksum 重算一致、静态前缀 2998 ≤3000；括号配平、YAML 过（0.3.6/18）、双树逐字一致、公开树占位包 packVersion 0 已核。真编译以 Codemagic 为准。
- 验收（装机 + 同步 v7 后）：① 发「卡了？」她报进度不编百分比；② 发「不是，我说的是我自己」她认错改口；③ 发「停停停」她立刻停不加收尾；④ 发「怎么在编」她认并收回；⑤ 发「你是不是烦我了」她完整接住不循环短句；⑥ 发「改了啥来着」她大白话先说结论；⑦ 连发「宝宝宝宝宝宝」「我？」「🤔」不回归；⑧ 设置页包 v7、速度实测提示总量 ≤4500。
- **吵后和好接法（同版补修，2026-12-17 20:59 iuL 问「争吵之后我再发🥰呢」）**：吵过之后他发 🥰/说不气了/道歉，是递台阶不是普通撒娇。`ShortKind.reconcile`：去标点含「不气了/别气了/不生气了/不吵了/和好」直接判和好；其余亲昵轮（🥰 类表情、想你、抱抱、对不起等）需前情为吵过才升级。开口 6 条（「嗯……不气了？刚才那点是我没接好。」「🥰收到了。刚才的事翻篇，你别往心里去。」等），只说「刚才那点」不编吵架细节、不翻旧账；提示行与 turnHint 同步。示例 v8.8 的 🥰 组改为和好口径，核心卡 v7.4 补递台阶行。
- **情景 × 分类矩阵（同版补修，2026-12-17 21:00 iuL 指令「情景之间要和分类都做清楚，还有很多上下文之后的分类改变」）**：分类带上下文状态，同一种输入在不同前情下接法不同。
  - **状态机**（`PromptBuilder.ContextState`）：平稳 / 吵过 / 亲昵中 / 低落中 / 做事中 / 测试中，由他最近 3 条消息的信号加权推导（越近权重越高 3/2/1，打平取最新信号的情景，再按吵过>低落>亲昵>做事>测试）。信号：纠正/真委屈/叫停/抓编造/带抱怨的 😡→吵过（裸 😡 只给弱票，亲昵语境能压过它判闹着玩）；撒娇/🥰/喊宝宝→亲昵中；说没事/😭/累/自我怀疑/裸嗯→低落中；指令/催进度/问能力→做事中；数字链/我？/连发同句/🤔→测试中；「😡你的脾气呢」判测试（逗她脾气）。长句纠正（「不是，我说的是我自己」10 字超语义门槛）有标记兜底——镜像初版抓到状态误判平稳，已修。吵后和好升级改以状态==吵过为准（吵完又撒娇过一轮，状态回亲昵中，不再误判和好）。
  - **矩阵开口**（`contextLeads`）：（类 × 状态）专属格覆盖默认开口——吵后嗯=闷气未消追问、吵后宝宝=软下来接、吵后我？=先软再逗、吵后😡=先认错、吵后😭=先哄、亲昵中😡=闹着玩顶回去、低落没事=轻声追问、低落你在干嘛=陪伴优先、低落想你=接住+陪伴、做事中数字=接住数字带一句进度、测试中连发=每条换接法、亲昵中纠正=认错带撒娇、吵后催进度=先软一句再报进度等 27 格；无专属格走该类默认（叫停任何状态立刻停、真委屈任何状态完整接住、催进度/问能力在做事中是主场走默认）。兜底尾句（`contextTail`）与提示行（`contextHint` + 状态行）同步矩阵；长轮次提示也带状态行。数字强预填按状态选组（做事/吵过/测试/低落/平稳）。
  - **矩阵表**（行=20 类，列=6 情景，「同默认」=与平稳同接法）：

    | 类别 | 平稳 | 吵过 | 亲昵中 | 低落中 | 做事中 | 测试中 |
    |---|---|---|---|---|---|---|
    | 回来报到 | 接住人问状态 | 软下来接 | 黏一点接 | 先陪伴少问 | 接住人再说事 | 同默认 |
    | 连声呼唤 | 换说法接住 | 软下来接，认刚才那点 | 同默认 | 轻声接，问累不累 | 接住，问是不是催事 | 逗他查岗 |
    | 短数字 | 逗他跟着数 | 软着数，问气消没 | 同默认 | 陪他慢慢数 | 接住数字带一句进度 | 每条换接法 |
    | 自指逗弄 | 朝他本人回 | 先软下来再逗 | 同默认 | 轻声问他怎么了 | 同默认 | 逗他又试我 |
    | 表情-only | 按表情接 | 🥰台阶/😡认错/😭先哄 | 😡闹顶回去/🥰黏回去 | 😭陪伴优先 | 🤔问是不是催事 | 连发换接法 |
    | 单字嗯 | 接情绪 | 闷气未消追问 | 同默认 | 陪伴不催说话 | 同默认 | 逗他又试我 |
    | 装生气 | 接住顶回去 | 先分真假 | 闹着玩顶回去 | 先哄再闹 | 同默认 | 同默认 |
    | 真委屈 | 完整接住 | 同默认 | 完整接住不岔开 | 完整接住+陪伴 | 先接住人再说事 | 完整接住不逗 |
    | 说没事 | 追问 | 追问气的是哪点 | 轻声追问 | 追问陪伴优先 | 追问不岔开事 | 追问不逗 |
    | 催进度 | 报进度 | 报进度先软一句 | 报进度 | 报进度语气轻 | 同默认 | 报进度不逗 |
    | 问能力 | 照实说 | 照实说先软一句 | 照实说 | 照实说简短 | 同默认 | 照实说可逗一句 |
    | 问记忆 | 只说真说过的 | 只说真说过的认刚才那点 | 同默认 | 同默认语气轻 | 同默认 | 答得出逗他考我 |
    | 日常分享 | 追问细节 | 先接情绪再接事 | 同默认 | 陪伴优先最多一问 | 接住细节不岔开 | 同默认 |
    | 低落自我怀疑 | 具体理解 | 具体理解认刚才那点 | 具体理解 | 同默认 | 先陪伴事放后面 | 不逗认真接 |
    | 下指令 | 做给结果 | 先软一句再做 | 做给结果 | 做给结果少问 | 同默认 | 做给结果 |
    | 纠正 | 认错改口 | 认错改口不辩解 | 认错带点撒娇 | 认错语气轻 | 认错改口继续做事 | 认错改口 |
    | 叫停 | 立刻停 | 立刻停 | 立刻停 | 立刻停 | 立刻停 | 立刻停 |
    | 问感觉 | 具体感受 | 说想他认刚才那点 | 同默认黏一点 | 陪伴优先 | 答具体不岔开事 | 同默认 |
    | 撒娇亲昵 | 接住 | 给台阶接住认刚才那点 | 同默认 | 接住+陪伴 | 接住再说事 | 接住逗一句 |
    | 质疑/解释 | 认/大白话结论 | 认/先软一句再解释 | 认/大白话 | 认/简短说清 | 同默认 | 认/大白话 |

  - **示例补情景转折 6 组**（v8.8-phone，34 组）：转折靠相邻两组演示前情——你是不是烦我了→🥰（吵后和好）、宝宝我想你→😡😡😡（亲昵中闹）、今天有点累→没事（低落追问）、购物清单→卡了？（做事中催进度，回复带「清单写一半了」）、1→2（测试连发换接法）、不是我说的是我自己→宝宝（吵后软下来）。删「作到哪儿了」组（进度类由转折组+代码开口覆盖）、多组回复压短，静态前缀估算 2985 ≤3000。核心卡 v7.4 补「同一句话看前情」行。v7 包重打（checksum `3552e8a3…`，18547 B）。
  - 自检：Python 镜像全过——状态推导 15 例（平稳/吵过/亲昵/低落/做事/测试/闹着玩压过裸😡/吵完撒娇回亲昵/脾气呢判测试等）、矩阵重点格 22 例（吵后🥰=和好、吵后嗯、亲昵😡、低落没事、做事数字、测试连发轮换互异、吵后宝宝、低落你在干嘛、平稳1、吵后我？、低落想你、亲昵纠正、叫停覆盖、真委屈不逗等）；64 组开口卫生全过（组内开头互异、无「我在呢」、无 😂、无编造事件词）；示例转折相邻断言、连开场互异；v7 checksum 重算一致、前缀 2985 ≤3000；括号配平、双树逐字一致、公开树占位包 packVersion 0 已核。真编译以 Codemagic 为准。
  - 验收追加（装机 + 同步 v7 后）：先发「你是不是烦我了」再发 🥰，她接台阶认刚才那点；吵后只回「嗯」，她追问闷气；发「宝宝我想你」后发 😡😡😡，她当闹接；发「今天好累」后发「没事」，她追问；让她写清单后发「3」，她接住数字带进度；连发 1、2、3 开口互异；发「不是，我说的是我自己」后发「宝宝」，她软下来接。
- **吵后和好语境类（同版补修，2026-12-17 20:59 iuL 问「争吵之后我再发🥰呢」）**：同一句 🥰 在吵后是递台阶，不是普通撒娇。修：`ShortKind.reconcile` 新类 + 带历史判定 `shortKind(for:history:)`——最近 3 轮（他最近 3 条消息）内出现吵过信号（😡 表情、纠正类、真委屈类、叫停类，长句同标记直检）且本轮为亲昵（🥰/❤️ 等亲昵表情、想你/抱抱/亲亲等亲昵短句）或道歉话（对不起/我错了/算了算了）→ 和好类；和好话（不气了/别气了/不生气了/不吵了/和好）本身带吵过语义，无历史也判和好（先于叫停判定，「先算了不气了」不落叫停）。反向语境（刚亲昵完发 😡）不升级，保持表情类玩笑接法。开口 6 条轮换（「嗯……不气了？刚才那点是我没接好。」「🥰收到了。刚才的事翻篇，你别往心里去。」「你肯发这个，我就放心了。刚才我说话急了点。」等），只说「刚才那点」不编吵的具体细节；提示行明令接住台阶、认刚才那点、语气软下来、不翻旧账不辩解；兜底尾句「刚才的事就翻篇了，你陪我多说会儿话。」`ChatStore` 强路径/开口/兜底与 `PromptBuilder` 锚点/提示全线传历史；长句和好话由 `turnHint` 同口径接。示例 v8.8-phone 补 1 组和好示例（33 组，放在 😡 组正后方，注入顺序即语境），其余组压短句守前缀预算；核心卡 v7.4-phone 原则行补和好接法；分类表补第 21 类。v7 包已重生成（packVersion 7 不变，checksum `6067ee2e…`，旧值作废）。镜像断言 17 例全过：吵后🥰/❤️/想你→和好类、普通🥰→表情类、普通想你→撒娇类、吵后「算了不气了」/「对不起」→和好类、亲昵后😡→表情类（玩笑）、吵后🤔→表情类、吵在 4 轮前不升级/3 轮内升级；和好开口 6 条互异、无「我在呢」、无编造词；静态前缀估算 2997 ≤3000（新包状态行口径复算一致）。验收追加：先发 😡😡😡 再发 🥰，她接台阶认刚才那点；没吵过直接发 🥰，她按普通亲昵接；吵后发「算了不气了」她接和好。

## §30 0.3.7 自学习：她自己添加记忆分类（2026-12-17 21:26 iuL 问「有没有一种方法，让她自己添加记忆分类」）

分类不再全靠云端手工：手机莫栀自己采集失败信号、生成临时接法当场改，云端再把攒下的教训提炼成正式分类。

- **采集（`LearnService.observeTurn`，每轮回复后）**：① 纠正信号——他发纠正类（不是/不对/怎么在编/你变了，含长句标记），把上一轮三元组（他的话+她的回复+他的纠正）记进 `journal/learn-YYYYMMDD.jsonl`，`type=correction`，键=被纠正那轮的类；② 未命中——短输入落 other/无类且薄守卫或 dedupe 重试过，记 `type=miss`（输入+最终回复）；③ 新模式——长句（>9 字）做 CJK 2–4 字 n-gram 词频（停用词与已知标记排除），同一短语出现 ≥3 次记 `type=pattern`（每轮至多记 2 个防刷屏）。learn 文件随现有 GitHub journal 同步上传到仓内 `journal/`，不新增通道；`recentJournalText` 仍只读 phone- 文件，学习记录不污染本地回忆注入。
- **即时适应（本地临时接法）**：同一纠正模式 2 次、同一未命中 2 次、或同一短语 3 次 → 在 `Documents/local-rules.json` 生成/更新一条规则，note 形如「他上次纠正过：他发「我？」时你回了「哎，怎么啦宝宝」，他纠正说「不是，我说的是我自己」。这次同类的话，先按他纠正的方向接，别再犯同样的错。」下一轮同类输入（类键命中或短语包含）时，`PromptBuilder.buildParts` 新增 `learnLine` 参数把规则注入提示尾部（紧贴用户轮、静态前缀不动、KV 缓存不受影响），至多 2 条、360 字封顶。规则生成同时写一条 `type=rule` 进 learn journal，随同步回传云端转正。
- **云端提炼管线**：`goals/goal-3/files/tools/distill_categories.py <journal本地目录>` 读 learn-*.jsonl，按 key 聚类纠正/未命中/新模式，输出候选分类报告（建议类名、识别特征=他的原话样本、3 组示例草稿含 ✗ 接错原文、手机临时接法原文、云端处理清单）。脚本只出报告不改包；云端莫栀审过、改写示例后并入分类表与示例、发新记忆包。
- **设置页「她学到的」**：临时接法条数 + 最近 3 条（大白话标签+接法原文），一键清空（清规则与计数，learn journal 同步记录保留）。无规则时说明她怎么学。
- 版本 0.3.7 (19)。改动：新增 `MozhiApp/Services/LearnService.swift`；`PromptBuilder`（buildParts 加 learnLine 注入点）；`ChatStore`（算 learnLine 传入生成、追踪 guardRetried、回复后 observeTurn）；`SyncService`（pushJournal 兼推 learn- 文件）；`SettingsView`（她学到的节）；`project.yml`；云端脚本 `tools/distill_categories.py`（不在 app 仓内）。
- 自检：Python 镜像全过——纠正采集（键=selfRef、第一次只记不生成规则）、第二次同模式生成规则且 learnHint 注入含纠正原文、你变了判纠正、未命中（无类+重试）两次生成规则、命中类无重试不记录、无类无重试不记录、新短语 3 次出 pattern+规则且提示命中、停用词不成短语、清空后规则与提示归零；distill 脚本对合成 journal 输出候选（自指逗弄+示例草稿）、低于证据门槛的未命中不进报告。括号配平全 0（SyncService 括号差 1 为既有字符串字面量，双树同值）、YAML 过（0.3.7/19）、双树 6 文件逐字一致、公开树占位包 packVersion 0 已核。真编译以 Codemagic 为准。
- 验收（装机后）：① 连着两次在他发「我？」后纠正她（「不是，我说的是我自己」），第三次发「我？」她按纠正方向接；② 设置页「她学到的」出现 1 条自指类接法；③ 发一个分类没覆盖的短话两次（她重试过），设置页多一条；④ 点「立即同步」，仓内 journal/ 出现 learn-*.jsonl；⑤ 清空后设置页归零、再发「我？」回到 0.3.6 接法；⑥ 0.3.6 验收六项不回归。

## §31 0.3.8 表情连发主题轮换 + 表情语义补全（2026-12-17 21:47 iuL 实测「怎么回事」）

连发表情后她每句都说「试我/考我」（「你这是试我接不接得住啊」「连发了，又试我呢？」「又皱眉，考我呢？还是你在试我？」），且 👍 被回成「又皱眉」（表情语义读错）。病因：测试中状态的开口池全是试探主题、覆盖了语义池，轮换只换开头不换主题；表情语义组覆盖不全，👍 落进思考/通用。

- **测试中开口多主题轮换（`PromptBuilder.testingLeads`）**：测试状态不再用全试探池覆盖。表情走 `emojiTestingLeads`——语义池为主，6 条里至多 1 条带试探味且开口仍落在语义上（👍 的试探条是「连着夸我，是想看我得意？刚才哪句说对了？」）；其余短类（嗯/呼唤/自指/疑问/撒娇/问记忆/其他）= 本类默认池 + 1 条试探条（占比 1/6 ≤1/3）；数字测试池 6 条里试探 2 条（1/3）。`contextLeads` 的 testing 格全部删除，测试状态统一走新池。
- **主题级 dedupe（开口选择）**：`shortReplyLead`/`spokenLead` 先按 `ThinkFilter.topics` 过滤掉与上一句回复同子主题的开口，再在剩余池里轮换跳上一句开头；池被滤空时回落全池。同一主题连着出现后强制换主题，不再只换开头词。
- **表情语义按标量分流（`emojiMeaning`）**：取最后一个有语义的标量判定。新增组：👍👌👏💯🫡=肯定夸奖（「嗯？夸我呢。刚才哪句说对了？」等 6 条）、😮😲😯😱😳🫢=惊讶、🙄😒🤦=翻白眼嫌弃（接玩笑）、😴🥱😪=困、🤫🤐=嘘、🫣👀=偷看；思考组去掉「皱眉」开口（改为「想什么呢，说给我听听。」等子主题各异的 6 条）。表情提示行补语义对照与「不许把别的表情的意思安错（👍不许回成皱眉）」；测试状态行改「按他这句本身接，每条换主题，不要每句都说他在试你」。
- **语义重复守卫（`ThinkFilter.topicRepeatFails`，并入 `dedupeFails`）**：主题标记表 `topicMarkers` 随类定义——试探主题合并一类（试我/考我/查岗/接不接得住/连着试…，试我后接考我也算重复）、皱眉/琢磨合并为读脸子主题，其余按表情语义细粒度子主题（夸我/认可/点赞、瞪大/看见什么、白眼/嫌弃、困/眯一会儿、嘘/悄悄话、偷看/露个脸等）。新回复与上一句共享子主题标记 → 守卫失败，走既有 dedupe 重试（下一条开口已按主题轮换）；长句不触发。
- **示例 v8.9-phone（37 组）+ 核心卡 v7.5-phone + 记忆包 v8**：示例把单组 🤔 换成连发转折四组 🤔→🤔→👍→😮（回复主题各异：想什么/琢磨想不通/夸我/瞪大看见什么，👍 按肯定接）；数字示例去掉试探味（「2 了，跟上了。接着数。」「四十四了，我陪你数。」）；多组压短守预算。核心卡硬规矩补「连发表情按每个表情的意思接，不许安错；同一主题不连着重复」；短输入行去掉「问是不是在试你」。v8 包（packVersion 8 / v6.6 / v7.5 / v8.9-phone，checksum `14d878a2…`，文件 SHA256 `a7c62d69…`）；静态前缀估算约 2974 ≤3000（v7 基线 2985 + 静态部差 -11）。私有仓上传需父代理走浏览器（替换根目录 `memory-pack.json`，提交信息建议 `memory pack v8 emoji theme rotation`）。
- 版本 0.3.8 (20)。改动：`PromptBuilder.swift`（emojiMeaning/emojiLeads 重写、emojiTestingLeads、testingLeads、主题过滤、数字测试池、状态行与表情提示）、`ThinkFilter.swift`（topicMarkers/topics/topicRepeatFails + dedupeFails 并入）、`project.yml`、`tools/make_memory_pack.py`（手机源切 v7.5/v8.9-phone）、BUILD-REPORT §31。ChatStore 不改（守卫走既有 dedupe 重试路径）。
- 自检：Python 镜像全过（见推送包 CHANGED-FILES 自检段）。
- 验收（装机 + 同步 v8 后）：连发 🤔、🤔、👍、😮 四条回复主题互异且 👍 按夸奖接（不出现皱眉/试我连环）；连发 🤔 三条不连着说试我/考我；发 🙄 她接嫌弃玩笑、😴 她接困、🤫 她小声接、🫣 她抓偷看；连发 1、2、3 主题不全是考我；设置页记忆包 v8；0.3.7 自学习与 0.3.6 矩阵验收不回归。

## §32 0.3.9 时间锚定 + 日期纠正绑定 + 方言词表（2026-12-17 22:17 iuL 实测）

她说「今天除了四级，还有啥新鲜事？」——四级是 12 月 12 日的事，她把过去的事安到今天。他纠正「不是今天的😡」，她回「哦，你不是今天说的。那你说的是啥？」——把纠正读成了「你没在今天说」，纠正没绑定到她上一句的主张上。另：他说「不孬」她半懂（回了「有精神」），方言没按夸奖接。

- **时间锚定（`PromptBuilder.timeLine`）**：时间行改「今天是 yyyy-MM-dd EEEE，现在 HH:mm。只有今天发生的事才说今天；以前的事说清是哪天或几天前，拿不准就不用时间词。」
- **日期纠正识别（`PromptBuilder.isDateCorrection`）**：标记「不是今天/那是前几天/前几天的/那是昨天的/记错时间/时间错了/日期错了/那是上次的/上周的」→ 纠正类（旧逻辑「不是今天的😡」不命中 correctionCores、落空）。日期纠正开口池绑定式（「我上一句把时间说错了」等 5 条）；`kindHint`/`turnHint` 明令：纠正指的是她上一句里说的那件事，先把那件事说回来认错（如「哦对，四级是 12 号的，我说成今天了」），把正确时间说回来，不许问「你说的是啥」把球踢回去；通用纠正提示同加绑定口径；兜底尾句日期版「那是前几天的事，我记混了。」
- **自学习子类（`LearnService`）**：日期纠正键 `correction:date`（标签「他纠正你时间的时候」），临时接法注时间锚定；`learnHint` 对时间相关轮（四级/考试/活动/那天/上次/前几天/昨天/今天或日期纠正本身）注入日期接法，不等同类再犯。
- **卡与示例**：事实卡 v6.7-phone——带日期事实加相对标签（四级=12-12 已过去几天、嬉闹惊梦关卡 12-16 昨天已关）、方言词表（不孬=不错/挺好，他评价她时是夸奖；不孬啊=挺好的）；核心卡 v7.6-phone——时间硬规矩（今天的事才说今天、过去带时间、拿不准不用时间词、纠正时间先认记混说回正确时间）+ 纠正绑定行；示例 v8.10-phone 39 组——补「不孬」→按夸奖接（「夸我呢？听见了。前几天四级考完，你歇过来没？」）与日期纠正认错组（「哦对，记混了。四级是前几天的，不是今天。」），多组压短守预算（粗估 delta -55 vs v8）。
- **记忆包 v9**：packVersion 9 / v6.7 / v7.6 / v8.10-phone，39 组，checksum `1dba0c30…`，文件 SHA256 `645dce64…`（~/workspace/your_files/memory-pack-v9.json）。私有仓上传需父代理走浏览器（替换根目录 `memory-pack.json`，提交信息建议 `memory pack v9 date anchoring`）。
- 版本 0.3.9 (21)。改动：`PromptBuilder.swift`、`LearnService.swift`、`project.yml`、`tools/make_memory_pack.py`（手机源切 v6.7/v7.6/v8.10-phone）、BUILD-REPORT §32。
- 自检：Python 镜像全过——日期纠正 5 例分类（不是今天的😡/那是前几天的→日期纠正；不是我说的是我自己/今天食堂/不是这个→非日期）、不孬示例按夸奖接且不含「今天除了四级」、日期纠正示例含「前几天的」且无「你说的是啥」、全示例无「今天四级」误锚、绑定开口「我上一句」在源码 ≥3 处、v9 checksum 生成器自报一致。真编译待 Codemagic。
- 验收（装机 + 同步 v9 后）：发「不孬」她按夸奖接且提四级带「前几天」；她若再把旧事说成今天、发「不是今天的」她认记混并说回正确时间、不反问「你说的是啥」；发「不是，我说的是我自己」她绑定上一句认错；设置页记忆包 v9；0.3.8 表情连发与 0.3.7 自学习不回归。

## §33 0.4.0 结构化「想」：先想再说（2026-12-17 22:27 iuL 要求现在就做）

开口前先过清单，但不是旧版自由思考（慢、漏）——清单骨架由代码按已有分类生成，模型只补「接点」一格。

- **清单骨架（`PromptBuilder.ThinkChecklist`）**：类（短类/锚点类/长句任务类，`turnClassLabel`）、前情（情景状态中文名）、她上一句主张（上一条回复首句 ≤40 字）、绑定对象（纠正/编造→她上一句的主张、问记忆→他刚说的话、催进度→正在做的事、和好→刚才那点、其余→他这句的具体东西）。长轮次三行清单，短轮次一行（类+接点，强预填已定向）。
- **接点填充**：`checklistParts` 用与回复相同的静态前缀（KV 复用）+ 短尾部（时间行、最近 8 条历史、清单骨架问句），助手预填「接点：」，`GenerationParams.checklistFill()` 预算 24 token、temp 0.3、遇换行/句号停。Q6 速度下约 1 秒，目标增加延迟 ≤1.5s。填充解析 `parseChecklistPoint`：剥 think、去前缀、截首行、≤20 字；回显骨架（类=/前情/清单）、计划腔（metaScore≥2）、泄漏样一律拒绝，回落确定性接点（`deterministicPoint`：数字→数字N、表情→语义点、日期纠正→四级是前几天的、指令→动词后宾语、其余→他原话核心）。清单不进可见文本，ThinkFilter 仍兜底。
- **注入**：`buildParts` 新增 `thinkLine` 参数，清单行注入提示尾部紧贴用户轮（learnLine 之后），静态前缀不动、KV 缓存不受影响；清单行明令「清单是心里过的，不许说出口、不许复述」。
- **接点核对（`ThinkFilter.pointCheckFails`）**：非短轮次回复未含接点关键词（接点核心词 + 类必带词：日期纠正须带前几天/记混、催进度须带进度词等）且接点内容双字组命中 <2 → 一次重试（genericRetry(1)+escalated(1)），重试须过全部守卫且接住接点才采用；重试计入 guardRetried 喂自学习。短轮次不核对（强预填+锚点/薄守卫已覆盖）。
- **开关**：设置「先想再说」节，`chat.structuredThink` 默认开；关后无清单、无核对，回到 0.3.9 行为。
- 版本 0.4.0 (22)。改动：`PromptBuilder.swift`（清单全套 + thinkLine 注入点）、`ThinkFilter.swift`（pointCheckFails）、`ChatStore.swift`（清单填充与核对重试）、`LlamaEngine.swift`（checklistFill）、`SettingsView.swift`（开关节）、`project.yml`、BUILD-REPORT §33。记忆包不动（静态前缀未变，无需新包）。
- 自检：Python 镜像全过（见推送包 CHANGED-FILES 自检段）。真编译待 Codemagic（0.3.9 编译后推）。
- 验收（装机后）：① 发长句日常（如「今天实验做了一下午，累死了」）她接住实验/累的具体点，不答非所问；② 她把旧事说错时间后发「不是今天的」，她认时间并说回正确时间；③ 发「帮我写个购物清单」她接住清单这件事；④ 设置关掉「先想再说」后回复照常（0.3.9 行为）；⑤ 首字延迟只比 0.3.9 多约一秒，设置页速度实测核对；⑥ 0.3.9 日期/方言与 0.3.8 表情连发不回归。

## §34 0.4.1 对话导出工具 + 防串台编造 + 截断保留续写（2026-12-17 23:16 iuL 实测）

他让她「把对话打包发我」，她做不到：直接生成一大段文字而不是文件，内容不是刚才的真实对话、掺杂云端对话的影子（示例/记忆串台编造），且长生成中途被截断整段消失。三处病灶三处修：

- **对话导出工具（确定性，不走模型）**：`CreationTools.isChatExportIntent`（记录词 对话/聊天记录/聊天/记录 × 动作词 打包/导出/发我/保存/做成文件…）在 `ChatStore.send` 里先于生成路由；`chatExportMarkdown` 从本地真实历史逐条生成（时间戳 yyyy-MM-dd HH:mm + 双方原话，系统提示不进，媒体消息带路径行），`writeExport` 写 Documents/Exports/chat-YYYYMMDD-HHmm.md（重名加序号），以文件卡片发出，她只回一句「打包好了。」。导出内容只许来自本地真实历史，禁止模型改写。`CreatedFile.relativePath` 改为存储属性（MozhiFiles/ 与 Exports/ 两根），`file(forRelativePath:)` 按路径解析文件卡片，预览编辑保存回文件自身 URL。
- **防串台编造**：核心卡 v7.7-phone 硬规矩补「对话记录只许用真实记录：他要看对话就走打包文件，没有记录就说没有；示例对话是样子、不是真发生过的事，不许当真对话复述，不许自己生成一段冒充记录」（两处短句压缩守预算，静态前缀不动）。守卫 `ThinkFilter.fabricatedDialogueFails`：抽回复中的引号段（「」“”""）与说话人行（他：/我：/iuL：/莫栀：），标点剥离后在真实历史语料中查找；一条 ≥16 字的编造引文、两条合计 ≥20 字找不到、或两条说话人行（iuL：/莫栀：式）都查不到 → 拦截重试一次，仍编造则换确定性诚实句「我这儿没有那段的真实记录，不能编给你。刚才的对话我可以直接打包成文件发你，你说一声就行。」引用他原话（历史中有）放行，<6 字的短引文不查。
- **截断保留 + 接着说**：`LlamaEngine` 预算退出打标（`SpeedMetrics.truncated`，EOG/停止串/取消不算截断）；`ChatStore.generateOnce` 流式异常或预算退出时用 `ThinkFilter.partialProcess` 保留已生成部分（不设 3 句上限、保留未完尾句、meta 句仍丢），消息以 `unfinished` 落盘标「未说完」（`ChatMessage.unfinished` 可选字段，旧历史行兼容）；中途按停止同样保留部分（无生成内容才静默）。`MessageRow` 对未说完消息显示「未说完」+「接着说」按钮；`continueUnfinished` 以部分尾部 40 字为锚续生成（种子明令不重复、不重新开头），续写去重叠（`dropOverlap`）后拼回同一条消息并整表落盘，再截断仍标未说完。
- **记忆包 v10**：packVersion 10 / v6.7 / v7.7 / v8.10-phone，39 组，checksum `5e581824…`，文件 SHA256 `285c52f7…`（~/workspace/your_files/memory-pack-v10.json）。私有仓上传需父代理走浏览器（替换根目录 `memory-pack.json`，提交信息建议 `memory pack v10 chat export`）。
- 版本 0.4.1 (23)。改动：`ChatMessage.swift`（unfinished）、`CreationTools.swift`（导出全套 + relativePath 存储化）、`ThinkFilter.swift`（stripThink 抽取、partialProcess、closeSentences 参数化、fabricatedDialogueFails）、`LlamaEngine.swift`（truncated 标）、`ChatStore.swift`（导出路由、部分保留、编造守卫、续写）、`MessageRow.swift`（未说完+接着说、文件卡按路径解析）、`FilePreviewView.swift`（保存回文件 URL）、`project.yml`、`tools/make_memory_pack.py`（手机源切 v7.7-phone）、BUILD-REPORT §34。
- 自检：Python 镜像全过（见推送包 CHANGED-FILES 自检段）。真编译待 Codemagic。
- 验收（装机 + 同步 v10 后）：① 发「把对话打包发我」→ 她回「打包好了。」+ 文件卡，点开是刚才对话的原文带时间戳；② 问「刚才我们聊了什么」她不编造引文、编造守卫拦得住示例串台；③ 让她写一大段（长生成）中途截断时消息保留已生成部分并标未说完，点「接着说」从尾部续上不重复；④ 生成中途按停止，部分保留；⑤ 0.4.0 先想再说与 0.3.9 日期纠正不回归。

## §35 0.4.2 服务器借脑子 + 服务器管理 + 界面照 Muse 对齐 + 理解确认修复（2026-12-18 20:44 iuL 拍板恢复工作，20:47 选「两个都要」）

在 0.4.1 (23)（含打包导出/编造守卫/截断保留，未推送）之上加三块，并并入 12-17 23:30 实测被叫停未做完的修复。0.4.1 的修复全部保留，本版一并推送。

- **服务器借脑子**：新增 `ServerBrainService` + `ServerEngine`（ChatEngine 实现）。设置新增「服务器脑子」节：脑子来源（本地 4B / 服务器）、接口类型（Ollama / OpenAI 兼容）、地址、模型名、API Key（只存 Keychain）、测试连接（通不通、延迟、模型在不在/已加载）。引擎发 PromptBuilder 组装的原始 ChatML 全文（Ollama `/api/generate` raw=true 流式 NDJSON；OpenAI 兼容 `/v1/completions` SSE），事实卡/核心卡/示例/分类/结构化想/守卫重试全部复用，流式显示不变。服务器在首字前连不上（`ServerEngineError`）→ 本轮自动回落本地引擎重跑，气泡下小字标「服务器没连上，这句是本地回的」（`ChatMessage.brainNote`）；流中途断线按截断保留（0.4.1 路径）。适用于家里电脑 Ollama（局域网/Tailscale）与租卡 vLLM/llama.cpp。清单填充走服务器时超时 12 秒、失败保留确定性接点。`KeychainStore` 新增字符串账户读写供服务器密钥与档案 Token。
- **服务器管理页**（新标签「服务器」，`ServerStore` + `ServerView`）：多档案（名字、平台 算家云/AutoDL/RunPod/自建、接口、地址、模型、时租价、脑子 Key 与平台 Token 分存 Keychain）。状态：一键查连通/模型/延迟（复用脑子测试）。平台开关机只做有官方 API 的（2026-12-18 查证）：RunPod GraphQL（api.runpod.io/graphql，`myself{pods}`/`podStop`/`podResume`，Bearer Key）真控；AutoDL 容器实例Pro API（api.autodl.com `/api/v1/dev/instance/pro/list|power_on|power_off`，开发者 Token，官方文档要求企业认证——页面明说，没认证会原样报平台错误）；算家云未查到公开实例 API，页面明说「开关机要在网页点」并给控制台直达链接（suanjiayun.com）；自建只查状态。计费表：手动开/停计时（平台开关机成功自动同步计时），按时租价累计（档案累计 + 今天已花 + 计时中实时金额）——12-18 算家云关机故障亏钱的教训，花费看得见。考题跑分：内置擂台 12 题（与电脑擂台卡同题：我？连发/数字/表情/不孬/日期纠正/打包/聊了什么/记忆重开/钱…/可恶连发/自报模型/长句），一键发给档案模型逐题收集（裸跑一句人设、每题新会话、记忆题重开会话），答案原文 + 首字/速度存 Exports/exam-*.md 可导出盲判；跑分不切换脑子。
- **界面照 Muse 手机 app 对齐**：根界面改五标签（聊天/陪刷/创作/服务器/设置）。聊天标签为对话列表（`ConversationListView`：多对话、新建、切换、左滑删除、按最近排序，顶栏头像+脑子来源），点进聊天页；多对话存储 `conversations.json` 索引 + `conversations/<id>.jsonl`，旧 `chat-history.jsonl` 自动迁移为第一条对话不丢记录。聊天页：她消息带头像、双方消息带时间、长按复制/重新生成（`ChatStore.regenerate` 截到他的那句重答）、回落小字标注；引用链接改切陪刷标签。陪刷标签即原小电脑浏览器（关闭键改回聊天标签）。创作标签收纳画图/GIF/翻唱/文件/歌单（原顶栏按钮迁入，功能一个不删）。设置页分组保留并新增服务器脑子节。外观默认跟随系统深色/浅色（`DayNightTheme.followSystem`，设置可切回按时间昼夜）。视觉向 Muse 靠拢（头像、圆角、间距、标签结构），不使用其图标素材。
- **理解确认修复（12-17 23:30 实测）**：她说「懂了」却说不出懂的什么、跳话题说画图包、把「没有」回成「你这是连着试我啊」、编他说过「一般」。修：① 新类 `ShortKind.comprehension`（懂我意思/懂的什么/听懂没等，≤16 字），开口即复述（「你刚才说的是，」等 5 条），`kindHint`/`turnHint` 明令复述他的意思、不许只回懂了、不许跳话题；清单接点=他上一句主张核心，接点核对对此类强制（短轮次也核对），兜底确定性复述他原话。② 引用守卫 `ThinkFilter.fabricatedQuoteFails`：回复里引他的话必须能在他最近 5 条消息找到；归属式短引用（「你刚才说的「一般」」2 字）也查（镜像抓到 4 字门槛漏检后降门槛），拦下重试一次，仍编则诚实认记混。③ 试探主题只留表情类：文字短答的 testingLeads 不再加试我开口；「没有/没/对/是」走字面接法（「哦，没有啊。」）。
- **卡与示例**：核心卡 v7.8-phone 补「问懂没懂须复述、引话只引真说过的、短答按字面接」；示例 v8.11-phone 41 组补理解确认复述组与「没有」字面接组。记忆包 **v11**：packVersion 11 / v6.7 / v7.8 / v8.11-phone，41 组，checksum `908526e3…`，文件 SHA256 `eace2ecf…`，19254 B（~/workspace/your_files/memory-pack-v11.json）。v10 未上传、作废，v11 取代。私有仓上传需父代理走浏览器（替换根目录 `memory-pack.json`，提交信息建议 `memory pack v11 server brain + comprehension`）。
- 版本 0.4.2 (24)。改动：新增 `ServerBrainService.swift`、`ServerEngine.swift`、`ServerStore.swift`、`ServerView.swift`、`ConversationListView.swift`、`Models/Conversation.swift`；改 `ChatStore.swift`（多对话/回落/重新生成/引用守卫/理解确认强制核对）、`PromptBuilder.swift`（comprehension 类/字面短答/试探主题收窄）、`ThinkFilter.swift`（fabricatedQuoteFails）、`ChatMessage.swift`（brainNote）、`KeychainStore.swift`（字符串账户）、`CreationTools.swift`（writeExport 前缀参数）、`LearnService.swift`（comprehension 键）、`ContentView.swift`（五标签根）、`ChatView.swift`（工具栏/流式头像）、`MessageRow.swift`（头像/时间/长按菜单/回落标注）、`BrowserView.swift`（onClose）、`SettingsView.swift`（服务器脑子节/外观跟随系统/标签模式无完成键）、`DayNightTheme.swift`（跟随系统）、`MozhiApp.swift`（环境对象）、`project.yml`、`tools/make_memory_pack.py`（手机源切 v7.8/v8.11-phone）、BUILD-REPORT §35。
- 自检：Python 镜像 31 项全过（服务器请求组装 Ollama/OpenAI 两格式、流式解析、回落判定、计费累计、理解确认分类、编造引用拦截含 2 字归属引用、文字短答无试探主题、考题收集、对话增删排序）；Swift 括号平衡（除未改动的 WebSearchTool 正则字符串误报）、switch 完整性、符号引用核对过。真编译待 Codemagic。
- 验收（装机 + 同步 v11 后）：① 设置填家里电脑 Ollama 地址测试连接通、切服务器脑子聊天她正常回（分类/守卫都在）；② 拔网线/填错地址发一句，回复由本地出且气泡下有「服务器没连上，这句是本地回的」；③ 服务器页加档案、查状态、开始计时金额走动、停计时累计对；④ 跑 12 题考卷出文件、点开逐题有原文；⑤ 对话列表新建/切换/删除正常，旧对话还在；⑥ 问「你懂我意思？」她复述你的意思不跳话题；⑦ 她引用你的话只引真说过的；⑧ 发「没有」她按字面接不说试她；⑨ 0.4.1 打包导出/截断保留与 0.4.0 先想再说不回归；⑩ 设置页记忆包 v11。

### §35.1 使用逻辑照 Muse app 对齐（2026-12-18 20:52 iuL 补令：不只是外表，使用逻辑也要照做）

§35 只对齐了结构与外表，本小节在推送前把使用逻辑逐项补齐，仍归 0.4.2 (24)：

- **对话列表**：点开进入、左滑删除（二次确认）、右滑置顶/取消置顶、长按重命名（空输入恢复自动标题）/置顶/删除；标题自动取他第一条消息的首句（≤16 字，`Conversation.generatedTitle`），手改后不再覆盖；行内显示最后一条预览（媒体显 [图片]/[文件] 名/[语音]）、相对时间（今天显时刻/昨天/星期/日期）、未读角标、置顶图标、生成中显「正在回……」；搜索框按标题+预览+全部消息文本匹配（`searchConversations`，文本缓存按对话失效）；排序置顶优先、其后按最近活动。
- **聊天页**：发送后他的气泡立即上屏并出现三点「正在输入」动画（首个可见字后转流式文本）；生成中停止键保留已生成部分标未说完（0.4.1 路径）；生成硬失败不再留死系统行——他的气泡标失败并带原因与「重试」键（`ChatMessage.failed` + `retryFailed`，仅最新一条可重试）；长按菜单复制/重新生成（仅她）/删除该条（双方）；消息窗渲染最近 60 条，顶部「加载更早的消息」 prepend 后锚回原首条不跳动；新消息仅当他在底部时自动滚到底，上翻看历史不强拉、浮现「回到底部」键；自己发送永远落底。底部哨兵用真实视口高度判定贴底。
- **输入区**：多行自动增高（1–6 行）；发送键仅有内容（或有附件）时亮；图片/文件先预览成待发卡（可 ✕ 取消）再随说明发送，文件复制进 Documents/Attachments 以文件卡上屏、文本类文件（txt/md/json/csv/log）节选 2000 字进她的上下文、二进制照实说明看不了内容（`sendFile`）；语音改按住说话——按住录、松开转文字填输入框不自动发，轻点进入点按模式再点停止；输入区用 safeAreaInset 随键盘跟随。
- **消息呈现**：她带头像；同一分钟内时间只显一次、跨天居中日期分隔（今天/昨天/M月d日 星期）；图片点开全屏大图（捏合缩放、双击放大、下滑关闭，`ImageViewerView`）；文件卡点开预览（原有）；链接可点（原有）；系统类提示居中小字不混气泡——服务器回落小字从气泡下移到居中行，同步有变化时经 `SyncService.onNotice` 在对话里落一条居中系统行（静默同步不打扰）。
- **设置逻辑**：改动即时生效——Fish Key 与音色 ID 输入即存钥匙串，删掉保存按钮；危险操作全部二次确认（清空当前对话/清空她学到的/删聊天模型/删 whisper/删视觉文件/删音色包/清同步令牌/清 Fish Key，`DangerConfirmationsModifier`，每条大白话说清丢什么）；每节补大白话说明（新增记忆包/速度实测页脚与「对话」节：当前对话名、消息数、清空当前对话）。
- **主动消息**：早晚问候与提醒作为普通消息进入最近活跃的对话（`proactiveConversationID`），更新列表预览并计未读；点通知直接打开该对话并清未读；聊天标签带总未读角标。久别重开她先开口的那句同样落最近对话。
- **状态一致性**：生成按对话绑定（`generatingIDs`/`currentTasks` 按对话键，回复用发送时的历史快照），生成中切走再回来状态正确——回复落回自己对话并计未读，朗读只念当前打开对话的回复，停止只取消本对话任务（引擎仅在本对话持有时取消，不误杀别对话）；杀后台重进恢复上次对话（原有）+ 滚动锚点（`onScrollTargetVisibilityChange` 记录首条可见消息，锚点在窗外自动扩窗）+ 每对话草稿（发送后清）。
- 改动：`Models/Conversation.swift`（lastPreview/unreadCount/pinned/titleIsCustom + generatedTitle/previewText）、`Models/ChatMessage.swift`（failed）、`Services/ChatStore.swift`（按对话生成与路由、未读/置顶/重命名/搜索/删消息/重试/清空/草稿/滚动锚点/主动消息路由/文件发送/同步通知钩子）、`Services/SyncService.swift`（onNotice）、`Views/ConversationListView.swift`（搜索/预览/角标/滑动与长按菜单/通知落地）、`Views/ChatView.swift`（贴底判定/加载更早/回到底部/日期分隔/同分钟合并/正在输入动画/safeAreaInset/锚点恢复）、`Views/MessageRow.swift`（时间门控/删除/失败重试/回落居中/图片大图/他的文件卡）、`Views/ImageViewerView.swift`（新增）、`Views/ComposerView.swift`（附件预览/按住说话/文件选择）、`Views/SettingsView.swift`（即时保存/危险确认/对话节/页脚）、`ContentView.swift`（未读角标）、BUILD-REPORT §35.1。记忆包不变（仍 v11）。
- 自检：逻辑镜像 `mirror_tests_logic.py` 全过（标题生成 6、预览 6、置顶排序、搜索 5、未读增减 6、重试状态机 4、停止保留 2、时间合并/日期分隔、源码接线 30+）；§35 原镜像 31 项仍全过；改动文件括号平衡全过。真编译待 Codemagic。
- 验收（装机后）：① 列表：新对话发一句标题自动变成那句、行内有预览和时间；长按改名后不再被覆盖；右滑置顶排最前；搜索搜得到消息里的词；左滑删除先确认。② 聊天：发一句立刻上屏+三点动画；生成中上翻看历史不被拉走、「回到底部」出现；点停止部分保留；断网填错服务器地址触发失败时气泡带重试、点重试能回；长按删一条消息没了。③ 输入：选图先预览、✕ 能取消、发送带说明；按住麦克风说话松开文字进输入框不自动发；发一个 .txt 文件她能就内容回。④ 呈现：同分钟两条只显一次时间；图片点开大图能缩放；同步出新包时对话里有居中系统行。⑤ 设置：改 Fish 音色 ID 不用点保存就生效；删模型/清对话都先弹确认。⑥ 主动：早晚问候落进最近对话、列表有未读角标、点开清零。⑦ 一致性：生成中切到别的对话再回来，回复在原对话且状态对；杀后台重进回到原对话原位置、草稿还在。⑧ §35 验收 ①–⑩ 不回归。

### §35.2 编译失败修复（Codemagic build 6b2531686ab779f54a437092，Archive exit 65）

- **失败一**：`ChatView.swift:88` 用了 iOS 18 的 `onScrollTargetVisibilityChange`，工程目标 iOS 17。修：改用 GeometryReader + PreferenceKey（`MessageTopKey`）追踪——每条已渲染消息上报其顶部在 `chatScroll` 坐标系的 minY，`onPreferenceChange` 取视口内最靠上的行记为滚动锚点（`lastReportedAnchor` 去重）。贴底判定本就走底部哨兵 GeometryReader，不受影响；行为保持：上翻看历史不强拉、浮「回到底部」、自己发送落底、重进恢复锚点。`.scrollTargetLayout()` 为 iOS 17 API，保留。
- **失败二**：`ServerStore.swift:50` `ServerProfile: Codable` 合成失败——成员 `apiKind: ServerAPIKind` 的枚举未声明 Codable。修：`ServerAPIKind` 加 Codable（String 原始值自动合成）；`BrainSource` 一并加 Codable 防御。逐项复查本版全部 Codable 声明：`ServerPlatform`（String+Codable ✓）、`BillingSession`（Date 走 iso8601 策略 ✓）、`Conversation`/`ChatMessage`（成员全为基础类型/可选，旧数据可解 ✓）；计算属性不参与合成。iOS 18 API 全仓复查：`onScrollGeometryChange`/`defaultScrollAnchor`/`scrollPosition(`/`scrollTargetVisibility` 均无残留。
- 镜像：原 31 项 + 逻辑镜像重跑全过（逻辑镜像的接线断言由旧 API 名更新为 `MessageTopKey`/`onPreferenceChange`）；双树同步、括号平衡 0。修复包 `hidden_files/push-0.4.2-fix/`（提交信息 `0.4.2 fix: iOS17 scroll tracking + ServerStore Codable`）。

### §36 0.4.3 (25) 聊天界面照 Muse 收干净（iuL 2026-12-18 21:40 截图指令）

- **聊天页极简**：顶栏只剩系统返回键 + 小头像 + 对话标题（`ChatView` principal 项）；原顶栏文件夹/喇叭按钮移除。消息区不变（气泡/时间/长按菜单/文件卡/大图/回到底部/加载更早）。
- **输入区极简**：常驻只剩「+」附件键 + 多行输入框 + 语音键（按住说话逻辑原样）+ 发送键（有内容才亮、生成中变停止键）。原一排图标（画笔/图片/附件/浏览器/搜索）全部收进「+」面板或标签页。
- **「+」附件面板**（Muse 式，sheet .medium）：拍照（新增 `CameraPicker`，走同一预览待发路径；`project.yml` 补 `NSCameraUsageDescription`）、相册图片（`photosPicker(isPresented:)`）、文件、语音输入（点按听写填框不自动发）、联网搜索（原 `SearchView` 入口改面板项，查证与引用开浏览器逻辑不变）。附件先预览可取消再发（0.4.2 逻辑原样）。
- **挪走入口去向（功能不删）**：画图→创作标签一级「画图」（`DrawView`，本就存在；聊天内文字画图意图仍走 ChatStore 原路径）；浏览器→陪刷标签（`BrowserView`，引用链接开浏览器不变）；文件→创作页「我的文件」+ 设置页文件入口（原有）；朗读开关→设置「她的回复自动念出来」Toggle（原有）+ 她消息长按新增「朗读这条」（`SpeechOutputService.speak(force:)`，自动朗读关时点按也读）；麦克风→输入区语音键（原有）。
- **对话列表页**：顶栏只剩头像+「莫栀」标题与新建对话键；原脑子来源小字移除（设置/服务器页可见）；搜索框、置顶/重命名/删除/未读逻辑不变。
- **视觉**：SF Symbols 图标、用户气泡右对齐圆角、她的消息左对齐带头像、输入框圆角描边，向 Muse app 靠拢，不抄素材。
- **不动**：分类/守卫/结构化想/服务器脑子/同步/自学全部未动；`ChatStore.drawInChat` 保留（无常驻入口调用，文字意图路径不受影响）。
- **镜像**：`hidden_files/push-0.4.3/mirror_tests_043.py`——入口可达清单逐项断言（每个被挪功能有新入口且调用同一服务）、输入区三态（空发送禁用/有内容亮/生成中停止键）、附件面板五项齐全、旧常驻图标无残留；原 31 项 + 逻辑镜像重跑全过；双树同步、括号平衡 0、公开树占位包 packVersion 0。
- **验收（装机后）**：①聊天页顶栏只有返回+头像标题；②输入区只有 +/输入框/语音/发送；③「+」面板五项齐全，拍照/相册/文件都先预览可取消；④创作页画图、陪刷页浏览器、创作页文件、设置朗读开关、长按她消息「朗读这条」逐项可达；⑤生成中发送键变停止键，停下保留部分；⑥对话列表顶栏干净、搜索可用。

### §37 0.4.4 (26) 真头像 + 状态页（iuL 2026-12-18 21:58 拍板）

- **真头像**：新增资产 `MozhiAvatarImage.imageset`（源图 `~/workspace/your_files/mozhi-app-icon-1024.png` 他定版的烛光头像，缩为 128/256/512 三档 @1x/@2x/@3x，SHA256 `a9a5b633…`/`c3a0e5e0…`/`6874efe3…`）。`MozhiAvatar` 改为 `UIImage(named:)` 载真图、`scaledToFill` + 圆形裁切；载不到回落原绿底「栀」字，不许空白。对话列表顶栏、对话行、聊天顶栏、消息行、生成中行全部经 `MozhiAvatar` 自动换真图。
- **状态页**（新 `Views/StatusView.swift`，点列表顶栏或聊天顶栏的头像以 sheet 打开；Muse 式简洁卡片、深浅色跟随主题）：
  - 头部：大头像 84 +「莫栀」+ 心情词（`MoodService.statusWord`）+ 一句自然状态话（按心情词映射，如开心→「心情不错，想跟你多聊会儿。」；只显词与话，不显数值）。
  - 记忆：记忆包 `v{packVersion}` + 核心卡版本（`MemoryPackStore.pack`）；v0 占位包明说「还没同步到正式记忆包」；上次同步 `SyncService.lastSyncText`（没同步过显「还没同步过」）。
  - 脑子：本地显当前模型名 + 量化标签（`ModelStore.currentModel`），未导入明说去设置导入；服务器显匹配到的档案名（按 `brainConfig.normalizedBase`+模型名匹配 `ServerStore.profiles`，无匹配显模型名）+ 连通状态（打开页面自动 `testConnection()`，显通/不通与详情，未测过明说）。
  - 她学到的：临时接法条数（`LearnService.ruleCount`），点进 `LearnedRulesView` 看全部规则列表（label/note/见过次数，与设置页同源 `learnService.rules`）。
  - 今天：记下的事条数（新 `SyncService.todayJournalCount()` 数今日 `phone-YYYYMMDD.jsonl` 非空行）；服务器已花（`ServerStore.todayCost()`，有计时/花费显 ¥ 金额、计时中标注，没有显「今天没开服务器」）。
  - 语音：本地音色包已就绪（`VoicePackService.isReady`）/ 未装时按 Fish 是否配好显「Fish 克隆音色」或「系统音色」。
  - 底部「立即同步」走现有 `SyncService.syncNow()`：同步中转圈禁用、状态行实时显示、完成后刷新今日计数（记忆包/同步时间经 @Published 自动刷新）；没填令牌明说去设置填。
- **入口接线**：`ConversationListView` 顶栏头像改 Button + sheet；`ChatView` principal 头像改 Button + sheet；无障碍标签「看莫栀的状态」。聊天逻辑/分类/守卫/服务器脑子/同步协议全未动。
- 版本 0.4.4 (26)。改动：新增 `Views/StatusView.swift`、`Assets.xcassets/MozhiAvatarImage.imageset/`（Contents.json + 3 张 PNG，双树都放）；改 `Views/ConversationListView.swift`（真头像+回落、顶栏头像按钮）、`Views/ChatView.swift`（顶栏头像按钮）、`Services/SyncService.swift`（todayJournalCount）、`project.yml`、BUILD-REPORT §37。记忆包不变（v11）。
- 自检：镜像 `hidden_files/push-0.4.4/mirror_tests_044.py`（资产存在且双树哈希一致、回落逻辑、状态页逐项数据来源接线、无硬编码假数据、同步按钮调用路径、头像入口两处可达）；原 31 项 + 逻辑镜像 + 0.4.3 镜像重跑全过；双树同步、括号平衡 0、公开树占位包 packVersion 0。真编译待 Codemagic。
- 验收（装机后）：① 列表/聊天/消息旁头像都是真图不是「栀」字；② 点列表左上角头像出状态页；③ 点聊天顶栏头像出状态页；④ 状态页心情词与一句状态话对得上；⑤ 记忆包版本与设置页一致（同步前 v0 会明说占位）；⑥ 脑子来源与设置一致，服务器模式下连通状态真实；⑦ 学到的条数与设置一致、点进去列表对；⑧ 今天记下的事条数与聊天里「记住」次数对得上；⑨ 服务器今日已花与服务器页一致（没开过显「今天没开服务器」）；⑩ 点立即同步转圈、完成后上次同步时间更新。
