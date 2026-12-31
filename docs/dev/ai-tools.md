# AI Agent · 工具登记与维护

「和 AI 对话查询账目」功能里，AI 通过调用一组**只读工具**来查询本地账目数据，再把结果以图表 / 列表 / 卡片 + Markdown 文字呈现给用户。本文件是**工具注册表的活文档**：新增工具、修改工具、修复工具问题都必须同步更新此处。

- 协议与注册表：[lib/app/ai/ai_query_tool.dart](../../lib/app/ai/ai_query_tool.dart)
- Agent 状态机：[lib/app/ai/ai_agent_engine.dart](../../lib/app/ai/ai_agent_engine.dart)
- 双协议实现：[lib/app/ai/ai_native_tool_protocol.dart](../../lib/app/ai/ai_native_tool_protocol.dart)、[lib/app/ai/ai_prompt_tool_protocol.dart](../../lib/app/ai/ai_prompt_tool_protocol.dart)
- 结构化传输：[lib/app/ai/ai_client.dart](../../lib/app/ai/ai_client.dart)
- 通用交易筛选纯函数：[lib/app/ai/ledger_query.dart](../../lib/app/ai/ledger_query.dart)
- 单测：[test/ai_agent_engine_test.dart](../../test/ai_agent_engine_test.dart)、[test/ai_chat_page_test.dart](../../test/ai_chat_page_test.dart)、[test/ai_client_io_test.dart](../../test/ai_client_io_test.dart)、[test/ai_prompt_tool_protocol_test.dart](../../test/ai_prompt_tool_protocol_test.dart)、[test/ai_query_tool_test.dart](../../test/ai_query_tool_test.dart)、[test/ledger_query_test.dart](../../test/ledger_query_test.dart)

## 架构约定

- **Agent 同时支持两种协议**：优先使用 OpenAI 兼容的原生 Tool Calls；端点明确不支持时，自动模式在本次请求内安全降级到带边界标记的兼容提示词协议。用户也可在 AI 设置中固定协议。
- **工具 schema 是单一事实来源**：每个工具通过 `AiToolSchema` / `AiToolParameter` 声明参数，同时生成原生 function definition 和兼容协议说明，避免两套协议的参数约定漂移。
- **工具全部只读、纯函数**：输入只包含 `AiLedgerSnapshot`（交易 / 账户 / 分类 / 标签 / 汇率 / 冻结余额 / 预算快照 / 月度资产明细）的 `AiToolContext`，另带 `l10n` 语言、当前时间和 `currencyDisplay` 币种显示口径。快照在发送前一次构建，分类与标签只带当前对话所选账本的那一份；工具不接触 Controller、Repository、KV 或任何可写回调。草稿工具位于独立接口，允许异步写本地待确认数据；不持有正式账目提交权限。
- **新增 `AiToolContext` 字段**：① 同步更新上一条的输入清单；② 在本文件的架构约定与工具清单里写明字段含义、默认值（默认值须保留改动前的行为，供只关心金额口径的单测使用）与注入点（`lib/pages/ai_chat_page.dart` 的 `_send`，从 controller 快照组装）；③ 若字段影响展示或回喂文本，补一条单测钉住两种形态（多币种 / 单币种隐藏单位）。
- **每个工具产出 `AiToolResult`**：
  - `summary`：紧凑的结构化文本，**回喂模型**继续推理（含关键数字）。
  - `display`：给聊天页渲染的规格（`AiResultDisplay` 的子类），可为 null。
  - 交易结果 `AiTransactionsDisplay` 自带生成时的交易、账户、分类和标签只读快照，不按 id 回查 Controller。
