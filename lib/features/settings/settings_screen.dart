import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_version.dart';
import '../../state/settings_controller.dart';
import '../../state/usage_store.dart';
import '../memory/memory_screen.dart';
import 'settings_pages.dart';
import 'settings_widgets.dart';

/// 设置首页：分组卡片 + 二级页。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final profile = settings.activeProfile;
    final config = settings.config;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SettingCard(
            title: '模型与对话',
            children: [
              NavRow(
                icon: Icons.cloud_outlined,
                title: '服务与模型',
                desc: profile.displayName,
                trailing: settings.isConfigured ? '已配置' : '未配置',
                onTap: () => _push(context, const AdvancedPage()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.psychology_outlined,
                title: '对话与思考',
                desc: '思考程度、上下文策略、兼容模式',
                trailing: '${config.maxHistoryRounds} 轮',
                onTap: () => _push(context, const ThinkingPage()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.tune,
                title: '回复与发送',
                desc: '人设注入、括号灰化、过滤、连发、附加参数',
                onTap: () => _push(context, const ReplySendPage()),
              ),
            ],
          ),
          SettingCard(
            title: '本机数据',
            children: [
              NavRow(
                icon: Icons.bookmarks_outlined,
                title: '收藏与记忆',
                desc: '查看收藏的片段与记忆条目',
                onTap: () => _push(context, const MemoryScreen()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.import_export,
                title: '数据与备份',
                desc: '配置串导出 / 导入、聊天记录导出',
                onTap: () => _push(context, const DataPage()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.data_usage,
                title: '用量与费用',
                desc: '请求次数、字符量、估算花费与提醒线',
                trailing: '今日 ¥ ${context.watch<UsageStore>().todayCost.toStringAsFixed(2)}',
                onTap: () => _push(context, const UsagePage()),
              ),
            ],
          ),
          SettingCard(
            title: '外观与网络',
            children: [
              NavRow(
                icon: Icons.palette_outlined,
                title: '外观',
                desc: '深浅色、聊天气泡字号',
                onTap: () => _push(context, const AppearancePage()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.wifi_tethering,
                title: '网络代理',
                desc: '为请求设置 HTTP 代理',
                trailing: config.proxyEnabled ? '已开启' : '关闭',
                onTap: () => _push(context, const ProxyPage()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.travel_explore_rounded,
                title: '联网与工具',
                desc: 'Tavily 联网搜索、MCP 工具调用、局域网网关',
                trailing: config.gatewayOn ? '网关运行中' : null,
                onTap: () => _push(context, const ToolsPage()),
              ),
              const SettingDivider(),
              NavRow(
                icon: Icons.bug_report_outlined,
                title: '诊断',
                desc: '环境与配置快照，便于排查问题',
                onTap: () => _push(context, const DebugPage()),
              ),
            ],
          ),
          SettingCard(
            title: '关于',
            children: [
              NavRow(
                icon: Icons.info_outline,
                title: '关于 yu.ai',
                desc: '版本、更新与开源组件',
                trailing: AppVersion.versionName,
                onTap: () => _push(context, const AboutPage()),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Center(
            child: Text(
              'yu.ai ${AppVersion.versionName} · 本地存储',
              style: TextStyle(
                fontSize: 11.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
