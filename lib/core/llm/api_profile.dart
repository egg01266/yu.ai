import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 接口协议：绝大多数国产网关都是 OpenAI 兼容；Anthropic 走 Messages。
enum ApiProtocol {
  openai('openai', 'OpenAI 兼容'),
  anthropic('anthropic', 'Anthropic Messages');

  const ApiProtocol(this.key, this.label);

  final String key;
  final String label;

  static ApiProtocol fromKey(String? key) =>
      values.firstWhere((e) => e.key == key, orElse: () => openai);
}

/// 一条接入配置（档案）。
///
/// [custom] 为 true 表示用户自建，可以改名、删除；内置预置只能改地址与模型。
class ApiProfile {
  final String id;
  final String name;
  final String baseUrl;
  final String model;
  final ApiProtocol protocol;
  final bool custom;

  const ApiProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.model,
    this.protocol = ApiProtocol.openai,
    this.custom = false,
  });

  ApiProfile copyWith({
    String? name,
    String? baseUrl,
    String? model,
    ApiProtocol? protocol,
    bool? custom,
  }) =>
      ApiProfile(
        id: id,
        name: name ?? this.name,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        protocol: protocol ?? this.protocol,
        custom: custom ?? this.custom,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'model': model,
        'protocol': protocol.key,
        'custom': custom,
      };

  static ApiProfile fromJson(Map<String, dynamic> json) => ApiProfile(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        baseUrl: (json['baseUrl'] ?? '').toString(),
        model: (json['model'] ?? '').toString(),
        protocol: ApiProtocol.fromKey(json['protocol']?.toString()),
        custom: json['custom'] == true,
      );

  String get displayName => protocol == ApiProtocol.anthropic
      ? '$name · Messages'
      : name;

  String get hostLabel {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.host.isEmpty) return baseUrl;
    return uri.host;
  }

  /// 聊天补全端点。
  String get chatUrl {
    var u = baseUrl.trim();
    if (u.isEmpty) return '';
    if (protocol == ApiProtocol.anthropic) {
      if (u.endsWith('/messages')) return u;
      if (!u.endsWith('/')) u = '$u/';
      return u.contains('/v1/') || u.endsWith('/v1/') ? '${u}messages' : '${u}v1/messages';
    }
    if (u.endsWith('/chat/completions')) return u;
    if (!u.endsWith('/')) u = '$u/';
    if (u.contains('/v1/') || u.endsWith('/v1/')) return '${u}chat/completions';
    return '${u}v1/chat/completions';
  }
}

/// 内置接入点。其余服务商走「自定义」即可——国产模型基本都有 OpenAI 兼容端点。
const builtinProfiles = <ApiProfile>[
  ApiProfile(
    id: 'kimi',
    name: 'Kimi（Moonshot）',
    baseUrl: 'https://api.moonshot.cn/v1',
    model: 'kimi-k3',
  ),
  ApiProfile(
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    model: 'deepseek-chat',
  ),
  ApiProfile(
    id: 'openai',
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
  ),
  ApiProfile(
    id: 'anthropic',
    name: 'Anthropic',
    baseUrl: 'https://api.anthropic.com',
    model: 'claude-sonnet-4-5',
    protocol: ApiProtocol.anthropic,
  ),
  ApiProfile(
    id: 'gemini',
    name: 'Google Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    model: 'gemini-2.5-flash',
  ),
  ApiProfile(
    id: 'custom',
    name: '自定义',
    baseUrl: '',
    model: '',
    custom: true,
  ),
];

/// Kimi K3 系列的 reasoning_effort 是 low / high / max，档位与通用模型不同。
bool isKimiK3Family(String baseUrl, String model) {
  final m = model.toLowerCase();
  if (!m.startsWith('kimi-k3')) return false;
  final u = baseUrl.toLowerCase();
  return u.contains('moonshot.cn') || u.contains('moonshot.ai') || u.contains('kimi.com');
}

/// 把界面上的思考档位映射成端点真正接受的 reasoning_effort。
/// 返回 null 表示不显式传（交给服务端默认值）。
String? effortFor({
  required String baseUrl,
  required String model,
  required String level,
}) {
  if (level == 'auto' || level.isEmpty) return null;
  if (isKimiK3Family(baseUrl, model)) {
    return switch (level) {
      'low' => 'low',
      'medium' || 'high' => 'high',
      _ => null,
    };
  }
  return switch (level) {
    'low' => 'low',
    'medium' => 'medium',
    'high' => 'high',
    _ => null,
  };
}

/// 档案仓库：内置预置的覆盖值 + 用户自建档案 + 每个档案各自的 Key。
class ProfileStore {
  ProfileStore._();
  static final ProfileStore instance = ProfileStore._();

  static const _kOverrides = 'profile_overrides';
  static const _kCustom = 'custom_profiles';
  static const _kProtocol = 'active_profile_id';

  final List<ApiProfile> _all = [];
  final Map<String, String> _keys = {};
  String _activeId = 'custom';

  List<ApiProfile> get all => List.unmodifiable(_all);
  String get activeId => _activeId;

  ApiProfile get active =>
      byId(_activeId) ?? (_all.isNotEmpty ? _all.first : builtinProfiles.last);

  ApiProfile? byId(String id) {
    for (final p in _all) {
      if (p.id == id) return p;
    }
    return null;
  }

