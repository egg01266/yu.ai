# OctChat Plus

一个以私聊、群组为核心的 Flutter 即时通讯客户端，配套自建 TCP/TLS 服务端使用。

OctChat Plus 是双客户端战略里的「主客户端」：账号体系、好友与群组、已读回执、多端同步、附件收发、收藏与转发都在这里；早年的 AI 角色/网关等能力已从主线移除，下文历史章节仅作归档参考。

> 项目仍处于开发阶段，部分功能尚未完成，接口与数据格式可能发生变化。

## 核心特性

- **角色与通讯录**
  - 新建、编辑、删除角色
  - 角色名称、简介、人设和开场白
  - XML 格式的角色导入与导出
  - 默认不附带角色，由用户自行添加或导入
- **对话体验**
  - 流式回复与生成中断
  - 思维链折叠展示
  - 消息搜索、多选、复制、收藏、撤回和删除
  - 逐条转发与合并转发
  - 引用发送、聊天统计和长文全屏阅读
  - 消息记录合并、导入与导出
  - 退出聊天框或把应用切到后台后，正在生成的回复仍会继续并自动落库
- **模型接入**
  - 多套模型配置档案
  - OpenAI 兼容与 Anthropic Messages 协议
  - SSE 流式输出
  - 思考程度、代理、超时和兼容模式
  - 自定义请求参数与回复规则
  - Kimi、DeepSeek 图片输入支持
- **记忆与上下文**
  - 记忆增删改查
  - 关键词检索、时间范围过滤和完整记忆库注入
  - 多种上下文装配策略
- **工具与扩展**
  - QuickJS 扩展运行时与 JS 桥
  - 自定义动作和系统消息注入
  - MCP 服务器与工具调用
  - Tavily 联网搜索
  - 局域网 OpenAI 兼容网关
- **个性化**
  - 浅色与深色主题
  - 自定义主题色和聊天背景
  - Telegram 风格聊天界面

## 当前边界

以下内容目前不做或暂不开放：

- 微信接入：明确不做
- 无障碍、读屏、截屏、远控、设备管理、保活等系统级能力：搁置观察
- 立绘、桌宠素材、表情包等：由用户自行导入，应用不附带
- 引导页、赞助页和 SDK 公示：不适用
- 日志落盘与导出：已废弃

语音通话、语音克隆、音色设计、朋友圈、后台主动消息、多端同步和 WebDAV 等功能仍未实现，详见项目对照表与开发计划。

## 技术栈

- Flutter / Dart
- Android（当前发布目标为 `arm64-v8a`）
- Hive：会话、角色和记忆等本地数据
- SharedPreferences：应用配置
- Dio：网络请求与流式响应
- `flutter_js`：扩展脚本运行
- MethodChannel：Android 原生能力

## 目录结构

```text
lib/
├── core/
│   ├── api/              # 模型协议、请求与流式解析
│   ├── context/          # 上下文装配
│   ├── storage/          # 本地存储
│   └── ui/               # 主题与通用组件
├── features/
│   ├── chat/             # 聊天页面与消息交互
│   ├── contacts/         # 通讯录与角色管理
│   ├── extensions/       # 扩展与 MCP
│   ├── gateway/          # 局域网网关
│   ├── main/             # 主框架
│   ├── profile/          # 我的
│   └── settings/         # 设置页面
├── state/
│   └── reply_hub.dart    # 跨页面回复任务
└── main.dart
android/
└── app/
    └── src/main/kotlin/  # Android 原生代码
```

## 开发环境

- Flutter 3.50 或更新的稳定版本
- Dart 随 Flutter 安装
- Android SDK、JDK 与 Android 构建工具
- Windows、Linux 或 macOS 开发主机
- ARM64 Android 真机用于发布包测试

检查环境：

```bash
flutter doctor
flutter pub get
flutter analyze
```

运行调试版本：

```bash
flutter run
```

构建仅包含 ARM64 原生库的 Release APK：

```bash
flutter build apk \
  --release \
  --target-platform android-arm64
```

产物默认位于：

```text
build/app/outputs/flutter-apk/app-release.apk
```

## 签名说明

签名密钥、密码和 `key.properties` 属于私有材料，不应提交到公开仓库。发布机器上的配置建议采用：

```text
android/key.properties
android/app/keystore/aiyu.jks
```

`key.properties` 示例：

```properties
storePassword=你的密钥库密码
keyPassword=你的密钥密码
keyAlias=aiyu
storeFile=app/keystore/aiyu.jks
```

## 角色 XML 格式

角色导入与导出使用 XML，而不是 JSON：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<yuai-personas version="1" app="yu.ai">
  <persona id="example" color="1">
    <name>示例角色</name>
    <tagline>一句简短的角色介绍</tagline>
    <prompt>角色的完整人设与行为要求</prompt>
    <greeting>角色的开场白</greeting>
  </persona>
</yuai-personas>
```

导入时按角色 ID 处理冲突：相同 ID 更新，新 ID 追加。

## 配置更新

应用通过固定的 `update.json` 地址手动检查更新，不会在启动时自动请求。只有远端 `versionName` 严格高于当前版本时才显示更新窗口；版本相同或更低时提示当前已是最新版本。

## 隐私与安全

- 模型 API Key 仅用于用户配置的服务地址
- 项目不内置测试密钥
- 扩展具备脚本执行能力，只应安装来源可信的模块
- 局域网网关默认应谨慎启用，避免向不可信网络开放
- 公开仓库不得包含签名文件、密码、本地路径或构建产物

## 开发状态

项目仍在迭代，当前重点包括：

- 补齐模型请求规则与记忆能力
- 完善 MCP 和扩展隔离
- 改善后台回复与异常恢复
- 整理未实现、搁置和明确不做的功能边界

## 许可证

具体许可证以仓库根目录的 `LICENSE` 文件为准。第三方依赖遵循各自的许可证。
