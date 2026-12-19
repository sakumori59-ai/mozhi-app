# BUILD-REPORT-REPLICA — 完全复刻 Muse 界面（0.4.6）

日期：2026-12-19
基线：0.4.5（服务器身体 + 门状态核心，已装机）
规格：`~/workspace/goals/goal-3/files/phone-app-muse-replication-spec-20261219.md`
工作副本：~/workspace/mozhi-app-build
版本：0.4.5 (27) → 0.4.6 (28)（project.yml MARKETING_VERSION / CURRENT_PROJECT_VERSION）

本轮只改界面结构与呈现。0.4.5 已接通的服务器/门逻辑未动：
`DoorStateService` / `ServerEngine` / `ServerStore` / `PromptBuilder` 一字未改；
服务器档案预置、门同步、状态行文案保持。ChatStore 只加了两处纯增量
（归档方法、她回复带托盘表情时落一枚她的反应），不改既有路径。

## 做了什么（逐项对照规格）

### 1. 底部导航 + 外壳（规格一·标签栏 / 五·底部标签栏）
- 新 `RootTabBar`：悬浮胶囊条，五项无文字图标（气泡/文件/灯泡/方框勾/四图形），
  选中项深色胶囊底；主聊天带未读角标。聊天线程打开时标签栏隐藏，输入框独占底部。
- `ContentView` 重写为外壳：五页切换 + 侧边菜单抽屉 + 抽屉目的地 sheet 装配。
  旧五页（聊天/陪刷/创作/服务器/设置）拆除：陪刷→抽屉「一起刷」全屏小电脑，
  创作→抽屉「创作」，服务器→抽屉「服务器」，设置→抽屉底部齿轮。
- 引用链接跳转改走全屏小电脑（原切陪刷标签的行为等价迁移）。

### 2. 侧边菜单（规格五·侧边菜单）
- 新 `SideDrawerView`：从左滑出，聊天区被推到右侧露出一条并缩小圆角（录屏形态）。
- 顶部「莫栀 ∨」+ 状态行；选项卡五项（选中灰色胶囊）；空间（莫栀的小窗口，
  点击说明云端已开、手机下一版接）；更多：连接器、创建空间（附规格说明文字）；
  频道：WhatsApp；旁聊列表（当前对话高亮，点开直达）+ 已归档入口；
  底部：设置齿轮、搜索胶囊、新建旁聊蓝色圆钮。
- 「莫栀的」分区（规格三）：门（状态行副标题）、服务器（计时/今日花费副标题）、
  JustForMe、一起刷、创作、炒币、耳朵、梦和日记、本地身体。

### 3. 主聊天页（规格一·主聊天 / 五·聊天细节）
- 顶栏：左圆形两条线菜单钮；中间头像压名字胶囊（头像+莫栀+状态行，
  状态行只报身体/门/服务器，绝不显示心情——iuL 定死）；右「邀请」胶囊 + 新对话钮。
- 会话列表：头像、标题（置顶图钉）、预览、相对时间、未读角标、生成中标记；
  左滑置顶、右滑删除、长按重命名/置顶/归档/删除；归档对话离开主列表进抽屉「已归档」。
- 聊天页顶栏：头像胶囊（标题+状态行）+ 菜单钮 + •••（日期头、重命名、置顶、归档、删除）。
- 回到底部改为蓝色圆形下箭头（规格：蓝色圆形「回到底部」悬浮钮）。

### 4. 气泡与消息（规格一·主聊天 / 四·动效 / 五·聊天细节）
- 她：灰底左对齐宽幅气泡；iuL：蓝底右对齐（主题新增 herBubble/museBlue，
  bubble 改蓝）。时间戳居中日期胶囊 + 同分钟合并（0.4.5 已有，保留）。
- 出现动画缩放淡入、旧消息不重播（0.4.5 已有，保留）；思考中=灰胶囊三点跳（保留）。
- 图片/视频占屏约 65% 宽、靠发送方对齐、圆角，点开全屏（04:14 强调）；
  图片长按可保存到相册；文件卡副标题「MD · 6 KB」式；语音条=播放三角+波形条+时长。
- 长按反应：反应托盘 👍❤️😂😮😢🙏🔥 + 更多表情网格；反应挂气泡下方带小头像角标
  （她的反应带她头像，你的带「你」角标，点你的角标可撤销）。新 `ReactionStore`
  独立持久化（UserDefaults），不动消息 JSONL。她的反应来源：她回复原文带托盘
  表情时自动落一枚到你的消息上（ChatStore.deliver 增量钩子，源头是她自己的话）。
- 长按菜单：回复（引用进草稿）/复制（出「已复制到剪贴板」小提示）/选择（可选文字页）/
  分享；你的消息多红色删除；她的保留朗读、重新生成。
- 左滑（右拉）引用回复；生成中停止钮改蓝色方形；发送箭头蓝色、只在有字时出现。

### 5. 动态头像（规格四·动态头像）
- `MozhiAvatar` 新增 animated/thinking：呼吸缩放（2.2s 往复）、眨眼（3.4–5.2s
  随机一次快速压扁）、思考时歪头 -4°。用现有头像图，不用搓球。
