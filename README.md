<div align="center">

<img src="assets/brand/verifin_icon_1024.png" width="112" alt="Veri Fin" />

# Veri Fin

**完全免费 · 本地优先的 Android 记账应用**

[官网](https://verifin.talyra42.top/) · [下载最新版](https://github.com/LumiDesk/verifin/releases) · [产品文档](docs/product/product.md) · [问题反馈](https://github.com/LumiDesk/verifin/issues)

[![官网](https://img.shields.io/badge/官网-verifin.talyra42.top-346edb?style=flat-square)](https://verifin.talyra42.top/)
[![Release](https://img.shields.io/github/v/release/LumiDesk/verifin?style=flat-square&label=版本&color=346edb)](https://github.com/LumiDesk/verifin/releases)
[![Stars](https://img.shields.io/github/stars/LumiDesk/verifin?style=flat-square&label=Stars&color=f59e0b)](https://github.com/LumiDesk/verifin/stargazers)
[![Downloads](https://img.shields.io/github/downloads/LumiDesk/verifin/total?style=flat-square&label=下载&color=3498db)](https://github.com/LumiDesk/verifin/releases)
[![Issues](https://img.shields.io/github/issues/LumiDesk/verifin?style=flat-square&label=Issues&color=64748b)](https://github.com/LumiDesk/verifin/issues)
[![License](https://img.shields.io/badge/许可证-GPL--3.0--or--later-16a34a?style=flat-square)](LICENSE)

<br />

![Android](https://img.shields.io/badge/Android-3DDC84?style=flat-square&logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.47.2-02569B?style=flat-square&logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.x-0175C2?style=flat-square&logo=dart&logoColor=white)
![SQLite](https://img.shields.io/badge/SQLite-003B57?style=flat-square&logo=sqlite&logoColor=white)

<br />

![本地优先](https://img.shields.io/badge/本地优先-346edb?style=flat-square)
![无账号](https://img.shields.io/badge/无账号-16a34a?style=flat-square)
![无广告与遥测](https://img.shields.io/badge/无广告%20·%20无遥测-64748b?style=flat-square)
![可选 AI](https://img.shields.io/badge/可选%20AI-8b5cf6?style=flat-square)
![多币种](https://img.shields.io/badge/多币种-f59e0b?style=flat-square)
![加密备份](https://img.shields.io/badge/加密备份-0ea5e9?style=flat-square)

</div>

---

> 账本是你的，数据也是。

Veri Fin 是一款仅面向 Android 的个人记账应用。没有账号、没有自有服务端、没有广告，也不接入行为遥测。账本保存在你的设备上；只有你主动使用导出、WebDAV 备份或 AI 功能时，相关数据才会发送到你选择的目标。

## 界面预览

周期记账支持「每个 A 股交易日」：启用后从深交所下载公开年历并在本机缓存，打开应用时补记。此请求只含日历月份，不上传账目；定投使用转账规则，操作说明见 [交易日定投](docs/dev/trading-day-recurring.md)。

<div align="center">

| 首页 | 资产 | 看板 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/home.jpg" width="240" alt="首页" /> | <img src="docs/screenshots/assets.jpg" width="240" alt="资产" /> | <img src="docs/screenshots/reports.jpg" width="240" alt="看板" /> |

</div>

## 核心能力

- **运动计时**：从「我的 → 运动」启动居家训练，次数动作手动完成，计时动作与休息自动衔接；Android 前台服务支持锁屏和后台提醒，训练设置在本机保存。详见 [运动计时](docs/dev/fitness.md)。

- **快速记账**：支出、收入、转账，支持多级分类、多标签、图片附件、退款和周期记账。
- **账本与资产**：多账本隔离、多币种账户、离线汇率、信用账户、净资产与余额趋势；月度快照按账户核对，按资产类别或银行卡对比。
- **预算与看板**：首页展示分类预算、已支出与剩余；支持总预算、按日预算、自定义预算周期，以及日常、月度、年度多维分析。
- **统一支出账户**：为每个账本指定日常扣款账户，手动、AI、导入确认与周期支出统一扣款，历史记录保持原账户。
- **可选 AI**：用自己的 OpenAI 兼容端点进行图文问答、查询账目和连续资产核对；本地保存待确认草稿，点击确认后入账。
- **数据由你掌控**：账本保存在本地，支持加密备份、WebDAV、账单导入和本应用 CSV 导出。
- **Android 原生体验**：桌面小组件、快捷磁贴、本地提醒、系统分享入口和应用锁。

完整功能、数据口径与当前边界见 [产品文档](docs/product/product.md)，逐项验收标准见 [验收清单](docs/product/acceptance-checklist.md)。

## 技术栈

| 模块 | 技术实现 |
| --- | --- |
| 客户端 | Flutter 3.47.2、Dart 3，仅发布 Android |
| 界面 | Material 3、`fl_chart`、`anchored_menu`，可选液态玻璃底栏 |
| 数据 | SQLite（`sqflite`）、SharedPreferences、分层数据库迁移 |
| 备份与安全 | AES-GCM + PBKDF2、流式 ZIP、WebDAV、Android SAF |
| AI 视觉与问答 | Gemini 或其他兼容端点、原图识别、只读查询工具 |
| Android 集成 | Jetpack Glance 小组件、本地通知、快捷磁贴、MethodChannel |

## 下载

可以从 [官网](https://verifin.talyra42.top/) 或 [GitHub Releases](https://github.com/LumiDesk/verifin/releases) 下载 Android 安装包。GitHub 分发版提供 `arm64-v8a` APK。

升级前请先在应用内导出备份，直接覆盖安装，不要卸载应用或清除应用数据。

## 开发

```bash
flutter pub get
flutter run -d <android-device-id> --flavor diagnostic
flutter analyze && flutter test
```

开发环境使用 Flutter 3.47.2、JDK 17+（CI 固定 17）和 Android SDK（含 NDK 与 CMake）。日常调试必须使用独立数据目录的 `diagnostic` flavor；环境自检、真机验收和 release 检查见 [Android 开发](docs/dev/android-development.md)。

GitHub Actions 的 CI 在独立模拟器上检查首次启动、保存月度快照及重启后读取快照。查看截图请下载 [云测报告](docs/dev/android-development.md#云端测试) 中说明的 android-report。

开发时运行相关测试。main 云测覆盖全量测试与 Android 模拟器，纯版本发布可复用上次完整云测结果。标签构建等待同一提交的 main 检查通过。

正式 APK/AAB 由 CI 构建，本地 APK 不作为交付物。渠道差异、R8 和签名约束以 [技术决策](docs/dev/tech-decisions.md) 与工作流为准。

## 文档

| 文档 | 内容 |
| --- | --- |
| [产品文档](docs/product/product.md) | 产品定位、功能范围与当前边界 |
| [验收清单](docs/product/acceptance-checklist.md) | 当前能力与 Android 验收项 |
| [架构导览](docs/dev/architecture.md) | 分层、源码导航与文档权威顺序 |
| [统一设计](docs/design/design-system.md) | 排版、材质、导航与交互规范 |
| [组件注册表](docs/design/components.md) | 可复用组件、弹窗和纯函数入口 |
| [技术决策](docs/dev/tech-decisions.md) | 数据口径、备份范围与关键技术取舍 |
| [Android 开发](docs/dev/android-development.md) | 工具链、真机调试与交付检查 |
| [贡献指南](CONTRIBUTING.md) | Issue 反馈与仓库维护约定 |

## Star History

<a href="https://www.star-history.com/?type=date&repos=LumiDesk%2Fverifin">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=LumiDesk/verifin&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=LumiDesk/verifin&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=LumiDesk/verifin&type=date&legend=top-left" />
 </picture>
</a>

## 支持项目

Veri Fin 完全免费，也不通过广告或数据变现。如果它帮到了你，欢迎在 [爱发电](https://afdian.com/a/talyra42) 支持项目；点一个 Star 或提交 Issue，同样很有帮助。

## 截图更新资产

检测能力时，设置页依次显示普通对话、流式输出和工具调用。排查时请记录失败步骤和错误提示，遮挡密钥。

从底栏进入 AI，打开设置，选择 Google Gemini 并填写自己的 API Key，默认模型为 `gemini-3.1-flash-lite`。输入“更新目前的资产”或点选图按钮，选择最多 6 张 PNG、JPEG 或 WebP，总计不超过 12 MB。确认发送后，原图及匹配所需的名称、平台、币种会发给所选服务。

人民币账本可在聊天中核对人民币资产。请按服务商条款使用，先遮挡敏感信息。确认后发送图片，后续解释差额时发送待处理名称、差额及原因。原图不写入核对任务。核对期间可直接点选原因，也可回复“微信算支出”。漏记收支使用「其他」分类，备注「资产核对补记」。投资损益在 AI 更新历史中按月汇总，影响余额，排除日常收支与预算。等额转账需同时核对两端。

点击确认更新会同步写入已确定项目和当月快照，其余项目留在本机，重启后可继续。跨日请补新截图。当月首次保存时，未核对项目沿用账面推算值。历史页可撤销本月最近一次无后续冲突的更新。首次纳入原有资产时可选择现有平台和资产类别。外币请使用手动资产管理。

## 许可证

Veri Fin 基于 [GNU General Public License v3.0 or later](LICENSE) 发布。第三方组件和本地 vendor 源码保留各自的许可证。
