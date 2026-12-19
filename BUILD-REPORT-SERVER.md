# BUILD-REPORT-SERVER — 服务器身体 + 门状态核心接入（0.4.5）

日期：2026-12-19
基线：sakumori59-ai/mozhi-app 0.4.4（/tmp/mozhi-app-check 副本，未动原件）
工作副本：~/workspace/mozhi-app-build

## 完成了什么（对应任务四项）

### 1. 门状态同步服务 DoorStateService（新增）
文件：`MozhiApp/Services/DoorStateService.swift`（529 行）

- 启动拉取状态核心 8 个文件：`state.json`、`memory.jsonl`、`mood.json`、`body.json`、`taste.json`、`diary.jsonl`、`dreams.jsonl`、`self-card.json`，走状态接口 `GET /state/<file>`。
- 状态接口地址由聊天地址推导：把 RunPod 代理端口 `-8000.` 换成 `-8001.`（即 `https://aep1dcne0d9rvb-8001.proxy.runpod.net`）；非 RunPod 场景可用 UserDefaults 键 `door.stateBaseURL` 覆盖。请求带与聊天相同的 Bearer key（Keychain 里那把，代码里没有任何密钥）。
- 合并规则（门的规则）：记忆/日记/梦按 id 并集、同 id 后写（ts 新）为准；mood/body/taste 按字段比 ts、新的赢。
- 本地缓存：每个文件原文存 `Documents/door-cache/`；拉取失败时用缓存，状态行标「本地缓存」，绝不冒充实时状态。
- 记忆注入：`promptInjection()` 生成系统提示文本（最近 30 条长期记忆 + 自我觉察卡的短处与借脑规矩 + 喜好前五 + 昨晚的梦 + 最近日记开头），经 PromptBuilder 新增的 `doorLine` 参数注入每轮提示尾部。心情/身体数值不进提示（语气仍由 MoodService 转成话）。
- 写回：聊天后 `recordTurn` 把值得记的时刻 append 回 `memory.jsonl`（他说「记住/记一下/别忘了」→ 记他原话；他纠正我 → 记纠正内容），走 `POST /append/memory.jsonl`，id 形如 `phone-<8位>-<时间戳>`，服务端按 id 去重。离线时进待写队列（`door-cache/pending-appends.json`），下次同步成功自动补发。同步成功后用 PUT 回写 `state.json` 的 `last_active_body=phone` 与 `updated_at`（其余已知字段保留）。
- 刷新节奏：启动同步一次；发消息时若距上次成功同步超过 5 分钟，后台再拉一次（不阻塞本轮回复）。

### 2. 服务器预置档案 + 服务器为唯一聊天身体
- `ServerStore.seedDefaultProfileIfNeeded()`：首次启动自动建档案「RunPod 服务器身体」（平台 RunPod、OpenAI 兼容、baseURL `https://aep1dcne0d9rvb-8000.proxy.runpod.net/v1`、模型 `mozhi-server`、计费 ¥10.15/时约等于 $1.41/时，可在编辑档案里改），并设为聊天脑子（source=.server）。只建一次（UserDefaults 标记），删了不会重建。key 留空，他在「服务器」页编辑档案里填，进 Keychain。
- `ChatStore.resolveEngine()`：source=.server 时永远走 ServerEngine（哪怕 key 还没填，失败原因会明说）；本地模型只在他手动在设置里选「本地」时才用。
- 服务器不可达：本轮直接失败，他气泡下显示「服务器身体没连上，这句没回上。服务器开着的话等一下点重试。」+ 重试钮。删掉了 0.4.2 的「回退本地模型」路径——离线身体已砍，不拿本地冒充。流式中途断线（已有字流出）仍按未说完保留，和以前一致。
- 「接着说」续写同样不再回退本地：服务器连不上就停在未说完，服务器回来后再点。

### 3. 状态行只显示身体/门/服务器
- 聊天页顶栏：名字下加一行小字状态行，文案来自 `DoorStateService.statusLineText`，如「服务器身体 · 门开着」「服务器身体 · 门开着（本地缓存）」「服务器没连上 · 状态还没同步」。
- 状态页（点头像）：头部的心情词+心情句撤掉，换成同一条状态行 + 一句身体/门的话；新增「门」分区：所在身体、门开没开、同步状态、上次同步、共享记忆条数、待写回条数、「现在同步状态」按钮。记忆分区改成状态核心口径（底包只留人设与核心卡）。
- 全程没有心情数值、也没有心情词出现在状态行/状态页。

