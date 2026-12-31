# 截图识账与外部意图接口

外部实现参考：[花有谱页面自动记账：实现与接入评估](huayoupu-auto-accounting.md)。该文档仅记录调研，不改变下述功能与权限边界。

Veri Fin 本体不监听任何通知或屏幕：不注册 `NotificationListenerService`、不注册 `AccessibilityService`、不申请短信权限。自动记账能力由两条**用户主动触发**的路线提供，全部只产草稿、绝不静默落账。

## 路线 A · 截图识别

- 底栏 AI 支持多图更新资产。AI 记账弹层保留单笔交易识别。分享图片后先选用途。
- 用户确认发送后，原图作为 image_url 发送到兼容视觉模型。PNG、JPEG、WebP 合计最多 12 MB，最多 6 张。
- 截图不写入账本、日志或聊天历史。
- App 内相册选图、拍照附件与头像读取完成后立即删除 `image_picker` 在应用缓存里的副本；
  相册原图不变，失败也会清理应用缓存副本。
- 其他 App 分享的 `content://` 图片由原生层分块读取并累计大小，超过 25 MB 立即停止，不做全量 `readBytes()` 后再检查。


## 路线 B · 外部意图接口

- 显式导出的 Intent：Action `top.talyra42.verifin.action.CAPTURE_TEXT`，Extra `text`，目标 `ShareReceiverActivity`；Tasker、MacroDroid 等自动化工具用它送入账单原文，解析交给用户配置的 AI。用户文档见 [automation.md](../product/automation.md)。
- 安全边界：文本输入长度限制、简单频率限制；收到后只产草稿弹确认，绝不静默落账。
- 应用锁启用时，分享/采集与小组件路由入口先等待锁屏解除，再消费原生队列中的内容；
  锁屏期间不发起 AI 请求或切换账本。

## 共同约定

- **AI 为硬门槛**：两条路线都依赖 `AiSettings`，未配置时入口引导去 AI 设置页；主推本地 Ollama/LM Studio（文本不出设备）。
- 图片请求使用独立多模态消息。纯文本分享继续走文本解析。
- **无新增数据表**：草稿当场确认或放弃，不落库；新增偏好仅为设备本地 KV，不进备份。
- 资产变更由用户核对确认后保存。AI 不直接操作数据库。

## 明确不做

| 通道 | 原因 |
|------|------|
| NLS 通知监听 | 与「数据自主、本地优先」的产品立场冲突，且 App 被杀即停、依赖前台服务保活 |
| 无障碍读屏/截屏 | 同上，且是最重的权限 |
| 短信监听 | 同上（`RECEIVE_SMS` 敏感） |
| Xposed/Root/LSPatch/Shizuku | 用户群与 GitHub Releases 分发模式不符 |
| MediaProjection 常驻录屏 | 监听类，且 Android 14+ 授权更严 |

## 实现落点

- `lib/app/ai/ai_snapshot.dart` 校验视觉模型的响应，`lib/pages/ai_asset_review.dart` 展示资产核对页。
- `lib/app/ai/ai_entry_parser.dart`：`buildCapturedEntryPrompt` / `requestCapturedEntryDraft`；
- `lib/pages/capture_entry.dart`：识别流程；
- 原生 `ShareReceiverActivity` + MainActivity 采集桥接；`consumeCaptureImage` / `consumeCaptureText` 拉取（仿快速记账 intent 模式，保持单实例）。

## 验收

- 微信/支付宝/银行 App/云闪付真实账单截图各若干张，金额与收支方向必须准（分类允许用户改）；分享入口冷启动、已运行、连续分享多张均可用；识别失败有兜底草稿。
- 自动化 Intent 冷启动（App 未运行）与运行中都能正确弹出确认页。
- 识别失败或无余额时不写账。
- 用 CI 包复验分享、选图和取消发送。
