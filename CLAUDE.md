[AGENTS.md](AGENTS.md)

Android 月度快照云测与报告见 [开发说明](docs/dev/android-development.md#云端测试)。

底栏中间的 AI 入口打开独立会话。截图发送、核对与撤销见 [截图识别](docs/dev/auto-capture.md) 和 [月度资产](docs/dev/monthly-assets.md)。

Gemini 工具分片与能力检测约定见 [AI 工具](docs/dev/ai-tools.md)。

## AI 资产核对

资产核对补记按对应账户入账，绕过统一支出账户。investmentMark 只参与账户余额和投资汇总，不计日常收支及预算。查询工具保持只读，草稿按账本隔离，必须点击确认才写正式账目。

开发时运行相关测试。main 云测覆盖全量测试与 Android 模拟器，纯版本发布可复用上次完整云测结果。标签构建等待同一提交的 main 检查通过。

统一图文 Agent、草稿工具权限和逐项验收执行规则以 [AGENTS.md](AGENTS.md#需求执行与验收) 与 [AI 工具](docs/dev/ai-tools.md) 为准。