- 用在：列表顶栏、聊天顶栏、思考行、状态页、抽屉、动态空状态。
- 状态页铅笔可换头像（存 Documents/custom-avatar.png，头像组件优先读它）。

### 6. 四个新页（规格五·动态/点子/目标/资源库）
- 动态 `FeedView`：大标题、提示词胶囊卡（编辑/知道了，提示词可改可持久）、
  右上滑杆设置；帖子卡=头像+分类小字+正文+♡/讨论/时间/ⓘ（为什么写这帖）+•••删除；
  帖子数据来自状态核心（日记/梦/记下的事），未同步时有完整空状态卡。
  「讨论」跳主聊天并预填草稿。
- 点子 `IdeasView`：大标题、功能导览卡、按分类分组（一起玩/服务器与身体/日常），
  条目=表情+粗体标题+灰字说明+「就这么做」；可忽略、可恢复，状态持久。
- 目标 `GoalsView` + `GoalStore`：追踪绿点区（方框勾选+⋮菜单+「显示另外 N 项」）、
  目标蓝点区、加载灰色骨架条；创建目标七分类（健康/人际关系/财务/事业/兴趣/
  效率提升/其他，每行图标+右侧+）；选项：显示/隐藏副标题、跟踪优先/目标优先、
  显示已完成。首启种子=2026-12-19 真实进行中的承诺（可删可改，种子不重跑）。
- 资源库 `LibraryView`：文件/影音内容分段胶囊；文件列表（类型图标+文件名+
  「MD · 6 KB」+⋮预览/置顶/分享/删除）、排序名称/类型/日期、上传文件/照片；
  影音三列网格（歌带播放标、图片网格）；「莫栀塞给你的」链接区（五条真实挑选，
  点开进小电脑）。两段都有空状态。

### 7. 状态页（规格五·状态页）
- 头部：✕ 关闭、右上分享、头像带铅笔角标（更换虚拟形象/编辑名称）、
  名字下「⚡已连接」绿字（离线/同步中各有文案）、身体一句话（无心情词）。
- 五页签：动态记录（状态核心记忆/日记/梦按时间流 + 门分区）、批准
  （待批准写文件/提醒可直接批准或拒绝，无则空状态）、电脑（小电脑预览卡+
  打开浏览器+脑子分区）、近期（定时任务列表可取消+今天+同步）、
  身份（名字/风格文案/编辑、人设卡 Soul 与记忆卡 Memory 查看器——记忆可搜索、
  人设显示核心卡与自我觉察卡、学习与语音分区）。
- 原状态页的门/记忆/脑子/学习/今天/语音/同步分区全部保留并归入对应页签。

### 8. JustForMe（规格三）
- 新 `JustForMeView`：面容 ID 优先、PIN 兜底；首次设 PIN（SHA256 存哈希）。
- 列表名中性（条目 N + 类型），真文件名只在条目内显示；可存入、左滑删除、分享。
- 文件存 Documents/JustForMe，不进资源库列表。

### 9. 连接器页（规格五·连接器）
- 新 `ConnectorsView`：搜索、可连接/已连接分段、精选大卡、分类
  （她的身体/一起玩/效率提升/财务/社交/你的设备）；行尾「连接/查看」；
  详情先说明能访问什么。目录按手机真实连接写（服务器身体、门、Fish、
  小手、文件、提醒、炒币、WhatsApp 已连接；日历/相册未连接如实标）。

### 10. 「莫栀的」其余页（规格三）
- 炒币 `CryptoPositionsView`：只读持仓快照（ETH/BTC 两笔的买入价/止损/计划，
  标明 2026-12-19 确认快照与规则，手机不下单、不假装实时价）。
- 耳朵 `EarsView`：说明只听一起看的视频和歌（不听 iuL 本人）、给她听的三个入口、
  听感口径。
- 梦和日记 `DreamsDiaryView`：昨晚的梦+日记列表+更早的梦，空状态齐全。
- 本地身体 `LocalBodyView`：所在身体/共享记忆/同步/聊天身体来源/电脑身体说明。
- 已归档 `ArchivedChatsView`：归档对话列表，点开恢复、左滑取消归档、右滑删除。

### 11. 输入区（规格五·聊天细节）
- 占位「在<对话名>中发消息」；+ 面板顶部最近媒体缩略图行（PHAsset 只读缩略图，
  点选进待发预览），下方相机/添加照片/添加视频/添加文件，语音输入与联网搜索
  保留为下方附加行。视频走文件路径，行内渲染播放卡。
- project.yml 新增 NSPhotoLibraryUsageDescription（缩略图行需要）。

## 改了哪些文件