- **数据范围**：仅当前对话所选账本。聊天页默认选中全局活动账本；在输入区切换后只影响之后的问题和工具上下文，不调用 `switchLedgerBook`，也不改变其它页面。
- **金额口径**：收支统计、金额筛选和工具摘要使用交易保存时冻结的账本本位币金额；转账不计收支且 `baseAmount == 0`，其金额筛选/排序按交易日有效汇率临时折算转出端真实金额，摘要对**跨币种**转账展示转出/转入两端原币（同币种两端金额相同，只报一次）。金额里的币种标识跟随 `AiToolContext.currencyDisplay`（见上条），也就是跟随设置里的「单位样式」：多币种账本、或单币种账本未开「隐藏单位」时摘要按样式输出 `100 ¥` 或 `CNY 100`；单币种 + 隐藏单位时值为 `MoneyCodeDisplay.none`，摘要与表格都不写币种，给模型的系统提示词也不再告知币种代码。多币种表格必须保留币种列或直接在金额中带单位；具体交易列表仍以交易原币为主金额展示。
- **流式与会话**：`AiChatSessionController` 负责页面内消息、取消、重试和能力更新；原生协议逐事件下发正文，正文按 50ms 合并刷新，流式阶段用低成本文本渲染，完成后才做完整 Markdown 解析。停止或断流时保留已收到正文。聊天只保留页面内存会话，离开即清空，不持久化历史。
- **回答来源**：`AiAgentCompleted` 携带真实工具调用统计；聊天页显示“基于账本查询 · N 次”。零工具调用的财务数字回答显示“未查询账本”警告，模型正文不能伪造该状态。
- **边界**：对话主循环最多 5 轮、累计 10 次工具调用；用户单次输入最多 8,000 字符，prior 消息最多 12 条 / 12,000 字符，工具摘要最多 4,000 字符，正文最多 50,000 字符，单个工具参数最多 32,000 字符、单 turn 累计 64,000 字符，reasoning 累计 64,000 字符，单 turn 请求上下文最多 256,000 字符，SSE 最多 10,000 事件，响应体最多 2 MiB，流空闲 45 秒，单次请求总时长 120 秒。传输层校验 `finish_reason` / `[DONE]`；网络失败至多重试一次，且只有尚无可见正文、尚未执行工具时才允许非流式回退。

## 新增一个工具（三步）

1. 在 `ai_query_tool.dart` 写一个实现 `AiQueryTool` 的类：`name`（全局唯一、小驼峰）/ `description`（给模型看：查什么、何时用）/ `schema`（强类型 `AiToolSchema`，参数用 `AiToolParameter` 声明）/ `run(ctx, args)`。
2. 在 `buildAiQueryTools()` 注册一行。
3. **更新本文档的「工具清单」表 + 加单测**（至少覆盖正常路径 + 非法参数降级）。

实现须对缺省 / 非法参数**优雅降级、不抛异常**（有个通用测试会对每个工具喂非法参数断言 `returnsNormally`）。时间窗解析用 `_window(args, now, fallback:)`、类型用 `_type(args)`、取参用 `_str/_num/_int`——复用这些助手，别各写一套。

`AiToolSchema` 是原生 JSON Schema 与兼容提示词协议的唯一事实来源。兼容提示词必须同时输出参数类型、枚举、最小/最大值和必填字段；`AiToolSchema.validateArguments` 会把可无损转换的数字/整数字符串和布尔字符串归一化，并把具体字段错误回喂模型。不要在某个工具里另写一套只有提示词知道、原生 Schema 不知道的约束。

**新增任何输出或展示金额的位置，一律跟随 `ctx.currencyDisplay`**：摘要走 `_baseMoney(ctx, v)`，两端金额等个别格式化走 `formatMoney(..., display: ctx.currencyDisplay)`；不要用 `formatCurrencyNumber` 拼摘要、也不要裸拼 `account.currencyCode`。整列只有同一种币种时（如账户表的「币种」列）用 `ctx.currencyDisplay != MoneyCodeDisplay.none` 判断是否输出整列。单币种隐藏单位下摘要写出币种会把模型引向「合计 CNY 4,300」这类与卡片矛盾的正文。

