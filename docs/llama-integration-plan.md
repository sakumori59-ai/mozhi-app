# llama.cpp 集成方案（手机版推理层）

状态：方案定稿，代码骨架已留接口（`ChatEngine` 协议 + `StubEngine`）。
本文写清真接入时每一步怎么做、为什么这么做、验收线在哪。

## 1. 模型文件

- 模型：Huihui-Qwen3.5-4B-abliterated（与 PocketPal 现役同款），GGUF 格式。
- 两档量化，设置页可切换（规格三）：
  - Q6_K：约 3.2 GB，默认档，质量优先。
  - Q4_K_M：约 2.5 GB，低内存/省电档。
- 电脑 9B 不上手机（塞不进、跑不动），定版不变。
- 上下文：8192。KV cache 用 q8_0 量化压内存；4B 在 8192 下 KV 约数百 MB 量级，iOS 单应用内存上限（约 3–4 GB）内可跑。超出预算的历史由 PromptBuilder 截断（见第 4 节）。

## 2. 模型怎么进手机（三条路，顺序即优先级）

1. **app 内下载（正式路）**：首次启动检测 Documents 无模型时，设置页出现「下载模型」按钮，从云端托管地址（Hugging Face 直链或 Drive 直链，iuL 账号下）下载选定档位，支持断点续传（URLSession background download），下载完校验 SHA-256 后启用。之后永不重下，更新只有几十 KB 的记忆包。
2. **手动塞入（兜底路）**：Info.plist 已开 `UIFileSharingEnabled`，iuL 可把 GGUF 文件经「文件」App / 访达拖进莫栀的 Documents，app 启动时扫描 `*.gguf` 自动认领。云端编译环境若一时给不了下载地址，这条路保证手机能先跑起来。
3. **不走 IPA 内置**：2.5–3.2 GB 塞进 IPA 会让每次签名/安装都拖着巨包走，GitHub Actions 产物也难存。定版明确「手机上只装一次、下载一次模型」，模型与 app 分离正合此意。

模型文件命名约定：`mozhi-4b-q6_k.gguf` / `mozhi-4b-q4_k_m.gguf`，放在 Documents 根目录；引擎按设置页档位选文件，缺档位时回退到已有的另一档并在设置页注明。

## 3. llama.cpp 接入方式

- 形式：llama.cpp 官方 SwiftPM 包（`llama.cpp` 仓库自带 `Package.swift`，产出 `llama` XCFramework 目标，Metal 后端默认开）。在 `project.yml` 里加 package 依赖即可，不 vendoring 源码：
  ```yaml
  packages:
    llama:
      url: https://github.com/ggml-org/llama.cpp
      from: "0.0.0"   # 接入时锁定当时的 release tag 并记录
  targets:
    MozhiApp:
      dependencies:
        - package: llama
  ```
- 线程模型：推理在专用串行队列跑，`LlamaEngine`（真实现） conform `ChatEngine`：
  - `loadModelIfNeeded()`：`llama_model_load_from_file` + `llama_init_from_model`（n_ctx=8192、n_batch=512、flash_attn 开、KV q8_0），Metal 全层卸载（n_gpu_layers=999）。
  - `generate(prompt:params:)`：tokenize（ChatML 特殊 token 必须开 `add_special=false`、解析特殊 token）、prefill、逐 token 采样（temp/top_p/min_p/repeat_penalty 链）、命中 stop 字符串或 `<|im_end|>` 结束；每个新 token 增量解码后 yield 进 `AsyncThrowingStream`。
  - 停止：用户发新消息或切后台时置取消标志，采样循环每步检查。
- 内存红线：生成期间不做大图处理；画图（CoreML）与聊天推理互斥运行，画图前释放 llama context、画完重建，避免两套大内存叠加被系统杀进程。
- 速度预期（待真机实测写回）：iPhone 15 Pro（A17 Pro）4B Q6 Metal 约每秒十几到二十余 token，首 token 延迟主要来自 prefill（注入约 3–4k token，数秒级）；与电脑版 35 tok/s、单条 3–6 秒对照，手机慢一些是定版接受的代价（规格：4B 是手机上限）。

## 4. 提示组装（PromptBuilder，已实现）

与电脑版同一套语义，手机端等价物：

| 电脑版 | 手机版 |
|---|---|
| 事实卡注入 system prompt | `pack.factCard` + 今日状态行拼 system turn |
| 示例 32 组 few-shot | `pack.examples` 逐组拼 user/assistant turn，assistant 保留 `<think>` 前缀 |
| 核心卡常驻世界书 depth1 | core card 作为 system turn 插在最后一句 user 之前 |
| 代理 prefill `<think>\n他刚才说的我听懂了。` | assistant turn 以同一锚点开头（`PromptBuilder.thinkAnchor`） |
| broad3 stop strings | `GenerationParams.stopStrings` 原样 |
| amount_gen 448 / temp 0.7 / rep_pen 1.05 | `GenerationParams` 默认值原样 |
| ctx 12288 | ctx 8192，历史按 token 预算截断（保留最近轮次，示例与卡永不截） |

截断策略（真接入时补 token 计数）：先算 system+examples+core 的固定开销，历史从最新往旧装，装满 8192 的 75% 为止；装不下的旧轮次丢弃（记忆靠记忆包摘要兜底，不靠无限历史）。

## 5. 思考隐藏与后处理（ThinkFilter，已实现）

手机没有代理进程，电脑版代理 v2.6 的规则全部搬进进程内：

1. 切分 `<think>...</think>` 与说出口的话；缺开头标签时按代理同法修复（`</think>` 之前全算思考）。
2. 泄漏检测：英文分析标记（Thinking Process / Analyze the Request / Role: 等）、编号英文分析正则、ASCII 字母占比 >60%、约束句标记（最多/不超过/只能说/字数/一次最多）→ 判 `needsRetry`。
3. 重试升级：换更长的中文锚点 + 升 token 预算（512/640）+ 换种子，最多 2 次（`ChatStore.reply` 已实现循环）。
4. 句子收口：最多 3 句、任意位置去重句、粘连重复截断、句尾逗号的截断尾巴丢弃、开头自指令句（他/别/不要/不能起头）不出口。
5. 全灭兜底：「嗯，我在。」——与电脑版同一句。
6. 界面只显示说出口的话，思考永不渲染（规格三「思考藏起来」）；生成中只显示「莫栀在想……」占位。

## 6. 真接入的施工顺序与验收线

1. `project.yml` 加 llama 包依赖，写 `LlamaEngine` 真实现替换 `StubEngine` 注入点（`ChatStore(engine:)` 一行切换）。
2. 模型下载/认领逻辑 + 设置页状态（未装/下载中/已装档位与哈希）。
3. 真机验收（照电脑版判定线缩减版）：定向 15 题逐题过（宝宝接住、栀子花、感觉具体、上次只复述上一句、能力六问按手机版口径：能听语音输入、能画图、看不见屏幕——手机版没有接管，核心卡手机口径需云端另出 v6.8-phone 版，见 BUILD-REPORT 待办）、无英文泄漏、无整条兜底、单条耗时记录真实秒。
4. 验收不过先查注入证据（prompt 落盘日志），不先怪模型——电脑版第 28–30 轮的教训。