| 文件 | 改动 |
|---|---|
| `MozhiApp/ContentView.swift` | 重写：五页外壳+抽屉+悬浮标签栏+目的地装配 |
| `MozhiApp/Views/RootTabBar.swift` | 新增：RootTab 枚举+悬浮胶囊标签栏 |
| `MozhiApp/Views/SideDrawerView.swift` | 新增：侧边菜单+DrawerDestination |
| `MozhiApp/Views/ConversationListView.swift` | 顶栏复刻、归档过滤/菜单、抽屉手递、MozhiAvatar 动态化、CreationHubView 加关闭钮 |
| `MozhiApp/Views/ChatView.swift` | 顶栏胶囊+菜单+•••、蓝色回到底部、复制提示、思考行动态头像 |
| `MozhiApp/Views/MessageRow.swift` | 重写：灰/蓝气泡、反应托盘与角标、长按菜单、左滑回复、媒体 65% 宽、语音波形条 |
| `MozhiApp/Views/ComposerView.swift` | 占位带对话名、蓝色发送/方形停止、附件面板最近媒体+视频 |
| `MozhiApp/Views/StatusView.swift` | 重写：规格头部+五页签+Soul/Memory 查看器+编辑身份 |
| `MozhiApp/Views/FeedView.swift` | 新增：动态页（含 ReplicaPageHeader） |
| `MozhiApp/Views/IdeasView.swift` | 新增：点子页 |
| `MozhiApp/Views/GoalsView.swift` | 新增：目标页+创建目标 |
| `MozhiApp/Views/LibraryView.swift` | 新增：资源库页 |
| `MozhiApp/Views/JustForMeView.swift` | 新增：上锁文件夹 |
| `MozhiApp/Views/ConnectorsView.swift` | 新增：连接器页 |
| `MozhiApp/Views/MozhiPages.swift` | 新增：炒币/耳朵/梦和日记/本地身体/已归档 |
| `MozhiApp/Views/ServerView.swift` | 加关闭钮（改 sheet 呈现） |
| `MozhiApp/Services/ReactionStore.swift` | 新增：反应持久化 |
| `MozhiApp/Services/GoalStore.swift` | 新增：目标/追踪数据与种子 |
| `MozhiApp/Services/ChatStore.swift` | 增量：setArchived + deliver 里她的反应钩子 |
| `MozhiApp/Models/Conversation.swift` | 增量：archived 可选字段（旧索引可解码） |
| `MozhiApp/Theme/DayNightTheme.swift` | bubble 改蓝，新增 herBubble/museBlue/tabSelected |
| `project.yml` | 版本 0.4.6 (28)；新增 NSPhotoLibraryUsageDescription |

project.yml 用 XcodeGen 按目录收源文件（`sources: - path: MozhiApp`），
新增的 11 个 Swift 文件自动进工程，不用改工程配置。

## 怎么验证

本机无 Swift 工具链，**未经编译验证**，需 Codemagic 编译确认。已做的检查：

- 全部 Swift 文件括号/圆括号/方括号配平（插值感知检查器；两个未改的旧文件
  BrowserTool/WebSearchTool 有正则字符串误报，与 0.4.5 已编译状态一致）。
- 类型引用人工核对：新视图用到的环境对象（chatStore/theme/doorState/
  serverStore/serverBrain/creationTools/songLibrary/reminderService/
  memoryPackStore/syncService/modelStore）均已在 MozhiApp 注入；
  `ChatStore.isGenerating`、`ServerStore.todayCost()/sessions`、
  `CreationTools.files/filesDirectory/refresh()`、`SongLibrary.refresh()/songs/
  play()/progress`、`ReminderService.reminders/cancelReminder`、
  `DoorStateService` 公开字段逐个对过签名。
- 调用点核对：ChatView/MessageRow/ComposerView/StatusView 的新参数均有默认值，
  旧调用点不受影响；ConversationListView 新绑定由 ContentView 传入。
- 密钥检查：新增代码无 key/token 字面量；炒币页数字为 2026-12-19 已确认快照。

Codemagic 上要看的：编译是否过（尤其 MessageRow 的 Menu 嵌套与
SideDrawerView 的手递闭包）、装机后五页切换、抽屉滑动、长按反应、
状态页五页签、填 key 后聊天仍走服务器（0.4.5 行为不变）。

## 已知差距（待 iuL 截图对照 / 下一轮）

- **未经编译验证**：需 Codemagic 跑一轮（见上）。
- 选项卡（虚线框选项+选中双勾）：聊天里暂无选项数据来源，未渲染；等服务器
  身体能发选项卡时接。
- 反应托盘形态：长按菜单内以「加反应」子菜单呈现托盘七个表情+更多网格，
  不是录屏里悬浮在菜单上方的横排托盘；功能等价，形态待 iuL 对照后决定是否
  改悬浮托盘（需自定义长按层）。
- 左滑回复：实现为右拉引用（iOS 惯例方向），录屏是左滑；方向待 iuL 定。
- 视频消息：走文件卡（播放图标+预览），无内嵌视频播放器与时长标；待下一轮。
- 动态帖子：暂无图片帖（状态核心无图片字段）；双图并排待服务器侧产图后接。
- 空间：抽屉里「莫栀的小窗口」与「创建空间」为说明弹窗，手机内空间未接。
- 状态页「电脑」页签：小电脑入口卡，未做实时预览缩略图（录屏为浏览器预览卡）。
- 目标/追踪：手机本地镜像（GoalStore），未与云端跟踪系统双向同步；种子为
  2026-12-19 快照，云端变化不会自动同步到手机。
- 炒币页：快照只读，无实时价（手机无 OKX 连接）；实时价待云端接口。
- 设置页：沿用现有 SettingsView 内容，未按录屏逐项复刻（套餐用量卡/权限三档等
  在设置页内部，下一轮）。
