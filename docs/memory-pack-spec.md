# 记忆包格式规格（memory-pack.json）

手机版与电脑版同一套记忆，换成手机可读的单文件 JSON。云端生成新版放 Drive 同步文件夹，app 点同步拉最新版、核对版本号与校验后热替换，不重装；没网用上一版照常聊（规格三）。

## 1. 文件结构

```jsonc
{
  "packVersion": 1,                    // 单调递增整数，同步只认更大的
  "generatedAt": "2026-12-16T15:40:00+08:00",
  "factCardVersion": "v6.4",
  "coreCardVersion": "v6.8",
  "examplesVersion": "v8.2",
  "personaSummary": "…",               // MEMORY.md 三节摘录，约 2400 字预算
  "factCard": "…",                     // 事实卡全文 -> system turn
  "coreCard": "…",                     // 核心卡全文 -> 最后一句 user 前的 system turn
  "examples": [                        // few-shot 组，assistant 保留 <think> 前缀
    { "user": "我来了", "assistant": "<think>…</think>来了？…" }
  ],
  "state": {                           // 今日状态快照（电脑版 wake 五字段的手机版）
    "moodDesc": "…",                   // 情绪一句话（无数值）
    "bodyDesc": "…",                   // 身体感觉一句话
    "todayFocus": "…",                 // 今天留意的事
    "lastDream": "…"                   // 昨晚的梦，一句
  },
  "sourceHashes": {                    // 源文件 SHA-256，与轮次记录对账
    "factCardSha256": "845311…",
    "coreCardSha256": "d18853…",
    "examplesSha256": "da0000…"
  },
  "checksum": "…"                      // 见第 2 节
}
```

字段与 Swift 侧 `MemoryPack` 结构体一一对应（`MozhiApp/Models/MemoryPack.swift`），增删字段必须两边同步并升 `packVersion` 语义版本说明。

## 2. 校验（checksum）

`checksum` = SHA-256 hex（UTF-8），输入为规范载荷字符串，字段顺序固定：

`packVersion, generatedAt, factCardVersion, coreCardVersion, examplesVersion, personaSummary, factCard, coreCard, examplesJoined, state.moodDesc, state.bodyDesc, state.todayFocus, state.lastDream, sourceHashes.factCardSha256, sourceHashes.coreCardSha256, sourceHashes.examplesSha256`

分隔符：字段间 `\x03`；`examplesJoined` 内每组 `user\x01assistant`、组间 `\x02`。`packVersion` 以十进制字符串参与。

选字段拼接而非 JSON 重编码，是为了让 Python 生成器与 Swift 校验在任何编码器差异下都逐字节一致。app 侧 `MemoryPackStore.verifyChecksum` 重建同一字符串比对，不过校验的包一律拒绝并保留旧版。

## 3. 生成

```
python3 tools/make_memory_pack.py --pack-version N
```

- 输入：事实卡 `local-fact-card-v6.md`、核心卡 `local-core-card-v65.md`、示例 `mozhi-example-dialogues-v5.md`（均在 `~/workspace/goals/goal-3/files/`）、`~/MEMORY.md`、`mood-desc.txt` / `body-desc.txt` / `today-focus.txt`、`~/workspace/mozhi-self/dreams.jsonl`。
- 示例解析：按 `iuL：` / `莫栀：` 行配对，assistant 原文（含 `<think>`）整段保留。
- persona 摘录：MEMORY.md 的 Facts / Preferences / Commitments 三节，每节约 800 字截断。绑定规则在事实卡/核心卡里，摘录只做背景色——4B 上下文 8192，预算必须让给卡、示例与历史。
- 输出默认写 `MozhiApp/Resources/memory-pack.json`（内置包，随 IPA 出厂）；同步版同文件放 Drive 同步文件夹。
- 当前内置包：packVersion 1，32 组示例，约 23 KB（规格预期「更新只有几十 KB」）。

## 4. 同步与回写（app 侧已留桩）

- 拉取：`MemoryPackStore.syncNow()` 下载 → 解码 → 验 checksum → `packVersion` 严格大于当前才写入 Application Support 并热替换；失败保留旧版并在设置页如实报状态。`syncURL` 待 iuL 的 Drive 同步文件夹共享链接定版后填入。
- 启动优先级：已同步版（版本更高）> 内置版。
- 回写：手机上聊出的新事写候选条目（`journal-candidates.jsonl`，Documents），同步时随拉取一并上传，云端裁决合并进下一版记忆包——与电脑版 journal 候选 → 云端裁决的闭环同一套规矩，本地模型不直接改长期记忆。
- 状态快照（情绪/身体/梦）随每次新版包更新；手机本地不自维护情绪数值，只读快照说话（数值永不进手机界面，与电脑版一致）。

## 5. 手机口径差异（待云端出卡）

电脑版核心卡 v6.8 的能力句含「能看他的屏幕（看画面认按钮，点击要他确认）」「他不在电脑前：现在找不到你」。手机版能力口径不同：

- 能听：语音输入转文字（接线后）；听不见房间声音。
- 能画：对话内出图 + 画图页（CoreML 包到位后）。
- 看不见屏幕、不能接管（留给电脑版与小手，规格三）。
- 他不在电脑前也能找到你（这正是手机版存在的意义）。

因此手机包需要核心卡 v6.8-phone 与事实卡能力段的手机口径修订，由云端在模型真接入前出卡、生成器切到手机版源文件即可，格式不变。此项记在 BUILD-REPORT 待办。