## 修复工具问题

修 bug / 调整口径时：改实现 → 更新/补单测 → **更新本文件对应行**，保证「工具当前行为」始终可从本文档查到。

## 结果渲染类型（`AiResultDisplay`）

| 类型 | 用途 | 聊天页当前渲染 |
|------|------|------|
| `AiStatDisplay` | 一组指标（收支汇总等） | 统计卡 |
| `AiRankingDisplay` | 排行 / 占比（分类、标签） | 柱状图 `InteractiveBarChart` + 明细 |
| `AiTrendDisplay` | 时间序列 | 折线图 `InteractiveTrendChart` |
| `AiTransactionsDisplay` | 生成时冻结的交易、账户、分类、标签只读快照 | 只读交易列表 `TransactionListCard`，不跳转详情页，也不随之后账本变化 |
| `AiTableDisplay` | 模型自定义多列数据 | 表格 |

> `display` 里的 `title`、统计项 `label` 与表头，以及回喂模型的 `summary`，都经 `AiToolContext.l10n`（`AppLocalizations`）按当前语言解析；工具层仍无 `BuildContext`，语言由上层（聊天页）传入。`description` 与参数 schema 保持中文——它们只给模型看，不随界面语言变化。

## 工具清单

| 工具名 | 作用 | 主要参数 | 底层 | 展示 |
|--------|------|---------|------|------|
| `summary` | 某时间段收入 / 支出 / 净额与笔数 | `range` | `reportSummary` | Stat |
| `categoryRanking` | 某时间段某类型按顶级分类的金额排行与占比 | `type`,`range`,`limit` | `reportCategoryStats` | Ranking |
| `tagRanking` | 某时间段某类型按标签的金额排行与占比 | `type`,`range`,`limit` | `reportTagStats` | Ranking |
| `queryTransactions` | 按类型 / 时间 / 金额区间 / 关键词筛选具体交易；未指定类型时固定排除退款 | `type`,`range`,`minAmount`,`maxAmount`,`keyword`,`sortBy`,`limit` | `queryLedgerEntries` | Transactions（只读） |
| `largestTransactions` | 某时间段某类型金额最大 / 最小的若干笔 | `type`,`range`,`limit`,`ascending` | `queryLedgerEntries` | Transactions |
| `trend` | 某时间段某类型的趋势序列（短范围按天、长范围按月） | `type`,`range` | `reportTrend` | Trend |
| `compare` | 指定月份与上月、去年同月的收支环比 / 同比 | `month` | `reportMonthlyComparison` | Stat |
| `assetHistory` | 按资产 ID 分页读取两端相关流水及月快照明细 | `accountId`,`offset`,`limit` | `AiLedgerSnapshot` | — |
| `accountsOverview` | 各账户名称、币种与余额一览（不含隐藏账户；隐藏单位时整列不输出「币种」） | — | `ctx.balanceOf` + `convertAccountBalancesToBase` | Table |
| `netWorth` | 总资产 / 总负债 / 净资产（外币直接采用手填本位币金额；缺金额不返回部分总和） | — | `convertAccountBalancesToBase` | Stat |
| `creditCardBill` | 信用类账户的欠款、可用额度、本期账单与还款日；多币种时表格保留币种列 | — | `credit_card.dart` | Table |
| `budgetStatus` | 某预算期的预算、已花、剩余、剩余日均与需要关注的分类（预算口径，排除标记「不计入预算」的支出） | `month` | `budget_status.dart` | Stat |

**时间窗参数 `range` 预设**：`thisMonth` / `lastMonth` / `thisYear` / `lastYear` / `last7Days` / `last30Days` / `last3Months` / `last6Months` / `last12Months` / `all`；或用 `start`+`end`（`YYYY-MM-DD`）指定显式区间。


accountsOverview 的 snapshots 参数为 true 时返回当前账本最近 12 份保存的月度资产总额及相邻记录差额，缺失估值显示为 —。差额不能用作消费额。图文由统一 Agent 接收，查询工具不提供写入接口。