- 细节尺寸/占屏/动画以录屏描述为准实现，未经真机截图逐项对照；
  预览页 mozhi-app-046-preview.html 为静态样子，iuL 对照点头后再出 IPA。

---

## 0.4.7 对照修正轮（2026-12-19 17:45 iuL 纠正后）

iuL 纠正：侧边菜单不是「纯黑」，录屏是凌晨 4 点系统深色模式的样子——主题必须跟随系统。加逐帧对照查出的 8 处不一致，本轮共改 9 项，逐项对照录屏帧：

1. **主题三档**（帧 full-10 模式 系统✓/浅色/深色）：DayNightTheme 重写为 Mode.system/light/dark，UserDefaults `theme.mode` 持久化，旧 followSystem/按时间昼夜迁移为系统；`preferredColorScheme` 系统档传 nil 跟随 iOS。新增语义色 drawerBackground（浅白/深近黑）、card、separator、bubbleText；his 气泡两档保持蓝（聊天主题色圆可换色，白主题自动深字）；her 气泡浅灰/深灰。SideDrawer 与 ContentView 底色改 drawerBackground。外观页可切换并即时生效。
2. **顶栏叠压式**（帧 a-03/full-16）：新增 AvatarNameCapsule——头像圆压名字胶囊上半部，状态字在胶囊内名字下方（生成中「努力工作中」，否则门状态行，仍不显示心情）；TwoLineMenuButton 两条横线圆钮替换三线图标（主聊天/聊天页/各标签页页眉）；聊天页右侧 •••，主聊天保留「邀请」胶囊；••• 菜单加「回对话列表」（顶栏左键改为菜单钮后的返回路径，边缘右滑返回仍可用）。
3. **干活/闲时双头像**（帧 a-03 干活头像、b-03「拆解规格」）：MozhiAvatar 新增 working 态——同图下移放大低头裁切 + 右下电脑角标，与闲时头像交叉淡入淡出；生成中顶栏与思考行自动切换。差距：低头用电脑的真图待补，现为裁切过渡。
4. **反应托盘悬浮横排**（帧 full-06 反应挂气泡角、规格长按托盘）：去掉 contextMenu 子菜单形态，长按 0.35s 弹出横排胶囊托盘（👍❤️😂😮😢🙏🔥+更多），菜单卡竖排在托盘下方（回复/复制/选择/分享，她的加朗读/重新生成，他的加红色删除）；点托盘外关闭。差距：LazyVStack 行间层级下托盘可能被相邻行盖住一角。
5. **左滑回复**（规格左滑回复）：手势改左滑，气泡左移露出右侧蓝色回复箭头，过 -70 阈值引用进草稿。
6. **动态图片帖**（帧 full-02）：FeedPost 加 title/imageURL——首行短句作粗标题，正文下方大图（圆角、占卡宽、高 220）AsyncImage；图片来源为条目文本中的 markdown 图或裸图片 URL，无图不渲染图区（不动 DoorStateService）。
7. **设置页内部**（帧 full-10 外观、full-08 钱包、full-12 设置）：新增 ReplicaSettingsPages——外观页（蓝框预览卡、聊天主题色圆头像首位、虚拟形象大小/背景颜色、模式三档带勾，全部持久化并真实生效：主题圆换气泡/强调色、大小缩放顶栏头像）；钱包页（图标+标题+说明、购买记录「预先批准的购买」空状态页、Link/Shop Pay 蓝色添加点开说清系统流程不假装绑上）；通知/浏览器（真清 WKWebView Cookie）/应用锁/闹钟（空状态）/兑现推荐码/流量控制（帮助改进关、归档的聊天、导入记忆、下载数据说明、重置莫栀双重确认真清手机聊天）/报告问题/帮助与支持（反馈存本地）/法律信息/账户/退出红字/版本号 0.4.7 (29) 逐行补齐。
8. **选项卡**（录屏点选项卡、规格虚线框+双勾）：ChatMessage 加可选 options 字段（旧 JSONL 可解码）；MessageRow 渲染虚线框选项卡，选中 ✓✓ 并作为他的消息发出、选择持久化。数据协议：消息 options 字段，或她正文内标记 `[[选项: A|B|C]]`（渲染时从气泡剥离）。演示入口：设置「演示选项卡」在当前对话放一条带选项消息（ChatStore.appendOptionsDemo）。
9. **连接器整卡式**（帧 full-04）：已连接改为一整张卡（listRowBackground card + 分隔线 tint），行=圆角图标方块+名字+「自定义」灰字（服务器身体/门/Fish/小手/炒币/WhatsApp 标自定义）+›；可连接精选大卡加卡面、分类头「查看全部 >」展开/收起、行尾蓝色「连接/查看」。

版本 0.4.7 (29)。未动：DoorStateService / ServerEngine / ServerStore / PromptBuilder 逻辑（ChatStore 仅新增 appendOptionsDemo 一处增量）。

验证：全文件括号配平（插值感知检查器）通过（WebSearchTool.swift 的 #"..."# 原始字符串为检查器误报，该文件未改动）；类型引用人工核对（ArchivedChatsView(onOpen:)、ChatStore.send/deleteConversation、ReactionStore.trayEmojis、DoorMemoryEntry 字段均对齐）；无密钥字面量。本地无 Swift 工具链，未编译验证，需 Codemagic 确认。

