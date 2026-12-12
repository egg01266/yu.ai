import 'dart:convert';
import 'dart:io';

import 'plugin_host.dart';

/// 插件声明的一个候选角色（`prompt.variants[]` 里的一项）。
class PromptVariant {
  final String id;
  final String label;
  final String preview;
  final bool selected;

  const PromptVariant({
    required this.id,
    required this.label,
    required this.preview,
    required this.selected,
  });
}

/// 一个插件声明的「系统提示词片段」。
///
/// 内核不再内置人设。角色/语气/扮演规则这类东西全部由插件通过 `prompt`
/// 段声明，内核只负责把它们按顺序拼进 system prompt，不关心内容是什么。
///
/// 插件在 `plugin.json` 里这样声明：
///
/// ```json
/// {
///   "prompt": {
///     "label": "猫娘助手",
///     "content": "你是一只叫小咪的猫娘……",
///     "order": 10
///   }
/// }
/// ```
///
/// 也支持声明多组，供用户在设置里选（`variants`）：
///
/// ```json
/// { "prompt": { "variants": [ { "id": "cat", "label": "猫娘", "content": "…" } ] } }
/// ```
class PluginPrompt {
  final String pluginId;
  final String pluginName;
  final String label;
  final String content;
  final int order;
  final InstalledPlugin plugin;

  const PluginPrompt({
    required this.pluginId,
    required this.pluginName,
    required this.label,
    required this.content,
    required this.order,
    required this.plugin,
  });
}

/// 收集已启用、已授权的插件声明的系统提示词片段。
///
/// 只有同时满足下面几条的插件才会贡献提示词：
/// 1. `enabled == true`
/// 2. 运行时可用
/// 3. 用户显式授权了 `prompt:inject` 权限
/// 4. 用户在插件设置里没有把这一条关掉（存于 KV 的 `__prompt_on`）
class PluginPromptRegistry {
  final List<PluginPrompt> _prompts = [];
  final Map<String, List<PromptVariant>> _variants = {};

  List<PluginPrompt> get prompts => List.unmodifiable(_prompts);

  /// 插件 id → 它声明的可选角色列表（供设置页显示下拉框）。
  Map<String, List<PromptVariant>> get variants => Map.unmodifiable(_variants);

  bool get isEmpty => _prompts.isEmpty;

  /// 某个插件的当前选中变体 id，没选过就返回空串。
  String selectedOf(String pluginId) {
    for (final v in _variants[pluginId] ?? const <PromptVariant>[]) {
      if (v.selected) return v.id;
    }
    return '';
  }

  /// 需要用户显式授权的权限名。
  static const promptPermission = 'prompt:inject';

  /// 重新扫描所有插件。
  ///
  /// [isOn] 允许宿主注入一个「这一条现在是否启用」的判定，
  /// 内核不关心它怎么来的（一般读插件 KV）。
  Future<List<String>> refresh(
    List<InstalledPlugin> plugins, {
    Future<bool> Function(PluginPrompt prompt)? isOn,
    Future<String> Function(String pluginId)? selectedVariant,
  }) async {
    final warnings = <String>[];
    _prompts.clear();
    _variants.clear();
    for (final plugin in plugins) {
      if (!plugin.enabled || !plugin.runnable) continue;
      if (!plugin.granted.contains(promptPermission)) continue;
      final declared = await _loadDeclaredPrompts(plugin, warnings, selectedVariant);
      for (final p in declared) {
        if (isOn != null && !await isOn(p)) continue;
        _prompts.add(p);
      }
    }
    // order 小的排前面；同 order 按插件名稳定排序，避免每次启动顺序抖动。
    _prompts.sort((a, b) {
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.pluginName.compareTo(b.pluginName);
    });
    return warnings;
  }

  /// 拼出最终的 system prompt。
  ///
  /// 各段之间用空行隔开；全部为空时返回空串，调用方决定是否给个兜底。
  String compose() {
    final parts = <String>[];
    for (final p in _prompts) {
      final text = p.content.trim();
      if (text.isEmpty) continue;
      parts.add(text);
    }
    return parts.join('\n\n');
  }

  Future<List<PluginPrompt>> _loadDeclaredPrompts(
    InstalledPlugin plugin,
    List<String> warnings,
    Future<String> Function(String pluginId)? selectedVariant,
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

    final raw = json['prompt'];
    if (raw is! Map) return const [];
    final prompt = Map<String, dynamic>.from(raw);

    // 存 KV 里的选中项（variants 模式下用户选了哪一个）。
    final selectedId = selectedVariant != null
        ? await selectedVariant(plugin.id)
        : await _readSelectedVariant(plugin);

    final out = <PluginPrompt>[];

    // 单段形式
    final single = (prompt['content'] ?? '').toString().trim();
    if (single.isNotEmpty) {
      out.add(
        PluginPrompt(
          pluginId: plugin.id,
          pluginName: plugin.name,
          label: (prompt['label'] ?? plugin.name).toString(),
          content: single,
          order: _asInt(prompt['order'], 100),
          plugin: plugin,
        ),
      );
      return out;
    }

    // 多选一形式：全部登记成变体（供 UI 选），只把被选中的那条注入。
    final variants = prompt['variants'];
    if (variants is! List) return out;

    final parsed = <PromptVariant>[];
    for (final item in variants) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      final content = (item['content'] ?? '').toString().trim();
      parsed.add(
        PromptVariant(
          id: id,
          label: (item['label'] ?? id).toString(),
          preview: content.length > 60 ? '${content.substring(0, 60)}…' : content,
          selected: id == selectedId,
        ),
      );
      // 选中的那条如果是空的（例如「不注入」），就什么都不加。
      if (id != selectedId || content.isEmpty) continue;
      out.add(
        PluginPrompt(
          pluginId: plugin.id,
          pluginName: plugin.name,
          label: (item['label'] ?? id).toString(),
          content: content,
          order: _asInt(item['order'] ?? prompt['order'], 100),
          plugin: plugin,
        ),
      );
    }
    if (parsed.isNotEmpty) _variants[plugin.id] = parsed;
    return out;
  }

  Future<String> _readSelectedVariant(InstalledPlugin plugin) async {
    try {
      final file = File('${plugin.dir}/selection.json');
      if (!await file.exists()) return '';
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return '';
      return (data['prompt'] ?? '').toString();
    } catch (_) {
      return '';
    }
  }

  static int _asInt(Object? v, int fallback) {
    if (v is num) return v.toInt();
    return int.tryParse((v ?? '').toString()) ?? fallback;
  }
}
