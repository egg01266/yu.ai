import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'plugin_host.dart';

/// 扩展在 plugin.json 里声明的设置项。宿主负责把它渲染成原生页面，
/// 值写进按扩展 id 隔离的 KV，扩展侧通过 storage/secret API 读取。
class PluginField {
  final String key;
  final String type; // text / secret / switch / number / select
  final String label;
  final String hint;
  final dynamic defaultValue;
  final List<PluginOption> options;

  const PluginField({
    required this.key,
    required this.type,
    required this.label,
    this.hint = '',
    this.defaultValue,
    this.options = const [],
  });

  bool get isSecret => type == 'secret';
}

class PluginOption {
  final String value;
  final String label;
  const PluginOption(this.value, this.label);
}

class PluginAction {
  final String id;
  final String label;
  final String hint;
  const PluginAction({required this.id, required this.label, this.hint = ''});
}

class PluginManifest {
  final List<PluginField> fields;
  final List<PluginAction> actions;

  const PluginManifest({this.fields = const [], this.actions = const []});

  bool get hasSettings => fields.isNotEmpty;
  bool get hasActions => actions.isNotEmpty;

  static Future<PluginManifest> load(InstalledPlugin plugin) async {
    final file = File('${plugin.dir}/plugin.json');
    if (!await file.exists()) return const PluginManifest();
    Map<String, dynamic> json;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return const PluginManifest();
      json = Map<String, dynamic>.from(data);
    } catch (_) {
      return const PluginManifest();
    }

    final fields = <PluginField>[];
    final rawFields = json['settings'];
    if (rawFields is List) {
      for (final item in rawFields) {
        if (item is! Map) continue;
        final key = (item['key'] ?? '').toString();
        if (key.isEmpty) continue;
        final options = <PluginOption>[];
        final rawOptions = item['options'];
        if (rawOptions is List) {
          for (final option in rawOptions) {
            if (option is Map) {
              options.add(PluginOption('${option['value']}', '${option['label'] ?? option['value']}'));
            } else {
              options.add(PluginOption('$option', '$option'));
            }
          }
        }
        fields.add(
          PluginField(
            key: key,
            type: (item['type'] ?? 'text').toString(),
            label: (item['label'] ?? item['title'] ?? item['name'] ?? key).toString(),
            hint: (item['hint'] ?? item['description'] ?? '').toString(),
            defaultValue: item['default'],
            options: options,
          ),
        );
      }
    }

    final actions = <PluginAction>[];
    final rawActions = json['actions'];
    if (rawActions is List) {
      for (final item in rawActions) {
        if (item is! Map) continue;
        final id = (item['id'] ?? item['entry'] ?? '').toString();
        if (id.isEmpty) continue;
        actions.add(
          PluginAction(
            id: id,
            label: (item['label'] ?? item['name'] ?? item['title'] ?? id).toString(),
            hint: (item['hint'] ?? item['description'] ?? '').toString(),
          ),
        );
      }
    }

    return PluginManifest(fields: fields, actions: actions);
  }
}

/// 扩展 KV：设置页写入、扩展读取，两侧共用同一套键，避免两套数据对不上。
class PluginKv {
  // 必须和 Vault 用同一套 AndroidOptions：否则 EncryptedSharedPreferences 与
  // 默认实现各写各的，设置页写进去的密钥，预取/读取时读不到。
  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static String valueKey(String pluginId, String key) => 'plugin_kv_${pluginId}_$key';
  static String secretKey(String pluginId, String key) => 'plugin_secret_${pluginId}_$key';

  /// 按裸键名读一个非密钥 KV（给内核自己用，比如记「选了哪个人设」）。
  ///
  /// 和设置页共用同一个存储键，所以插件侧用 `luaness.storage.get`
  /// 也能读到内核写进去的值。
  static Future<dynamic> readValue(String pluginId, String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(valueKey(pluginId, key));
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  static Future<void> writeValue(String pluginId, String key, dynamic value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(valueKey(pluginId, key), jsonEncode(value));
  }

  static Future<dynamic> read(String pluginId, PluginField field) async {
    if (field.isSecret) {
      return await _secure.read(key: secretKey(pluginId, field.key)) ?? field.defaultValue;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(valueKey(pluginId, field.key));
    if (raw == null) return field.defaultValue;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  static Future<void> write(String pluginId, PluginField field, dynamic value) async {
    if (field.isSecret) {
      final text = value == null ? '' : '$value';
      if (text.isEmpty) {
        await _secure.delete(key: secretKey(pluginId, field.key));
      } else {
        await _secure.write(key: secretKey(pluginId, field.key), value: text);
      }
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(valueKey(pluginId, field.key), jsonEncode(value));
  }

  /// 一次性读出某插件的全部 KV（工具调用前预取用）。
  static Future<Map<String, dynamic>> readAllRaw(String pluginId) async {
    final prefs = await SharedPreferences.getInstance();
    final prefix = valueKey(pluginId, '');
    final out = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(prefix)) continue;
      final raw = prefs.getString(key);
      if (raw == null) continue;
      final short = key.substring(prefix.length);
      try {
        out[short] = jsonDecode(raw);
      } catch (_) {
        out[short] = raw;
      }
    }
    return out;
  }

  /// 给执行层用的通用读写。
  static Future<dynamic> readRaw(String pluginId, String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(valueKey(pluginId, key));
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  static Future<void> writeRaw(String pluginId, String key, dynamic value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(valueKey(pluginId, key), jsonEncode(value));
  }

  static Future<String?> readSecret(String pluginId, String key) =>
      _secure.read(key: secretKey(pluginId, key));

  static Future<void> writeSecret(String pluginId, String key, String value) async {
    if (value.isEmpty) {
      await _secure.delete(key: secretKey(pluginId, key));
      return;
    }
    await _secure.write(key: secretKey(pluginId, key), value: value);
  }
}
