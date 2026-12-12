# 待办清单（TODO）

> 本清单记录当前 Flutter 重写版尚未落地、按阶段搁置或等待外部输入的事项。
> 标记：✅ 已落地 · 🔴 Phase2 原生桥接 · 🟡 待外部代码 · ⚪ 未移植页面/功能 · ⏸ 已砍掉不恢复。

## ✅ v1.1 已落地（2026-12-12）
- [x] **流式输出**：SSE 逐段渲染，支持中途「停止生成」，断流保留已生成部分并标注「生成中断」。
- [x] **聊天内搜索**：标题栏放大镜 → 过滤消息，显示命中条数。
- [x] **消息长按菜单**：复制 / 收藏 / 取消收藏 / 删除单条。
- [x] **收藏入口打通**：聊天收藏后进入「我的 → 收藏」，取消收藏不再误删（原 `_favorites.first` 越界 bug 已修）。
- [x] **会话搜索**：消息页搜索会话标题与消息内容。
- [x] **记忆搜索**：记忆页按标题 / 内容 / 标签过滤。
- [x] **UI 重构（靛蓝 · 通用现代）**：新配色令牌 + 深浅两套主题跟随系统、圆角/间距/动效令牌、悬浮式底部导航、新气泡与输入栏、分组式「我的」。
- [x] **版本号**：`1.1.0+2`（`pubspec.yaml` 与 `app_version.dart` 已同步）。

## ✅ v1.2.0-rc1 第二批（2026-12-12，版本号维持 1.2.0-rc1+3 不变）
- [x] **键盘遮挡修复**：聊天页输入栏从 `bottomNavigationBar` 移进 body 的 Column。Scaffold 只压缩 body、不会顶起 `bottomNavigationBar`，这是键盘盖住输入框的根因。
- [x] **首页分栏改名**：「置顶」→「重要」，长按菜单同步改为「标为重要 / 取消重要」。
- [x] **通讯录人设系统（第二步）**：新增 `Persona` 模型 + `PersonaController` + Hive `personas` 盒。
  - 通讯录列表＝人设列表（渐变头像、简介、最近一条消息预览与时间），点一下直接进入与该角色的会话。
  - 新建/编辑页：角色名称、一句话简介、人设设定（注入 system）、开场白、6 套头像配色；支持删除。
  - 首次启动播种 3 个示例角色（小柚 / 青野 / 林知），用户删光后不再重复播种。
  - 会话通过 `personaId` 绑定角色，聊天页标题与副标题用人设名与简介；发送时把「你是「X」…」拼进 system，兼容模式下由装配器决定是否降级。
  - 长按角色可「继续聊天 / 重新开始（清空记录）/ 编辑 / 删除」。
- [x] **版本号**：保持 `1.2.0-rc1+3`，本次不改版本号。

## ✅ v1.2.0-rc1 第三批（2026-12-12，版本号仍是 1.2.0-rc1+3）
### 第 1 组 · 聊天操作与记录管理（13 条）
- [x] **聊天记录多选**：长按消息 → 多选，勾选后批量删除 / 转发 / 收藏 / 复制。
- [x] **逐条 / 合并转发**：转发弹层选会话；合并转发把多条形一条「聊天记录」卡片。
- [x] **聊天记录卡片**：卡片气泡 + 全屏记录页（`chat_record_screen.dart`）。
- [x] **拖拽引用发送**：长按消息拖到底部输入栏，松手变成引用块，再发出去。
- [x] **聊天统计**：消息数 / 字数 / 天数 / 模型分布；**统计项可自己勾选**（本机保存）。
- [x] **聊天记录合并**：导入时可选「合并进现有会话」或「整段替换」。
- [x] **记录导入**：JSON 文件导入，补上此前只有导出的缺口。
- [x] **会话切换退役落盘**：离开会话即写回分片并从内存卸载。
- [x] **历史分片存储**：消息进 `session_messages` 箱按会话分片，会话记录只留元数据（老数据自动迁移）。
- [x] **消息撤回**：留占位「你/对方撤回了一条消息」，不显示原文。
- [x] **已读未读**：未读数从消息本身推导，打开会话即清零（通知里切会话未做）。
- [x] **长文全屏阅读**：超长消息先折叠，长按进全屏。