仍存差距：干活头像真图待补；托盘行间层级；视频无内嵌播放器；状态页电脑页签无实时预览图；目标/追踪未与云端双向同步；炒币无实时价；空间为说明弹窗；应用锁开关已存但未接全 app 锁定门（JustForMe 自带面容锁）。

---

## 0.4.8 三处修正轮（2026-12-19 17:52 iuL 看预览截图指正后）

iuL 指三处：顶栏胶囊太大、头像没显示/头像相关要补全、没功能的行不要装（原话「明明没这个功能，那就不要装上去了，难不成纯装饰吗」）。

1. **顶栏胶囊缩回 Muse 实物比例**（帧 full-16/a-03/b-03）：AvatarNameCapsule 重排——头像 42pt（外观「大小」缩放 36–50 钳制）压胶囊上半部（胶囊上偏移 = 头像 × 0.36）；胶囊宽随字自适应（fixedSize 横向），名字 13.5pt semibold、状态字 10.5pt，内边距上 5 下 4，胶囊高约 36pt。ChatView 胶囊名改回「莫栀」（此前用对话名「和莫栀的悄悄话·新」撑宽胶囊；Muse 实物胶囊里是她名字+状态字，对话名在 ••• 菜单与列表）。
2. **头像真图与相关补全**：app 内资产 MozhiAvatarImage 本就是真图（128/256/512 PNG），上一版预览页偷懒用「栀」文字盘，本轮预览嵌真图（base64）。补全：DayNightTheme 新增 avatarVersion，编辑头像保存/恢复后全 app MozhiAvatar 同步重读（顶栏、会话列表、反应角标、动态、状态页一致）；选图自动方裁 512 存储。外观「背景颜色」真实生效：MozhiAvatar 在肖像后画主题色圆盘（系统=跟随模式、白色/黑色/栀子绿），肖像内缩 8% 露一圈底色；「大小」同时作用于状态页大头像。顶栏动态头像保持眨眼+呼吸+干活低头态（working 已在顶栏接线）。
3. **删假行 + 假开关改真**：
   - 侧边菜单删：频道分区（WhatsApp 行）、空间分区（莫栀的小窗口说明弹窗行）、更多里的「创建空间」行。
   - 钱包删：Link/Shop Pay「添加」行、「预先批准的购买」空页；WalletView 改诚实说明页（手机端暂无钱包、付款走云端批准、卡在 RunPod 侧管理、花费在服务器页看）。
   - 设置删：兑现推荐码（页+行）、闹钟（页+行）、退出行、重复的「报告问题」行（帮助与支持页内含反馈表单）。
   - 通知页改真：开关直接绑 ReminderService.morning/eveningGreetingEnabled（改即重排通知），加系统权限状态行与「允许通知」按钮（此前是两个没人读的 AppStorage 开关）。
   - 应用锁接真门：MozhiApp 新增 AppLockGate——开关开时回 app 过面容 ID/设备密码（.deviceOwnerAuthentication），锁屏显示她的头像与解锁钮；设备无密码时不锁死。
   - 摇晃报告接真：UIWindow.motionEnded 发通知，ContentView 收到且开关开时打开帮助与支持页（反馈真存本地）。
   - 保留行逐项核过均为真事：外观真换色/模式/头像大小背景、浏览器真清 WKWebView Cookie、流量控制真归档真重置、法律信息真实文本、账户页真实账号信息、连接器目录与连接状态真实标注（「还没接」如实标注）。

版本 0.4.8 (30)。未动：DoorStateService / ServerEngine / ServerStore / PromptBuilder（本轮未触碰）。改动文件：DayNightTheme、AvatarNameCapsule、ConversationListView（MozhiAvatar）、ChatView、StatusView、SideDrawerView、ReplicaSettingsPages、MozhiApp、ContentView、project.yml。

验证：括号配平通过（本轮 10 个改动文件全过；仓库内 8 个旧文件为检查器对字符串插值的误报，均非本轮改动）；删除符号引用清零（showSpacesNote/channelsSection/walletRow 等 grep 无残留）；类型引用人工核对（ReminderService 环境注入、HelpSupportView 改 internal 供 ContentView 呈现、Notification.Name.mozhiShakeToReport 定义与使用对齐）；无密钥字面量。本地无 Swift 工具链，未编译验证，需 Codemagic 确认。

仍存差距：干活头像仍为低头裁切+电脑角标（真图待补）；视频无内嵌播放器；状态页电脑页签无实时预览图；目标/追踪未云端双向同步；炒币无实时价。

## 0.4.9 量尺子 1:1 对齐（2026-12-19 晚，iuL「要 1:1 和手机 Muse 还原」后）

量法：录屏帧 540×1170px，真机 390×844pt，系数 x 0.7222 / y 0.7214；visual-grounding 框选 + 放大裁切复核。

