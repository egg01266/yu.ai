import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_version.dart';
import '../../core/gateway/lan_gateway.dart';
import '../../core/llm/api_profile.dart';
import '../../core/llm/context_assembler.dart';
import '../../core/ui/system_toast.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/update_dialog.dart';
import '../../state/session_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/usage_store.dart';
import 'settings_widgets.dart';

/* ------------------------------------------------------------------ */
/*  服务与模型                                                          */
/* ------------------------------------------------------------------ */

class AdvancedPage extends StatelessWidget {
  const AdvancedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final store = settings.profiles;
    final profile = settings.activeProfile;
    final isBuiltin = store.isBuiltin(profile.id);

    return Scaffold(
      appBar: AppBar(
        title: const Text('服务与模型'),
        actions: [
          IconButton(
            tooltip: '新建档案',
            onPressed: () async {
              await settings.createProfile(name: '新档案');
              if (context.mounted) {
                await SystemToast.show(context, '已新建空白档案，请填写地址与模型');
              }
            },
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText(
            '每个档案各自保存地址、模型、协议和密钥，互不覆盖。内置预置只能改地址与模型，想改名就先新建一个自定义档案。',
          ),
          SettingCard(
            title: '当前档案',
            children: [
              DropdownRow<String>(
                title: '接入配置',
                value: profile.id,
                items: [
                  for (final p in store.all) MapEntry(p.id, p.displayName),
                ],
                onChanged: (id) => settings.setActiveProfile(id),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.link,
                title: '请求地址',
                desc: profile.chatUrl.isEmpty
                    ? '尚未填写 API 地址'
                    : profile.chatUrl,
                onTap: null,
              ),
            ],
          ),
          SettingCard(
            title: '连接信息',
            children: [
              TextRow(
                keyName: 'url_${profile.id}',
                title: 'API 地址',
                initial: profile.baseUrl,
                hint: 'https://api.example.com/v1',
                onChanged: (v) => settings.saveProfile(
                  profile.copyWith(baseUrl: v.trim()),
                ),
              ),
              const SettingDivider(),
              TextRow(
                keyName: 'model_${profile.id}',
                title: '模型名称',
                initial: profile.model,
                hint: '如 kimi-k3 / deepseek-chat',
                onChanged: (v) => settings.saveProfile(
                  profile.copyWith(model: v.trim()),
                ),
              ),
              const SettingDivider(),
              TextRow(
                keyName: 'key_${profile.id}',
                title: 'API 密钥',
                initial: settings.activeKey,
                hint: 'sk-...',
                obscure: true,
                onChanged: (v) => settings.setProfileKey(profile.id, v),
              ),
              const SettingDivider(),
              DropdownRow<ApiProtocol>(
                title: '接口协议',
                value: profile.protocol,
                items: [
                  for (final p in ApiProtocol.values) MapEntry(p, p.label),
                ],
                onChanged: (p) => settings.saveProfile(profile.copyWith(protocol: p)),
              ),
            ],
          ),
          SettingCard(
            title: '校验',
            children: [
              NavRow(
                icon: Icons.bolt,
                title: '测试连接',
                desc: '向当前档案发一条 ping，验证地址 / 密钥 / 模型',
                onTap: () => _test(context, settings),
              ),
              if (isBuiltin) ...[
                const SettingDivider(),
                NavRow(
                  icon: Icons.restore,
                  title: '恢复默认地址与模型',
                  desc: '把当前预置档案改回内置值',
                  onTap: () async {
                    final base = builtinProfiles.firstWhere((e) => e.id == profile.id);
                    await settings.saveProfile(
                      profile.copyWith(baseUrl: base.baseUrl, model: base.model),
                    );
                    if (context.mounted) await SystemToast.show(context, '已恢复默认');
                  },
                ),
              ] else ...[
                const SettingDivider(),
                NavRow(
                  icon: Icons.delete_outline,
                  title: '删除此档案',
                  desc: '同时删除该档案保存的密钥',
                  onTap: () async {
                    await settings.deleteProfile(profile.id);
                    if (context.mounted) await SystemToast.show(context, '档案已删除');
                  },
                ),
              ],
            ],
          ),
          const HintText(
            '密钥只存在本机的应用私有目录，不会写入导出的配置串，也不会上传到任何服务器。',
          ),
        ],
      ),
    );
  }