### 扩展系统（9 条）
- [x] **模块管理**：`plugins/<id>/<version>` 目录、启用开关、卸载、目录页解析。
- [x] **导入与日志**：本地 `.tar.xz` 导入 + 详情页运行日志（脱敏、可翻）。
- [x] **官方示例模块**：随包内置 5 个（角色 / 联网搜索 / 服务端助手 / JS 上传 / 空壳），扩展页一键安装。
- [x] **模块注入系统消息**：`prompt` 变体 + 运行期提示词注入系统提示词。
- [x] **模块自定义指令**：清单 `actions` 在详情页「操作」区一键运行。
- [x] **AiyuNative JS 桥**：`luaness.*` 全 Promise，Dart 侧 `__hostResolve` 回灌；QuickJS 在进程内跑。
- [x] **MCP 设置与工具页**：流式 HTTP + JSON-RPC 2.0，initialize / tools/list / tools/call。
- [ ] **模块悬浮窗**：要悬浮窗权限，与第 8 组同类，搁置。
- [ ] **模块作用域**：目前仍是同一个 QuickJS 运行时，未做逐模块隔离。

### 工程
- [x] **构建修复**：Gradle 9 里 `subprojects { afterEvaluate { … } }` 会抛「project already evaluated」，整段删掉；改用参考工程的做法——`gradle.properties` 加 `kotlin.jvm.target.validation.mode=warning`、`android.overridePathCheck=true`、`kotlin.incremental=false`，并把 app 的 Java/Kotlin 目标统一到 17。
- [x] **安装名修复**：`.tar.xz` 安装时优先读包内 `plugin.json` 的 `id`/`name`，不再拿文件名当插件名（否则「角色」会显示成 persona）。
- [x] **第 8 组（17 条）**：读屏 / 截屏 / OCR / ForAI 远控 / DeviceAdmin / 使用统计 / 前台应用 / 无障碍 / 保活 / 开机自启 —— 用户决定搁置观察，本轮不写代码。

## ✅ v1.2.0-rc1 已落地（2026-12-12）
- [x] **UI 按 Telegram 结构重写**：`TgPalette` 深浅两套令牌 + `TgAppTheme`；首页文件夹标签、76dp 会话行、渐变头像、气泡 12dp 圆角 + 8×11 尾巴、同组末条贴角、时间内联在最后一行、折叠式「思考过程」、渐变聊天背景、36dp 头像顶栏。
- [x] **设置页按原版结构重构**：设置首页分组卡 + `AdvancedPage`（多档案：内置预置/自定义，各自保存地址/模型/协议/密钥）、`ThinkingPage`、`AppearancePage`、`DataPage`（配置串 `yuai://cfg/` 导入导出，不含 Key）、`ProxyPage`、`DebugPage`、`AboutPage`。
- [x] **旧内核合并**：`ApiProtocol`（OpenAI / Anthropic Messages 双协议 SSE 流式）、`ApiProfile` 档案体系、`ContextStrategy` 五种上下文装配策略、`reasoning_effort`（Kimi K3 档位映射）、兼容模式 / 连顶部 system / 停用超时 / HTTP 代理。
- [x] **老配置自动迁移**：旧 `custom_url` / `api_key` / `model_name` 自动搬进「custom」档案并设为当前，升级不丢配置。
- [x] **错误提示中文化**：401「API Key 无效或已过期」、403 无权限、404 地址或模型不存在、429 频率/额度；单次失败只提示一条（不再连弹两条）。
- [x] **版本号**：`1.2.0-rc1+3`。

## ⏸ 已砍掉（不恢复）
- 桌宠 / Live2D 悬浮形象。
- 主题换肤自定义（颜色 / 气泡色自定义）——由深浅两套主题替代。

## 🔴 Phase2：Kotlin 原生桥接服务
> 这些能力依赖 Android 系统服务 / 权限，Phase1 的 Flutter 层不直接实现，后续用 Kotlin 桥接。