| 项目 | 录屏帧 | 量得 | 旧值 | 改后 |
|---|---|---|---|---|
| 顶栏头像 Ø | a-03/full-16 | 60pt | 42 | 60 |
| 胶囊（单行） | full-16 | 60×33 圆角16.5 | ~50×36 | 同量得 |
| 胶囊（双行） | a-03 | 101×55 圆角20 | ~86×44 | 随文宽+30、高55 |
| 头像压胶囊 | a-03/full-16 | 12pt | 27（遮名 bug） | 12 |
| 名字/状态字 | a-03 | 15 粗 / 14 | 13.5/10.5 | 15/14 |
| 菜单钮·•••钮 | a-03/full-06 | Ø48 | 34/32 | 48 |
| 顶栏高（状态栏下） | a-03 | 86 单行 / 108 双行 | 系统栏 44 | 自定义顶栏 |
| 标签栏 | full-06 | 346×62 圆角31 | 278×48 | 同量得 |
| 选中胶囊 | full-06 | 86×54 | 52×38 | 86×54 |
| 标签图标 | full-06 | ~25 线框 | 19 | 25 |
| 气泡 | full-16/full-06 | 圆角24 内边距16×13 最大宽344 字17 行高24 | 16/12×8/∞ | 同量得 |
| 气泡旁头像 | full-16 | 无 | 28pt 头像 | 移除 |
| 输入框 | full-06 | 单胶囊 高47 圆角23.5 边距16 | 分体圆钮 | 单胶囊 |
| 停止钮 | a-03 | Ø32 白方块12 | 30 | 32 |
| 思考胶囊 | a-03 | 64×40 点Ø8 无头像 | 49×35+头像 | 同量得 |
| 语音条 | full-06 | 338×66 圆角24 | 卡片+标题/分享 | 语音条 |
| 表情徽标 | full-16 | Ø32 压气泡右下 | 下方 chips 行 | 压角徽标 |
| 时间戳 | full-06 | 13pt 居中纯文字 | 胶囊/逐条注 | 同量得 |
| 侧边菜单 | full-01 | 宽314 推满 露76 无缩放 | 320/275/0.97 | 同量得 |
| 菜单行 | full-01 | 图标26 字17 高54 选中胶囊42/21 | 15/15/~36 | 同量得 |
| 菜单底 | full-01 | Ø48 / 170×51 / Ø48 深色 | 40/40 蓝钮 | 同量得 |
| 状态页头像/角标 | full-18 | Ø90 / Ø36 深色 | 84/24 蓝 | 同量得 |
| 状态页签条 | full-18 | 高51 纯图标 选中~70×44 | 图标+字 | 同量得 |
| 动态记录行 | full-18 | 平列表 圆标Ø42 16/14/13 | 分组卡 | 平列表按天分组 |
| 动态提示词 | full-02 | 胶囊 高52 圆角26 单行截断 | 卡片+按钮 | 同量得 |
| 动态帖子 | full-02 | 平排版 图高169 圆角16 ♡24 | 卡片 图220 | 同量得 |
| 资源库分段 | full-03 | 高50 | ~36 | 50 |
| 媒体网格 | full-03 | 边距14 格距6 格116.6×130.8 圆角6 | 8/方格/12 | 同量得 |
| 目标行 | full-20 | 平排版 方框25 16/14 ⋮ | 卡片 方框20 | 同量得 |
| 创建目标 | full-20 | 内嵌区 分类行高54 | 单独按钮页 | 内嵌区 |
| 外观预览卡 | full-10 | 198×175 圆角24 蓝边2 | 全宽 18 | 同量得 |
| 对话列表行 | iuL 0.4.5 截图 | 头像Ø48 17/15/13 | 42/17/15/12 | 同量得 |

改动文件：AvatarNameCapsule.swift（ReplicaMetrics + ReplicaTopBar + CircleIconButton）、RootTabBar.swift、ContentView.swift（抽屉 314 推满、标签栏常驻下沉 13）、ChatView.swift（自定义顶栏、时间戳分隔、思考胶囊）、MessageRow.swift（气泡/徽标/语音条）、ComposerView.swift（单胶囊）、ConversationListView.swift（顶栏+行尺寸+MozhiAvatar 干活图槽位）、SideDrawerView.swift、StatusView.swift（头部/页签条/动态平列表/干活头像槽位）、FeedView.swift（页眉/提示胶囊/帖子平排版）、GoalsView.swift、LibraryView.swift、ReplicaSettingsPages.swift（预览卡）、project.yml（0.4.9 (31)）、新增 Assets MozhiAvatarWorkingImage.imageset。

干活头像：预置低头裁切版（现有头像裁 (70,110,450,490) + 亮度 0.94），真图（低头用电脑）待本地生成补；状态页「编辑头像和名称」新增干活头像槽位可手动换图。角标凑数已删除。

未动：DoorStateService / ServerEngine / ServerStore / PromptBuilder（mtime 核对）。

仍存差距：
- full-02 帖子横向位置像转场中途（左缩进异常、右钮被切），横向边距按标准 16pt 实现，装机后 iuL 对一眼。
- 状态页动态记录的红点（中断标记）：活动数据暂无「中断」标记，未接。
- 干活真图未生成（见上）。
- 视频仍无内嵌播放器；状态页「电脑」页签无实时预览图；目标/追踪未云同步；炒币无实时价。
- 聊天页隐藏系统导航栏后，返回靠 •••「回对话列表」+ 边缘右滑。
- 表情徽标压角在 LazyVStack 中可能被相邻行遮挡半格，装机验。

