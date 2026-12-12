import 'dart:convert';
import 'dart:io';

import 'plugin_host.dart';

/// 一个可被模型调用的工具。
///
/// 工具由插件提供：插件在自己目录的 `plugin.json` 里声明 `tools`，
/// 每个工具带 name / description / parameters(JSON Schema)，，
/// 运行时的 main.js 里用 `luaness.tools = { 名字: 函数 }` 实现。
class PluginTool {
  final String pluginId;
  final String pluginName;
  final String name;
  final String description;
  final Map<String, dynamic> parameters;
  final InstalledPlugin plugin;

  const PluginTool({
    required this.pluginId,
    required this.pluginName,
    required this.name,
    required this.description,
    required this.parameters,
    required this.plugin,
  });

  /// 转成 OpenAI 兼容的 `tools[]` 条目。
  Map<String, dynamic> toOpenAiTool() => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': parameters,
        },
      };
}

/// 收集已启用、已授权的插件声明的工具。
class PluginToolRegistry {
  /// 工具名 → 定义。
  final Map<String, PluginTool> _tools = {};

  Map<String, PluginTool> get tools => Map.unmodifiable(_tools);
  bool get isEmpty => _tools.isEmpty;
  bool get isNotEmpty => _tools.isNotEmpty;

  /// 重新扫描所有插件。
  ///
  /// 只有同时满足下面三条的插件才会贡献工具：
  /// 1. `enabled == true`（用户开了开关）
  /// 2. 运行时可用（现在只有 JavaScript）
  /// 3. 用户显式授权了 `tool:invoke` 权限
  ///
  /// 重名工具以先注册的为准，后来者忽略并在返回的 warnings 里说明，
  /// 避免一个插件悄悄顶掉另一个插件的工具。
  Future<List<String>> refresh(List<InstalledPlugin> plugins) async {
    final warnings = <String>[];
    _tools.clear();
    for (final plugin in plugins) {
      if (!plugin.enabled || !plugin.runnable) continue;
      if (!plugin.granted.contains(toolPermission)) continue;
      final declared = await _loadDeclaredTools(plugin, warnings);
      for (final tool in declared) {
        if (_tools.containsKey(tool.name)) {
          warnings.add('工具名冲突：${plugin.name} 的 ${tool.name} 已被占用，已跳过');
          continue;
        }
        _tools[tool.name] = tool;
      }
    }
    return warnings;
  }

  /// 模型要调用某个工具时查表。
  PluginTool? lookup(String name) => _tools[name];

  List<Map<String, dynamic>> toOpenAiTools() =>
      [for (final t in _tools.values) t.toOpenAiTool()];

  static const toolPermission = 'tool:invoke';

  Future<List<PluginTool>> _loadDeclaredTools(
    InstalledPlugin plugin,
    List<String> warnings,
  ) async {
    final file = File('${plugin.dir}/plugin.json');
    if (!await file.exists()) return const [];
    Map<String, dynamic> json;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return const [];
      json = Map<String, dynamic>.from(data);
    } catch (e) {
      warnings.add('${plugin.name} 的 plugin.json 解析失败：$e');
      return const [];
    }
    final raw = json['tools'];
    if (raw is! List) return const [];
    final out = <PluginTool>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final name = (item['name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      // OpenAI 对函数名有约束：^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$
      if (!RegExp(r'^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$').hasMatch(name)) {
        warnings.add('${plugin.name} 的工具名 "$name" 不合法（只能用字母数字下划线短横）');
        continue;
      }
      final params = item['parameters'];
      out.add(
        PluginTool(
          pluginId: plugin.id,
          pluginName: plugin.name,
          name: name,
          description: (item['description'] ?? '').toString(),
          parameters: params is Map
              ? Map<String, dynamic>.from(params)
              : <String, dynamic>{'type': 'object', 'properties': <String, dynamic>{}},
          plugin: plugin,
        ),
      );
    }
    return out;
  }
}