- [ ] 无障碍服务（AccessibilityService）相关接入。
- [ ] 设备管理员（DeviceAdminReceiver）接入。
- [ ] 外部访问 / 外部链路（ExternalAccessService、ILinkService）与保活。
- [ ] 开机自启（BootCompletedReceiver）与常驻保活（ProactiveMessageService、KeepAliveReceiver）。
- [ ] 悬浮窗 / 音乐悬浮服务（FloatingPetService、MusicFloatingService）。
- [ ] 本地备份 / 恢复服务（BackupService）。
- [ ] 主动消息推送（ProactiveMessageService / Receiver）。

## 🟡 等待外部现成代码再接
- [ ] 模块插件系统（Module 运行时、权限、WebView 容器）。
- [ ] MCP 客户端 / MCP 服务器配置与连接（扩展页 MCP 标签已留空状态占位）。
- [ ] 语音通话（VoiceCallActivity / TestVoiceActivity）。
- [ ] 语音合成 TTS、语音识别 ASR。

## ⚪ 未移植页面 / 功能
- [ ] 对话统计（ChatStatsActivity）与统计展示项自定义。
- [ ] 逐条 / 合并转发与转发详情（ForwardedDetailActivity）。
- [ ] 文本全屏阅读（TextFullScreenActivity）。
- [ ] 图片预览（ImagePreviewActivity）。
- [ ] 第三方 SDK 公示页（SDKActivity）。
- [ ] 上下文设置（ContextSettingsActivity）。
- [ ] 摘要范围选择（SummaryScopeSelectorActivity）。
- [ ] 开发者 / 赞助 / 引导页（DeveloperActivity / SponsorActivity / GuideActivity）。
- [ ] 通讯录：导入、导出、多选操作；添加角色后的资料 / 人设编辑。
- [ ] 设置页：服务商端点与模型下拉预设（当前模型名手动填写）；多套 API 档案切换。
- [ ] 聊天页右上角「布局」图标的实际功能。
- [ ] 消息发送增强：表情面板、附件 / 图片、多条消息延时节奏。
- [ ] 长会话上下文摘要 / 待总结轮次逻辑（当前「待总结」恒为 0）。
- [ ] 记忆增强：相似度检索与得分、时间范围过滤、自动入库、触发词。

## 📌 工程与发布
- [x] 应用内检查更新：仅在我的页手动触发（启动不再自动检查）；拉取 GitHub Pages `update.json`，以 `versionName` 为准（严格高于当前版本才弹窗，相同/更低一律系统 Toast「已是最新版本」，忽略 `versionCode`）；`versionName` 缺失时才用 `versionCode` 兜底。强制更新不可关闭。
- [ ] 发版时同步更新 `pubspec.yaml` 的 `version` 与 `lib/core/app_version.dart` 中的常量，避免版本比对漂移。
- [ ] 升级到新版本时的 APK 下载与安装落地（当前「立即更新」跳转外部浏览器打开 `apkUrl`）。
- [ ] 清理 `lib/core/update/` 与 `core/ui/app_constants.dart`（未被引用，且更新地址仍是旧域名）。
- [ ] 清理调试截图与构建缓存，源码包排除 `build/`、`.dart_tool/`、`.gradle/`。

## v1.2.0-rc1 第四批：人设 XML 导入导出 / 默认不带人设

- [x] 移除内置示例人设（原 `PersonaController.seedIfEmpty()` 播种的小柚 / 青野 / 林知），首次进入通讯录为空白
- [x] 新增 `lib/core/persona_xml.dart`：`PersonaXml.build()` / `PersonaXml.parse()`，根节点 `<yuai-personas version="1">`
- [x] 人设字段映射：`id` `color` `created` `updated` 走属性，`name` `tagline` `prompt` `greeting` 走子元素
- [x] 解析容错：去 BOM、允许根名 `personas`、字段可退化到属性、空文件/非 XML/无 persona/全缺 name 抛 FormatException
- [x] `PersonaController.exportXml()` / `importXml()`：同 id 覆盖、新 id 追加，返回 (新增, 更新)
- [x] 通讯录页右上 ⋮ 菜单：从 XML 导入 / 导出为 XML；空态加「从 XML 导入」入口
- [x] 依赖 `xml: ^6.6.1`（离线 pub get 通过；缓存已有 6.6.1 / 7.1.0 / 7.2.0）
- [x] 真机验证：空态 → 导入 2 条（老森 / 阿柚）→ 导出 yuai-personas.xml（822 B，内容正确）→ 再导入同文件不产生重复
- [x] 立绘 / 桌宠立绘 / 表情包 在对照表中改记「用户自备」，不随包附带