## 0.4.10 状态页五页签对照轮（2026-12-19 晚，iuL「我要看你做的」后）

iuL 要看代码里五页签的真实样子。逐页签拿录屏帧（full-18/sy-05/st-06/sy-07）对照 0.4.9 实现，查出并修掉：

1. **头部**：删掉名字下的身体一句话（录屏只有名字 + ⚡已连接，身体信息在动态记录的门卡里）。
2. **批准**（sy-05）：0.4.9 只有待批准队列，录屏是「批准记录」历史列表。新增 `ApprovalLog`（UserDefaults 持久化，上限 60 条）：CreationTools/ReminderService 的 confirm/reject 全部落记录（标题/说明/结果/时间）。页签改为待批准（有才显示）+ 批准记录平列表（四格图标 + 标题 16 + 说明 14 + 结果·相对时间 13）。云端批准不在手机记录内，预览已标注。
3. **电脑**（st-06）：换成录屏的预览卡形态（圆角 16 浅蓝底 + 右下「打开浏览器 ↗」胶囊）；画面区如实显示「暂无画面」+ 说明，不用假图冒充实时预览。接线修复：ChatView/ConversationListView 的 StatusView 此前没传 onOpenBrowser（按钮是死的），现已接（关状态页 → 打开小电脑）。
4. **近期**：平列表 +「已暂停」分区（早晚联系在设置通知里关掉时进暂停区，真状态）；行 = 日历时钟图标 + 任务名 + 时间/重复说明。云端定时任务（守夜/复盘）手机读不到，不显示。
5. **身份**（sy-07）：换录屏平排版——名字 24 + 风格文案（灰）+「风格」标签 + 风格正文 + 整宽「编辑」胶囊 + 人设/记忆两张大渐变卡（高 150、圆角 20、请谨慎访问、日期、心形/气泡）；人设日期取底包 generatedAt、记忆日期取最新记忆日（MM.dd.yy）。下方保留莫栀真实分区（记忆计数/她学到的/语音）。
6. **全页签改平列表**：去掉 insetGrouped 分组卡，五页签统一 ScrollView 平排版（录屏形态）；动态记录时间改「4:07am」式格式。
7. 版本 0.4.10 (32)。

改动文件：StatusView.swift（五页签重排）、Services/ApprovalLog.swift（新增）、Services/CreationTools.swift（批准落记录）、Services/ReminderService.swift（批准落记录）、Views/ChatView.swift（状态页接浏览器）、Views/ConversationListView.swift（同上）、project.yml。

未动：DoorStateService / ServerEngine / ServerStore / PromptBuilder。

验证：改动文件括号配平通过；删除符号（approvalsSection/computerSection/brainSection/upcomingSection/todaySection/syncSection/identitySection/memorySection/learningSection/voiceSection/identityCard/bodySentence/activityScroll）grep 无残留；theme.isDay/accent/surface/border/museBlue、DoorStateService 字段、MemoryPack.generatedAt 逐个对过。本地无 Swift 工具链，未编译验证。

仍存差距：动态记录中断红点未接（状态核心无中断标记）；电脑页签无实时预览（待小电脑截图通道）；近期云端定时任务未同步到手机；批准记录只含手机本机决定；干活头像真图待补；视频无内嵌播放器。

预览页：~/workspace/your_files/mozhi-status-tabs-preview.html（五页签深色 + 动态记录浅色，390×844，真实数据）。

## 0.4.11 (33) — 装机截图验收修正轮 + 虚拟手机自检

iuL 2026-12-19 18:41–18:42 装机截图指了四处，逐项根源与改法：

### 1. 侧边菜单不能滑动、点一下就回去

- 根源：ContentView 把点按关闭做成 `.overlay` 挂在已经 `.offset(x: 314)` 的 mainContent 上。overlay 的命中区按 mainContent 的布局框（整屏宽）算，不随 offset 走，于是那层 `Color.black.opacity(0.001)` 实际盖满整屏、压在菜单之上：菜单的 ScrollView 收不到滚动手势，任何点按都先命中关闭层。`.disabled(drawerOpen)` 也帮不上忙（它只禁 mainContent 自己的控件）。
- 改法：删掉 overlay 与 disabled。关闭点按层改为独立视图，显式框定在右侧露出的 76pt 条带（`frame(width: 屏宽 − 314 − drawerDrag)` + `offset(x: 314 + drawerDrag)`），只盖露出的内容区，菜单区（左 314pt）不再被任何东西覆盖，ScrollView 正常滚动、行点击正常跳转。另加左滑关闭手势（菜单区与露出条带各一个 simultaneous DragGesture，横向位移占优才触发，不抢竖向滚动）。

### 2. 重叠：状态页双圆圈、••• 菜单过大