### 4. 气泡动画与思考三点
- `MessageRow`：新消息出现时缩放淡入（scale 0.94→1 + opacity 0→1，0.22s，锚点在发送方一侧）；3 秒前的旧消息直接显示，翻历史不重播动画。
- `ChatView.TypingDots`：改成灰色胶囊里三个跳动的点（上下跳 + 明暗，0.32s 一拍），按 04:07 录屏纠正的规格；无障碍标签「莫栀正在思考」。

## 改了哪些文件

| 文件 | 改动 |
|---|---|
| `MozhiApp/Services/DoorStateService.swift` | 新增：门状态同步服务（拉取/合并/缓存/注入/写回/状态行文案） |
| `MozhiApp/Services/PromptBuilder.swift` | `buildParts` 新增 `doorLine` 参数，注入提示尾部系统轮 |
| `MozhiApp/Services/ChatStore.swift` | 注入 doorLine；服务器失败不回退本地、明确报错；resolveEngine 服务器优先；发消息触发过期同步；回复后 recordTurn 写回；开场白去掉记忆包版本号 |
| `MozhiApp/Services/ServerStore.swift` | 首次启动预置 RunPod 服务器身体档案并设为脑子 |
| `MozhiApp/Views/ChatView.swift` | 顶栏状态行；思考三点改胶囊跳动 |
| `MozhiApp/Views/MessageRow.swift` | 气泡出现缩放淡入动画 |
| `MozhiApp/Views/StatusView.swift` | 状态页去心情、加「门」分区、记忆分区改状态核心口径 |
| `MozhiApp/MozhiApp.swift` | 注入 DoorStateService 环境对象；启动同步状态核心 |
| `project.yml` | 版本 0.4.4 (26) → 0.4.5 (27) |

project.yml 用 XcodeGen 按目录收源文件，新文件 `DoorStateService.swift` 会自动进工程，不用改工程配置。

## 怎么验证

本机是 Linux，没有 Xcode 也没有 swift 工具链（`which swiftc swift xcodebuild` 均为空），**未经编译验证**，需 Codemagic 编译确认。已做的检查：

- 逐文件括号/圆括号/方括号配平检查（8 个改动文件全部配平，含字符串与注释剥离后计数）。
- 类型引用人工核对：`DoorStateService` 为 @MainActor 单例，ChatStore 同为 @MainActor；ChatView/StatusView 的 `@EnvironmentObject doorState` 已在 MozhiApp 注入；`ServerProfile` 成员初始化与现有 `ServerProfile()` 用法一致（全字段有默认值）；`PromptBuilder.buildParts` 新参数带默认值，旧调用点不受影响；`ServerEngineError` 复用现有错误类型。
- 状态文件形状按 ~/workspace/mozhi-state-core/ 实物核对：memory/diary/dreams 为 JSONL {id, ts, body, text}；mood/body/taste 为 {字段: {value, ts, body}}；state.json 含 door/current_body/last_active_body/updated_at；self-card.json 含 known_limits/borrow_rule/cloud_can。解码器对缺失字段容错（self-card 自定义 init 兜底空数组）。
- 密钥检查：代码里只有服务器地址与模型名，没有任何 key/token 字面量；key 只从 Keychain 读（`ServerBrainConfig.apiKey`）。

Codemagic 上要看的：编译是否过（尤其 DoorStateService 的可选模式匹配与 DoorSelfCard 的 Codable 合成）、装机后首次启动是否自动出现「RunPod 服务器身体」档案、填 key 后聊天是否走服务器、状态行是否显示「服务器身体 · 门开着」、断网时是否标「本地缓存」。

## 还差什么

- **未经编译验证**：需 Codemagic 跑一轮（见上）。
- 状态接口鉴权：现在请求带聊天同一把 Bearer key；若状态服务不验 key 也无妨（多带一个头）；若它要另一把 key，需在设置里加状态 key 入口（现在没有 UI）。
- `state.json` 回写只保留已知字段（door/current_body/last_active_body/updated_at/note），云端若往 state.json 加新字段，手机 PUT 会丢掉它们；云端下次同步会写回，风险低，但长期应改成原始 JSON 合并。
- 记忆写回的触发条件是启发式的（记住类 + 纠正类）；更细的「什么值得记」判定（比如她自己的心得）还没做，现在靠云端守夜时补记。
- 规格里的其余复刻项（动态/点子/目标/资源库/连接器页/「莫栀的」分区/动态头像小动作/长按反应栏等）不在本轮范围，未动。
- 记忆包仍承担人设事实卡、示例与核心卡（pack.coreCard/examples）；「记忆包退役」在本轮完成的是日常记忆部分，底包的静态人设部分还在，待状态核心补齐事实卡后再退。
- 本地身体代码（LlamaEngine 等）保留未删：设置里手动选「本地」仍可用；按「离线身体已砍」的决定，默认与失败路径都不再碰它。