格式示例：

```xml
<?xml version="1.0" encoding="utf-8"?>
<yuai-personas version="1" app="yu.ai" exportedAt="2026-12-12T07:58:05Z" count="2">
  <persona id="demo-sen" color="1" created="1797062261424" updated="1797062261424">
    <name>老森</name>
    <tagline>修东西的手艺人</tagline>
    <prompt>你叫老森，五十岁，修表匠。……</prompt>
    <greeting>来啦，坐。哪儿坏了？</greeting>
  </persona>
</yuai-personas>
```

## 已作废：日志落盘与导出（2026-12-12）

- 用户决定不做，对照表序号 141 标「废弃」。
- 相关代码（`app_log.dart`、`logs_page.dart` 及各处挂点）已从工程中删除。

## v1.2.0-rc1 第五批：对照表 14 条 + 删除示例模块（2026-12-12，版本号不变）

对照表序号 22、25、28、29、30、31、37、39、61、91、92、98、107、142；其余「未实现」57 条统一标「搁置」。

- [x] 22 自定义请求参数、25 连发间隔、28 括号灰化、29 连发条数上限、30 按行拆分连发、31 聊天小功能（双击复制 / 回复震动 / 字数 / 编辑已发消息）—— 代码此前已具备，本批归入设置页「回复与发送」
- [x] 37 / 39 记忆注入：新增 `lib/core/memory/memory_retrieval.dart`，三种方式（关闭 / 模糊匹配 / 完整记忆库），模糊模式可调相关度门槛与带入条数
- [x] 61 聊天背景：会话菜单「聊天背景 / 恢复默认背景」，图片存应用目录，删除会话时一并清理
- [x] 91 发图片 / 视频：新增 `lib/core/media/media_store.dart`；图片支持 Kimi 与 DeepSeek（base64），视频仅 Kimi（Files API 上传后引用，用完删除），其它接入点不开放
- [x] 92 联网搜索：新增 `lib/core/tools/web_search.dart`（Tavily API），聊天页地球图标开关，气泡可查看来源
- [x] 98 MCP 工具自动调用：新增 `lib/core/tools/mcp_client.dart`，`chat_api.dart` 重写为多模态 + 工具调用消息结构（OpenAI 写法，发往 Anthropic 时内部转换），最多 5 轮工具循环
- [x] 107 局域网网关：新增 `lib/core/gateway/lan_gateway.dart`（`/v1/models`、`/v1/chat/completions`，支持流式与访问密钥），入口在「设置 → 联网与工具」
- [x] 142 崩溃页：新增 `lib/core/ui/crash_guard.dart`，界面出错时显示崩溃页（复制错误信息 / 重载）
- [x] 删除扩展区全部示例模块（`extension_controller.dart` 内置列表、扩展页示例分区、`assets/examples/` 5 个包）

真机验证：流式回复、MCP 工具调用（模型调用 → 结果回填 → 继续回答）、局域网网关、扩展页空态、设置入口均已通过。图片 / 视频、Tavily、崩溃页因设备上没有真实密钥，仅做了代码与静态检查。

构建备忘：`flutter build apk` 会卡在连 Google 下载引擎文件，改在 `android` 目录执行 `.\gradlew.bat assembleRelease -Ptarget-platform=android-arm64 --console=plain`，并先设 `$env:FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"`。
## v2.0.0（2026-12-12）

- [x] 版本号改为 `2.0.0+4`（`pubspec.yaml`、`app_version.dart`、`mcp_client.dart` 的客户端版本三处已同步）
- [x] 重新编译 ARM64 包并瘦身签名，`build\arm64\yu.ai-arm64-release.apk`（26,999,358 B，versionName 2.0.0 / versionCode 4）
- [x] WSL `~/yu.ai-update`：替换 APK 与 `update.json`，提交 `1f7a2c0`（gh-pages，领先远端 1 个提交，未推送）