- 状态页 ✕/分享双圆圈根源：两个按钮放在系统 `.toolbar` 里，iuL 的 iOS 给工具栏按钮自动套一层玻璃圆底，与我们自画的 Ø48 圆底错位叠成双圈。改法：移出工具栏，改为页面内自定义 topBar（CircleIconButton Ø48 + ShareLink 同款单圆），`navigationBarHidden(true)`。
- ••• 菜单根源：用的是系统 `Menu`，在他的 iOS 上渲染成近整宽大卡、行高过大、盖住气泡。改法：换自定义卡片 overlay：宽 260、圆角 24、行高 48、顶部「创建于 …」13pt 小字、锚在右上 ••• 钮正下方（顶栏下 4pt、右边距 16），点卡外关闭，动作与原来一致（回对话列表/重命名/置顶/归档/删除，删除红字）。

### 3. 聊天页滑不出主界面

- 根源：聊天页隐藏系统导航栏后没有任何返回手势，唯一的出口是 ••• 里的「回对话列表」；且抽屉「主聊天」只切 selection、不清导航栈，在对话里点主聊天仍停在对话里。
- 改法：ContentView 给 mainContent 加左边缘手势（起点 x<28、横向拖动跟手、过 80pt 吸附打开，菜单推满露 76 与录屏一致）；抽屉「主聊天」与标签栏重复点「主聊天」都触发 popToRootRequest，ConversationListView 收到后 `path = []` 回列表。导航链路核对：列表行 Button → `open(id)` → `path=[id]` → navigationDestination → ChatView；新建对话（顶栏圆钮/抽屉新建）→ newConversation + path；抽屉旁聊行 → openConversationRequest → open。均通。
- •••「回对话列表」保留作兜底。

### 4. 底部标签栏压住输入框

- 根源：ContentView 对内容组加了 `.safeAreaPadding(.bottom, 72)`，指望它把 ChatView 的输入框抬到标签栏上方；但 ChatView 是 NavigationStack 推入的页面，其 `safeAreaInset` 输入框只认推入页自己的安全区，祖先的 safeAreaPadding 没传进去。结果输入框贴着系统安全区底（底边距 8），标签栏（62 高、offset 13 下沉，顶边在安全区底上方 49pt）正好压在它身上，只露出胶囊上沿。
- 改法：清距显式传递。ContentView 按键盘状态算 `bottomClearance`（键盘收起 57 = 标签栏顶边 49 + 间距 8；键盘弹起 0），经 ConversationListView 传给 ChatView，输入框 inset 底部加该 padding 并铺背景色。键盘弹起时标签栏下沉隐藏（offset 90 + 透明 + 不可点），输入框靠 safeAreaInset 自动贴键盘。内容组的 safeAreaPadding 改为同值 57/0，服务标签页与列表的滚动留白。

### 顺带：顶栏胶囊状态字

- `statusLineText` 失败态「服务器没连上 · 状态还没同步」把胶囊撑宽。新增展示层短句 `shortStatusLineText`（AvatarNameCapsule.swift 里的 DoorStateService 扩展，不动 DoorStateService 本体）：在线/空闲沿用原句（「服务器身体 · 门开着」），同步中「正在同步」，离线缓存「离线 · 本地缓存」，失败「服务器没连上」。顶栏胶囊、状态页名字下行、抽屉「门」副标题改用短句。胶囊加最大宽 240 + 尾部截断，双保险。

### 虚拟手机自检（新增）

- 新增 UI 测试 target `MozhiAppUITests`（project.yml，bundle.ui-testing，依赖 MozhiApp）与显式 scheme（MozhiApp scheme 的 test 目标指向它；archive 配置不变）。
- 新增 `MozhiAppUITests/ScreenshotTests.swift`：启动 → 01 主聊天列表 → 点菜单钮 02 侧边菜单 → 菜单内上滑 03 滚动后 → 主聊天回列表 → 进对话 04 聊天页 → 05 ••• 菜单 → 点头像 06–10 状态页五页签 → 关闭 → 左边缘滑出 11 菜单 → 标签栏 12 动态 / 13 点子 / 14 目标 / 15 资源库。每张用 XCTAttachment（lifetime .keepAlways）导出。服务器连不上是预期内容，不依赖网络。
- codemagic.yaml 新增工作流 `ios-screenshots`（mac_mini_m2，手动触发）：装 XcodeGen → 下载 XCFrameworks（复用既有锚点）→ xcodegen → 在 iPhone 16（镜像的 iOS 18 运行时，脚本用 simctl 解析具体 UDID）上 `xcodebuild test -only-testing:MozhiAppUITests` → `xcresulttool export attachments` 导出 PNG。Artifacts：`build/screenshots/**` + `build/TestResults.xcresult`。

### 检查

- 改动 Swift 文件括号配平全过；构造点引用手检（ConversationListView/ChatView/RootTabBar 各只有一个构造点，均已更新参数）。
- DoorStateService/ServerEngine/ServerStore/PromptBuilder 未触碰（mtime 仍为 09:04–09:06）。
- project.yml / codemagic.yaml 均通过 YAML 解析；版本号三处同步 0.4.11 (33)（MARKETING_VERSION、App info、WhisperBridge info）。
- 本地无 Swift 工具链，未编译验证；UI 测试需 Codemagic 模拟器实跑确认（元素定位已按现有 accessibilityLabel 对齐：打开侧边菜单/对话选项/看莫栀的状态/关闭/五页签与标签名）。
- 未推 GitHub、未触发构建，等 iuL 看报告点头。