  bool isBuiltin(String id) => builtinProfiles.any((p) => p.id == id && p.id != 'custom');

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _all
      ..clear()
      ..addAll(builtinProfiles.map((b) => _applyOverride(prefs, b)));
    // 自定义档案：内置里的 custom 占位若被用户存过，就用存下的值。
    final customRaw = prefs.getString(_kCustom);
    if (customRaw != null && customRaw.isNotEmpty) {
      try {
        final list = jsonDecode(customRaw);
        if (list is List) {
          for (final item in list.whereType<Map>()) {
            final p = ApiProfile.fromJson(Map<String, dynamic>.from(item));
            if (p.id.isEmpty) continue;
            final idx = _all.indexWhere((e) => e.id == p.id);
            if (idx >= 0) {
              _all[idx] = p.copyWith(custom: true);
            } else {
              _all.add(p.copyWith(custom: true));
            }
          }
        }
      } catch (_) {
        // 坏数据直接忽略，不阻断启动。
      }
    }
    _activeId = prefs.getString(_kProtocol) ?? 'custom';
    if (byId(_activeId) == null) _activeId = _all.last.id;
    _keys.clear();
    for (final p in _all) {
      final v = prefs.getString('profile.${p.id}.key');
      if (v != null) _keys[p.id] = v;
    }
  }

  ApiProfile _applyOverride(SharedPreferences prefs, ApiProfile base) {
    final raw = prefs.getString(_kOverrides);
    if (raw == null || raw.isEmpty) return base;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return base;
      final item = map[base.id];
      if (item is! Map) return base;
      return base.copyWith(
        baseUrl: (item['baseUrl'] ?? base.baseUrl).toString(),
        model: (item['model'] ?? base.model).toString(),
        protocol: item.containsKey('protocol')
            ? ApiProtocol.fromKey(item['protocol']?.toString())
            : base.protocol,
      );
    } catch (_) {
      return base;
    }
  }

  Future<void> setActive(String id) async {
    _activeId = id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kProtocol, id);
  }

  Future<void> save(ApiProfile profile) async {
    final idx = _all.indexWhere((e) => e.id == profile.id);
    if (idx >= 0) {
      _all[idx] = profile;
    } else {
      _all.add(profile);
    }
    final prefs = await SharedPreferences.getInstance();
    if (profile.custom) {
      await _writeCustom(prefs, _all.where((e) => e.custom).toList());
    } else {
      await _writeOverride(prefs, profile);
    }
  }

  Future<void> _writeOverride(SharedPreferences prefs, ApiProfile profile) async {
    Map<String, dynamic> map = {};
    final raw = prefs.getString(_kOverrides);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) map = Map<String, dynamic>.from(decoded);
      } catch (_) {
        map = {};
      }
    }
    map[profile.id] = {
      'baseUrl': profile.baseUrl,
      'model': profile.model,
      'protocol': profile.protocol.key,
    };
    await prefs.setString(_kOverrides, jsonEncode(map));
  }

  Future<void> _writeCustom(SharedPreferences prefs, List<ApiProfile> list) =>
      prefs.setString(_kCustom, jsonEncode([for (final p in list) p.toJson()]));

  /// 新建自建档案。
  Future<ApiProfile> create({
    String name = '新档案',
    String baseUrl = '',
    String model = '',
    ApiProtocol protocol = ApiProtocol.openai,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final p = ApiProfile(
      id: 'c$now',
      name: _uniqueName(name),
      baseUrl: baseUrl,
      model: model,
      protocol: protocol,
      custom: true,
    );
    _all.add(p);
    final prefs = await SharedPreferences.getInstance();
    await _writeCustom(prefs, _all.where((e) => e.custom).toList());
    return p;
  }

  String _uniqueName(String base) {
    final taken = _all.map((e) => e.name).toSet();
    if (!taken.contains(base)) return base;
    var i = 2;
    while (taken.contains('$base $i')) {
      i++;
    }
    return '$base $i';
  }

  Future<void> remove(String id) async {
    final target = byId(id);
    if (target == null || !target.custom) return;
    _all.removeWhere((e) => e.id == id);
    final prefs = await SharedPreferences.getInstance();
    await _writeCustom(prefs, _all.where((e) => e.custom).toList());
    await prefs.remove('profile.$id.key');
    _keys.remove(id);
    if (_activeId == id) {
      await setActive(_all.isEmpty ? 'custom' : _all.last.id);
    }
  }

  String keyOf(String id) => _keys[id] ?? '';

  Future<void> setKey(String id, String value) async {
    final trimmed = value.trim();
    _keys[id] = trimmed;
    final prefs = await SharedPreferences.getInstance();
    if (trimmed.isEmpty) {
      await prefs.remove('profile.$id.key');
    } else {
      await prefs.setString('profile.$id.key', trimmed);
    }
  }

  bool hasKey(String id) => (keyOf(id)).isNotEmpty;

  /// 导出（不含 Key）。
  String exportJson() =>
      jsonEncode([for (final p in _all.where((e) => e.custom)) p.toJson()]);

  /// 导入自建档案；同 id 覆盖，新 id 追加。
  Future<int> importJson(String raw) async {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return 0;
    var count = 0;
    for (final item in decoded.whereType<Map>()) {
      final p = ApiProfile.fromJson(Map<String, dynamic>.from(item));
      if (p.id.isEmpty || !p.custom) continue;
      final idx = _all.indexWhere((e) => e.id == p.id);
      if (idx >= 0) {
        _all[idx] = p;
      } else {
        _all.add(p);
      }
      count++;
    }
    final prefs = await SharedPreferences.getInstance();
    await _writeCustom(prefs, _all.where((e) => e.custom).toList());
    return count;
  }
}