## Gemini 工具兼容

流式调用缺少 index 且带非空 id 时，客户端按当前响应的调用 id 分配本地下标。只保留 extra_content.google.thought_signature 供本轮工具结果回传，不写入历史或日志。能力检测依次检查普通补全、流式文本、非流式工具调用。最后一步通过不能替代流式查账验证。

## 统一多模态对话与草稿工具

`AiAgentTool` 共用协议声明；`AiQueryTool` 继续同步只读。`AiDraftTool` 只接收读取状态、异步修改草稿和展示选图入口三个受限端口。模型没有 Controller、repository 或确认保存入口。普通聊天不经过独立用途分类器，不按图片或草稿存在与否分流。

| 工具 | 当前行为 |
| --- | --- |
| `reviewState` | 读取当前账本的任务、稳定观察 ID、原始证据、资产类别及所属平台、分类、近期流水和本地试算 |
| `requestImages` | 引导点击现有图片按钮，系统选择器仍由用户打开 |
| `reviewTask` | 创建、继续、暂停、取消任务，记录已确认信息与待答问题 |
| `observeAsset` | 保留实际名称、币种、金额、类别、平台来源和图片引用；跨图同项去重，冲突保留；无核对任务时拒绝写入 |
| `matchAsset` | 按稳定观察 ID 修改归属；平台必须有用户或截图证据，并与本地平台名称核实一致；平台总额不能作为资产明细 |
| `newReviewPlatform` / `newReviewAsset` | 创建待新增平台和资产；区分原本持有与从其他资产转入，确认前不创建正式对象 |
| `reviewOperation` | 按稳定操作 ID 替换收支、转账和独立投资损益，保留用户解释依据；无依据或疑似已记流水时拒绝 |
| `transactionDraft` | 独立付款/记账草稿，可与资产任务共存，确认按钮单独提交 |
| `reviewTrial` | 本地按分计算拟变动及剩余差额、可确认组；模型不能用手算代替 |
| `refreshReview` | 用户明确确认旧金额仍有效后刷新日期与基准，旧截图不会自动当作今天余额 |
| `reviewBatch` | 多项命令使用各自同一份 schema 和写入检查，逐项持久化并返回实际进度；任一失败保留已完成草稿，不写正式账目 |

每轮附带本地草稿状态及本轮图片 ID。近期文字按账本隔离；图片只在当前 turn 的工具循环内回传，不把 base64 拼入长期历史。图片字节数与文本长度分别限制，本轮最多 6 张、合计 12 MiB；任务原图使用应用私有附件存储，SQLite payload 保存引用。工具调用有轮次与数量上限，异常不自动重复已执行的业务操作。

正式确认由本地清单携带当前版本执行：转账关联整组、部分确认、金额精度、数据变化、当日有效性、重复交易均检查。现有资产用已解释的流水/损益达到目标，不改初始余额。账目、平台、资产、分类、当月快照和剩余任务在同一个 SQLite 事务提交。重复确认旧版本拒绝，保存后重启读取已提交状态。聊天说确认只可展示清单。

投资损益独立影响余额和投资统计，排除日常收支及消费预算。查询成功计数只统计实际读取账目的工具；草稿更新失败通过失败事件回喂模型，不显示为账本查询成功。

最近批次撤销检查关联流水与账户、后续引用及任务变化；成功后恢复待重新核对项目并使旧确认失效。复杂历史纠错与任意历史批次撤销尚未实现。Android 生命周期与真实模型验收须单独记录，自动化通过不代表全部场景通过。

普通付款草稿遵从统一支出账户，资产核对补记继续使用对应资产账户。外币付款保留原币并复用已有记账页确认汇率、结算及附件；待确认项使用本地生成的稳定流水 ID，重启时按已保存流水清理完成标记，重复打开不能重复入账。