  Future<void> _test(BuildContext context, SettingsController settings) async {
    if (!settings.isConfigured) {
      await SystemToast.show(context, '请先填写地址、模型与密钥');
      return;
    }
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    String message;
    try {
      final reply = await settings.testConnection();
      message = '连接成功：${reply.length > 40 ? '${reply.substring(0, 40)}…' : reply}';
    } catch (e) {
      final text = e.toString().replaceFirst('Exception: ', '');
      message = '连接失败：$text';
    }
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    if (context.mounted) await SystemToast.show(context, message);
  }
}

/* ------------------------------------------------------------------ */
/*  对话与思考                                                          */
/* ------------------------------------------------------------------ */

class ThinkingPage extends StatelessWidget {
  const ThinkingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final c = settings.config;

    return Scaffold(
      appBar: AppBar(title: const Text('对话与思考')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('思考程度会映射成服务商的 reasoning_effort；不支持的模型不会携带该参数。'),
          SettingCard(
            title: '思考',
            children: [
              DropdownRow<String>(
                title: '思考程度',
                value: c.thinkingLevel,
                items: const [
                  MapEntry('auto', '自动（交给服务端）'),
                  MapEntry('low', '低'),
                  MapEntry('medium', '中'),
                  MapEntry('high', '高'),
                ],
                onChanged: (v) => settings.update((cfg) => cfg.thinkingLevel = v),
              ),
              const SettingDivider(),
              SwitchRow(
                title: '显示思考过程',
                desc: '把 reasoning_content / thinking 折叠展示在气泡上方',
                value: c.showReasoning,
                onChanged: (v) => settings.update((cfg) => cfg.showReasoning = v),
              ),
              const SettingDivider(),
              SwitchRow(
                title: '请求携带 enable_thinking',
                desc: '部分网关用这个字段开启思考，普通 OpenAI 端点请关闭',
                value: c.enableThinking,
                onChanged: (v) => settings.update((cfg) => cfg.enableThinking = v),
              ),
            ],
          ),
          SettingCard(
            title: '上下文',
            children: [
              SwitchRow(
                title: '携带历史上下文',
                desc: '关闭后每次只发送本轮输入（最省 token）',
                value: c.contextOn,
                onChanged: (v) => settings.update((cfg) => cfg.contextOn = v),
              ),
              const SettingDivider(),
              DropdownRow<String>(
                title: '装配策略',
                value: c.contextStrategy,
                items: [
                  for (final s in ContextStrategy.values) MapEntry(s.key, s.label),
                ],
                onChanged: (v) => settings.update((cfg) => cfg.contextStrategy = v),
              ),
              const SettingDivider(),
              SliderRow(
                title: '历史窗口',
                value: c.maxHistoryRounds,
                min: 2,
                max: 60,
                unit: ' 轮',
                desc: '1 轮 = 1 问 + 1 答，超出部分自动丢弃',
                onChanged: (v) => settings.update((cfg) => cfg.maxHistoryRounds = v),
              ),
            ],
          ),
          SettingCard(
            title: '兼容性',
            children: [
              SwitchRow(
                title: '兼容模式',
                desc: '把除首条外的 system 消息转成 user，缓解平台只允许一条 system',
                value: c.compatibilityMode,
                onChanged: (v) => settings.update((cfg) => cfg.compatibilityMode = v),
              ),
              const SettingDivider(),
              SwitchRow(
                title: '连顶部 system 一起转换',
                desc: '含人设与提示词，谨慎开启',
                value: c.convertTopSystem,
                enabled: c.compatibilityMode,
                onChanged: (v) => settings.update((cfg) => cfg.convertTopSystem = v),
              ),
              const SettingDivider(),
              SwitchRow(
                title: '停用请求超时',
                desc: '关闭默认的 3 分钟接收超时，适合长回答',
                value: c.disableTimeout,
                onChanged: (v) => settings.update((cfg) => cfg.disableTimeout = v),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  外观                                                                */
/* ------------------------------------------------------------------ */

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final scale = settings.config.fontScale;

    return Scaffold(
      appBar: AppBar(title: const Text('外观')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('深浅色跟随系统，不在应用内单独切换——这样系统截图与深色模式不会打架。'),
          SettingCard(
            title: '聊天',
            children: [
              SliderRow(
                title: '气泡字号',
                value: (scale * 100).round(),
                min: 85,
                max: 125,
                unit: '%',
                desc: '默认 100%，只影响聊天气泡正文',
                onChanged: (v) => settings.update((cfg) => cfg.fontScale = v / 100),
              ),
            ],
          ),
          SettingCard(
            title: '待接入',
            children: const [
              SwitchRow(
                title: '自定义气泡颜色',
                desc: 'Phase2 与主题包一起做，当前用官方配色',
                value: false,
                enabled: false,
              ),
              SettingDivider(),
              SwitchRow(
                title: '聊天背景图',
                desc: 'Phase2 支持自定义背景与透明度',
                value: false,
                enabled: false,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  数据与备份                                                          */
/* ------------------------------------------------------------------ */

class DataPage extends StatefulWidget {
  const DataPage({super.key});

  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  final _importCtrl = TextEditingController();

  @override
  void dispose() {
    _importCtrl.dispose();
    super.dispose();
  }

  Future<void> _exportConfig() async {
    final settings = context.read<SettingsController>();
    final text = settings.exportConfigString();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    await SystemToast.show(context, '配置串已复制（${text.length} 字符，不含密钥）');
  }

  Future<void> _importConfig() async {
    final settings = context.read<SettingsController>();
    final raw = _importCtrl.text.trim();
    if (raw.isEmpty) {
      await SystemToast.show(context, '先粘贴配置串');
      return;
    }
    try {
      final message = await settings.importConfigString(raw);
      _importCtrl.clear();
      if (!mounted) return;
      await SystemToast.show(context, message);
    } on FormatException catch (e) {
      if (!mounted) return;
      await SystemToast.show(context, e.message);
    } catch (_) {
      if (!mounted) return;
      await SystemToast.show(context, '配置串解析失败');
    }
  }

  Future<void> _exportChats() async {
    final sessions = context.read<SessionController>();
    final payload = jsonEncode({
      'version': 1,
      'kind': 'chat',
      'exportedAt': DateTime.now().millisecondsSinceEpoch,
      'sessions': [for (final s in sessions.sessions) s.toMap()],
    });
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    await SystemToast.show(
      context,
      '聊天记录已复制（${sessions.sessions.length} 个会话，${payload.length} 字符）',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('数据与备份')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('配置串形如 yuai://cfg/…，只含设置与自定义档案，不含任何密钥。'),
          SettingCard(
            title: '配置',
            children: [
              NavRow(
                icon: Icons.upload_outlined,
                title: '导出配置串',
                desc: '复制到剪贴板，可发给另一台设备',
                onTap: _exportConfig,
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.download_outlined,
                title: '导出聊天记录',
                desc: '把全部会话序列化为 JSON 复制走',
                onTap: _exportChats,
              ),
            ],
          ),
          SettingCard(
            title: '导入配置串',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                child: TextField(
                  controller: _importCtrl,
                  minLines: 3,
                  maxLines: 5,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: '粘贴 yuai://cfg/… 开头的配置串',
                    isDense: true,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _importConfig,
                    child: const Text('导入'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  网络代理                                                            */
/* ------------------------------------------------------------------ */

class ProxyPage extends StatelessWidget {
  const ProxyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final c = settings.config;

    return Scaffold(
      appBar: AppBar(title: const Text('网络代理')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('仅对应用内的模型请求生效，不影响系统其它应用。填主机名或 IP，端口单独填。'),
          SettingCard(
            title: 'HTTP 代理',
            children: [
              SwitchRow(
                title: '启用代理',
                desc: '通过 HTTP 代理转发请求',
                value: c.proxyEnabled,
                onChanged: (v) => settings.update((cfg) => cfg.proxyEnabled = v),
              ),
              const SettingDivider(),
              TextRow(
                keyName: 'proxy_host',
                title: '主机',
                initial: c.proxyHost,
                hint: '127.0.0.1',
                enabled: c.proxyEnabled,
                onChanged: (v) => settings.update((cfg) => cfg.proxyHost = v.trim()),
              ),
              const SettingDivider(),
              TextRow(
                keyName: 'proxy_port',
                title: '端口',
                initial: c.proxyPort,
                hint: '7890',
                enabled: c.proxyEnabled,
                onChanged: (v) => settings.update((cfg) => cfg.proxyPort = v.trim()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  诊断                                                                */
/* ------------------------------------------------------------------ */

class DebugPage extends StatelessWidget {
  const DebugPage({super.key});

  String _report(SettingsController settings, SessionController sessions) {
    final p = settings.activeProfile;
    final key = settings.activeKey;
    final masked = key.isEmpty
        ? '（未填写）'
        : '${key.substring(0, key.length > 6 ? 6 : key.length)}••••${key.length > 10 ? key.substring(key.length - 4) : ''}';
    final buffer = StringBuffer()
      ..writeln('yu.ai ${AppVersion.versionName} (${AppVersion.versionCode})')
      ..writeln('档案：${p.displayName} (${p.id})')
      ..writeln('协议：${p.protocol.label}')
      ..writeln('地址：${p.baseUrl.isEmpty ? '（未填写）' : p.baseUrl}')
      ..writeln('模型：${p.model.isEmpty ? '（未填写）' : p.model}')
      ..writeln('密钥：$masked')
      ..writeln('思考程度：${settings.config.thinkingLevel}')
      ..writeln('上下文：${settings.config.contextOn ? '开' : '关'} / ${settings.config.contextStrategy} / ${settings.config.maxHistoryRounds} 轮')
      ..writeln('兼容模式：${settings.config.compatibilityMode ? '开' : '关'}')
      ..writeln('代理：${settings.config.proxyEnabled ? '${settings.config.proxyHost}:${settings.config.proxyPort}' : '关'}')
      ..writeln('会话：${sessions.sessions.length} 个，收藏 ${sessions.favorites.length} 条，记忆 ${sessions.memories.length} 条');
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final sessions = context.watch<SessionController>();
    final report = _report(settings, sessions);

    return Scaffold(
      appBar: AppBar(
        title: const Text('诊断'),
        actions: [
          IconButton(
            tooltip: '复制',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: report));
              if (context.mounted) await SystemToast.show(context, '已复制诊断信息');
            },
            icon: const Icon(Icons.copy_all_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: context.tg.searchField,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              report,
              style: const TextStyle(fontSize: 12.5, height: 1.6, fontFamily: 'monospace'),
            ),
          ),
          const SizedBox(height: 16),
          const HintText('密钥只显示前后几位，完整值不会出现在这里。'),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  关于                                                                */
/* ------------------------------------------------------------------ */

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool _checking = false;

  Future<void> _checkUpdate() async {
    if (_checking) return;
    setState(() => _checking = true);
    await UpdateHelper.checkManually(context);
    if (mounted) setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const SizedBox(height: 18),
          Center(
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [p.accent, p.accent.withValues(alpha: 0.7)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(Icons.auto_awesome, color: Colors.white, size: 34),
                ),
                const SizedBox(height: 12),
                Text(
                  'yu.ai',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: p.primaryText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '版本 ${AppVersion.versionName}（${AppVersion.versionCode}）',
                  style: TextStyle(fontSize: 12.5, color: p.secondaryText),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          SettingCard(
            children: [
              NavRow(
                icon: Icons.system_update_alt,
                title: '检查更新',
                desc: '从更新地址拉取最新版本信息',
                trailing: _checking ? '检查中…' : null,
                onTap: _checkUpdate,
              ),
            ],
          ),
          SettingCard(
            title: '说明',
            children: const [
              Padding(
                padding: EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Text(
                  'yu.ai 是一个本地优先的 AI 陪伴客户端：会话、收藏与记忆都保存在本机应用私有目录，没有云端账号，也不会把聊天内容上传到除你自己配置的模型服务之外的任何地方。',
                  style: TextStyle(fontSize: 13, height: 1.55),
                ),
              ),
            ],
          ),
          SettingCard(
            title: '开源组件',
            children: const [
              Padding(
                padding: EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Text(
                  'Flutter · provider · hive · dio · shared_preferences · url_launcher · intl',
                  style: TextStyle(fontSize: 13, height: 1.55),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  回复与发送                                                          */
/* ------------------------------------------------------------------ */

class ReplySendPage extends StatelessWidget {
  const ReplySendPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final cfg = settings.config;

    return Scaffold(
      appBar: AppBar(title: const Text('回复与发送')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('这里的开关直接影响发出去的内容：人设、附加提示词、括号样式、过滤和连发节奏都在这一页调。'),
          SettingCard(
            title: '人设注入',
            children: [
              SwitchRow(
                title: '注入人设设定',
                desc: '关闭后请求里不带角色的 system 设定，只聊纯模型',
                value: cfg.injectPersona,
                onChanged: (v) => settings.update((c) => c.injectPersona = v),
              ),
              const SettingDivider(),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TextRow(
                  keyName: 'extra_system',
                  title: '附加系统提示词',
                  hint: '会拼在人设后一起作为 system 发出，例如「回答控制在三句内」',
                  initial: cfg.extraSystem,
                  maxLines: 4,
                  onChanged: (v) => settings.update((c) => c.extraSystem = v),
                ),
              ),
            ],
          ),
          SettingCard(
            title: '正文样式',
            children: [
              SwitchRow(
                title: '括号内容灰色化',
                desc: '把 （动作）(旁白)【场景】 这类括号内容压成次要灰，读起来更像正文',
                value: cfg.bracketDim,
                onChanged: (v) => settings.update((c) => c.bracketDim = v),
              ),
            ],
          ),
          SettingCard(
            title: '内容过滤',
            children: [
              SwitchRow(
                title: '发送前过滤',
                desc: '命中词表的部分替换成等长「＊」再发出，本地记录仍是原文',
                value: cfg.contentFilter,
                onChanged: (v) => settings.update((c) => c.contentFilter = v),
              ),
              const SettingDivider(),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TextRow(
                  keyName: 'filter_words',
                  title: '过滤词表',
                  hint: '多个词用逗号或换行隔开',
                  initial: cfg.filterWords,
                  maxLines: 3,
                  enabled: cfg.contentFilter,
                  onChanged: (v) => settings.update((c) => c.filterWords = v),
                ),
              ),
            ],
          ),
          SettingCard(
            title: '连发',
            children: [
              SwitchRow(
                title: '多行自动分割',
                desc: '输入框里按行拆成多条依次发出，模拟真人连发',
                value: cfg.autoSplit,
                onChanged: (v) => settings.update((c) => c.autoSplit = v),
              ),
              const SettingDivider(),
              SliderRow(
                title: '分条间隔',
                desc: '每两条之间的等待毫秒数，0 表示不等待',
                value: cfg.multiDelayMs,
                min: 0,
                max: 3000,
                unit: ' ms',
                onChanged: (v) => settings.update((c) => c.multiDelayMs = v),
              ),
              const SettingDivider(),
              SliderRow(
                title: '单次最多发送',
                desc: '一次最多发几条，超出的部分直接省略',
                value: cfg.maxPerSend,
                min: 1,
                max: 20,
                unit: ' 条',
                onChanged: (v) => settings.update((c) => c.maxPerSend = v),
              ),
            ],
          ),
          SettingCard(
            title: '聊天小功能',
            children: [
              SwitchRow(
                title: '双击气泡复制',
                desc: '双击任意一条消息，直接复制它的文字',
                value: cfg.doubleTapCopy,
                onChanged: (v) => settings.update((c) => c.doubleTapCopy = v),
              ),
              const SettingDivider(),
              SwitchRow(
                title: '回复完成时震动',
                desc: '模型回答结束后轻震一下，切到后台再回来也不怕漏看',
                value: cfg.replyHaptic,
                onChanged: (v) => settings.update((c) => c.replyHaptic = v),
              ),
              const SettingDivider(),
              SwitchRow(
                title: '显示字数',
                desc: '输入框上方显示当前字数（上限 4096）',
                value: cfg.charCount,
                onChanged: (v) => settings.update((c) => c.charCount = v),
              ),
            ],
          ),
          SettingCard(
            title: '记忆注入',
            children: [
              SwitchRow(
                title: '按相关度带入记忆',
                desc: '发消息时用模糊匹配从记忆库里挑出相关的几条，一起发给模型',
                value: cfg.memoryMode == 'fuzzy',
                onChanged: (v) => settings
                    .update((c) => c.memoryMode = v ? 'fuzzy' : 'off'),
              ),
              if (cfg.memoryMode == 'fuzzy') ...[
                const SettingDivider(),
                SliderRow(
                  title: '相关度门槛',
                  desc: '得分达到这个百分比才算相关；调低会带进更多不太相关的记忆',
                  value: cfg.memoryScore,
                  min: 0,
                  max: 100,
                  unit: ' %',
                  onChanged: (v) => settings.update((c) => c.memoryScore = v),
                ),
                const SettingDivider(),
                SliderRow(
                  title: '最多带入',
                  desc: '一次最多带几条记忆',
                  value: cfg.memoryLimit,
                  min: 1,
                  max: 20,
                  unit: ' 条',
                  onChanged: (v) => settings.update((c) => c.memoryLimit = v),
                ),
              ],
              const SettingDivider(),
              SwitchRow(
                title: '提供完整记忆库',
                desc: '不做筛选，每次都把整个记忆库发给模型；记得多、更耗 token',
                value: cfg.memoryMode == 'full',
                onChanged: (v) => settings
                    .update((c) => c.memoryMode = v ? 'full' : 'off'),
              ),
            ],
          ),
          SettingCard(
            title: '上下文',
            children: [
              SwitchRow(
                title: '上下文清洗',
                desc: '组请求前剔掉已撤回、空白与连续重复的消息',
                value: cfg.contextClean,
                onChanged: (v) => settings.update((c) => c.contextClean = v),
              ),
            ],
          ),
          SettingCard(
            title: '自定义请求参数',
            children: [
              TextRow(
                keyName: 'extra_params',
                title: '额外 JSON 参数',
                hint: '例如 {"top_p":0.9,"presence_penalty":0.3}',
                initial: cfg.extraParamsJson,
                maxLines: 4,
                onChanged: (v) => settings.update((c) => c.extraParamsJson = v),
              ),
              if (!settings.extraParamsValid)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  child: Text(
                    '当前内容不是合法的 JSON 对象，发消息时会忽略这些参数。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                  ),
                ),
            ],
          ),
          const HintText('额外参数会原样并进请求体，同名键会覆盖默认值；写坏了不影响发消息，只是不生效。'),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  用量与费用                                                          */
/* ------------------------------------------------------------------ */

class UsagePage extends StatelessWidget {
  const UsagePage({super.key});

  @override
  Widget build(BuildContext context) {
    final usage = context.watch<UsageStore>();
    final t = Theme.of(context);
    final p = TgTheme.of(context);

    Widget stat(String label, String value) => Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Row(
            children: [
              Expanded(
                child: Text(label,
                    style: t.textTheme.bodyLarge?.copyWith(fontSize: 15)),
              ),
              Text(
                value,
                style: t.textTheme.bodyMedium?.copyWith(
                  color: p.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('用量与费用'),
        actions: [
          IconButton(
            tooltip: '清零今日',
            onPressed: () => usage.resetToday(),
            icon: const Icon(Icons.restart_alt),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('兼容网关多半不回 usage 字段，这里按收发字符数粗估 token（2 字符≈1 token），只用来盯花费，不做精确账。'),
          SettingCard(
            title: '今日',
            children: [
              stat('请求次数', '${usage.todayRequests}'),
              const SettingDivider(),
              stat('输入字符', '${usage.todayInChars}'),
              const SettingDivider(),
              stat('输出字符', '${usage.todayOutChars}'),
              const SettingDivider(),
              stat('估算 token', '${usage.todayTokens}'),
              const SettingDivider(),
              stat('估算费用', '¥ ${usage.todayCost.toStringAsFixed(3)}'),
            ],
          ),
          SettingCard(
            title: '累计',
            children: [
              stat('请求次数', '${usage.totalRequests}'),
              const SettingDivider(),
              stat('估算 token', '${usage.totalTokens}'),
              const SettingDivider(),
              stat('估算费用', '¥ ${usage.totalCost.toStringAsFixed(3)}'),
            ],
          ),
          SettingCard(
            title: '计价与提醒',
            children: [
              TextRow(
                keyName: 'price_per_m',
                title: '参考单价（元 / 百万 token）',
                hint: '按你实际用的模型单价填',
                initial: usage.pricePerMillion.toString(),
                onChanged: (v) {
                  final d = double.tryParse(v.trim());
                  if (d != null) usage.setPrice(d);
                },
              ),
              const SettingDivider(),
              TextRow(
                keyName: 'alert_yuan',
                title: '当日提醒线（元）',
                hint: '当日估算费用越过这条线就提示一次',
                initial: usage.alertYuan.toString(),
                onChanged: (v) {
                  final d = double.tryParse(v.trim());
                  if (d != null) usage.setAlert(d);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ------------------------------------------------------------------ */
/*  联网与工具                                                          */
/* ------------------------------------------------------------------ */

class ToolsPage extends StatefulWidget {
  const ToolsPage({super.key});

  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends State<ToolsPage> {
  late final TextEditingController _port;
  late final TextEditingController _tavily;
  late final TextEditingController _gatewayKey;

  @override
  void initState() {
    super.initState();
    final cfg = context.read<SettingsController>().config;
    _port = TextEditingController(text: '${cfg.gatewayPort}');
    _tavily = TextEditingController(text: cfg.tavilyKey);
    _gatewayKey = TextEditingController(text: cfg.gatewayKey);
  }

  @override
  void dispose() {
    _port.dispose();
    _tavily.dispose();
    _gatewayKey.dispose();
    _applyTimer?.cancel();
    super.dispose();
  }

  Timer? _applyTimer;

  /// 端口 / 密钥改完停顿一下再生效，避免每敲一个字符都重启监听。
  void _scheduleApply(String _) {
    _applyTimer?.cancel();
    _applyTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      _applyGateway(context.read<SettingsController>(), context.read<LanGateway>());
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final cfg = settings.config;
    final gateway = context.watch<LanGateway>();

    return Scaffold(
      appBar: AppBar(title: const Text('联网与工具')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const HintText('联网搜索在聊天页点地球图标开关；MCP 服务器在「扩展 → MCP」里添加；局域网网关可以让同一 Wi-Fi 下的电脑直接用这台手机的模型。'),
          SettingCard(
            title: '联网搜索（Tavily）',
            children: [
              TextRow(
                keyName: 'tavily_key',
                title: 'Tavily API Key',
                hint: 'tvly- 开头，在 app.tavily.com 免费申请',
                initial: cfg.tavilyKey,
                obscure: true,
                maxLines: 1,
                onChanged: (v) => settings.update((c) => c.tavilyKey = v.trim()),
              ),
            ],
          ),
          SettingCard(
            title: 'MCP 工具',
            children: [
              SwitchRow(
                title: '让模型自动调用工具',
                desc: '发消息时把已添加的 MCP 服务器和插件提供的工具交给模型，模型需要时会自己调用',
                value: cfg.mcpAutoCall,
                onChanged: (v) => settings.update((c) => c.mcpAutoCall = v),
              ),
            ],
          ),
          SettingCard(
            title: '局域网 OpenAI 网关',
            children: [
              SwitchRow(
                title: '开启网关',
                desc: '把当前选中的模型以 OpenAI 兼容接口开放到局域网',
                value: cfg.gatewayOn,
                onChanged: (v) async {
                  settings.update((c) => c.gatewayOn = v);
                  await _applyGateway(settings, gateway);
                },
              ),
              if (cfg.gatewayOn) ...[
                const SettingDivider(),
                TextRow(
                  keyName: 'gateway_port',
                  title: '端口',
                  hint: '1024 ~ 65535，默认 8080',
                  initial: _port.text,
                  maxLines: 1,
                  onChanged: _scheduleApply,
                ),
                const SettingDivider(),
                TextRow(
                  keyName: 'gateway_key',
                  title: '访问密钥',
                  hint: '留空不校验；建议设置，否则同一 Wi-Fi 的人都能用',
                  initial: _gatewayKey.text,
                  obscure: true,
                  maxLines: 1,
                  onChanged: _scheduleApply,
                ),
                const SettingDivider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          gateway.running
                              ? (gateway.baseUrl.isEmpty
                                  ? '运行中。连上 Wi-Fi 后会显示地址'
                                  : '运行中：${gateway.baseUrl}')
                              : (gateway.error.isEmpty ? '未运行' : gateway.error),
                          style: TextStyle(
                            fontSize: 13.5,
                            color: gateway.running ? null : Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      if (gateway.running && gateway.baseUrl.isNotEmpty)
                        IconButton(
                          tooltip: '复制地址',
                          icon: const Icon(Icons.copy_all_outlined, size: 20),
                          onPressed: () async {
                            await Clipboard.setData(
                                ClipboardData(text: gateway.baseUrl));
                            if (!context.mounted) return;
                            await SystemToast.show(context, '接口地址已复制');
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          HintText('在电脑或其它工具里填：接口地址 ${gateway.baseUrl.isEmpty ? 'http://手机IP:端口/v1' : gateway.baseUrl}，API Key 填上面设置的访问密钥。'),
        ],
      ),
    );
  }

  /// 把端口 / 密钥的修改落盘，并让网关按新参数运行。
  Future<void> _applyGateway(
      SettingsController settings, LanGateway gateway) async {
    var port = int.tryParse(_port.text.trim()) ?? 8080;
    if (port < 1024 || port > 65535) {
      port = 8080;
    }
    // 网关开着的时候按新端口 / 密钥重启一次监听。
    final restart = gateway.running;
    if (restart) await gateway.stop();
    settings.update((c) {
      c.gatewayPort = port;
      c.gatewayKey = _gatewayKey.text.trim();
    });
    if (settings.config.gatewayOn) await gateway.start(port: port);
    if (gateway.error.isNotEmpty && mounted) {
      await SystemToast.show(context, gateway.error);
    }
  }
}