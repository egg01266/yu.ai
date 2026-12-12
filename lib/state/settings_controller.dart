import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/llm/api_profile.dart';
import '../core/llm/chat_api.dart';
import '../models/app_config.dart';

/// 设置 / 配置状态，持久化到 SharedPreferences。
class SettingsController extends ChangeNotifier {
  AppConfig _config = AppConfig();
  AppConfig get config => _config;

  final ProfileStore profiles = ProfileStore.instance;

  static const _kThinking = 'thinking_level';
  static const _kShowReasoning = 'show_reasoning';
  static const _kCompat = 'compatibility_mode';
  static const _kCompatTop = 'compatibility_convert_top_system';
  static const _kDisableTimeout = 'disable_timeout';
  static const _kEnableThinking = 'enable_thinking';
  static const _kContextOn = 'context_on';
  static const _kMaxRounds = 'max_history_rounds';
  static const _kStrategy = 'context_strategy';
  static const _kSummaryScope = 'summary_scope';
  static const _kProxyEnabled = 'proxy_enabled';
  static const _kProxyHost = 'proxy_host';
  static const _kProxyPort = 'proxy_port';
  static const _kPrivacy = 'privacy_mode';
  static const _kFontScale = 'font_scale';
  static const _kInjectPersona = 'inject_persona';
  static const _kExtraSystem = 'extra_system';
  static const _kBracketDim = 'bracket_dim';
  static const _kContentFilter = 'content_filter';
  static const _kFilterWords = 'content_filter_words';
  static const _kAutoSplit = 'auto_split';
  static const _kMultiDelay = 'multi_delay_ms';
  static const _kMaxPerSend = 'max_per_send';
  static const _kContextClean = 'context_clean';
  static const _kExtraParams = 'extra_params_json';
  static const _kDoubleTapCopy = 'double_tap_copy';
  static const _kReplyHaptic = 'reply_haptic';
  static const _kCharCount = 'char_count';
  static const _kMemoryMode = 'memory_mode';
  static const _kMemoryScore = 'memory_score';
  static const _kMemoryLimit = 'memory_limit';
  static const _kMcpAutoCall = 'mcp_auto_call';
  static const _kTavilyKey = 'tavily_key';
  static const _kGatewayOn = 'gateway_on';
  static const _kGatewayPort = 'gateway_port';
  static const _kGatewayKey = 'gateway_key';

  /// 旧版本字段，仅用于迁移到档案体系。
  static const _kLegacyUrl = 'custom_url';
  static const _kLegacyKey = 'api_key';
  static const _kLegacyModel = 'model_name';

  ApiProfile get activeProfile => profiles.active;
  String get activeKey => profiles.keyOf(activeProfile.id);

  /// 界面上展示的模型名（模型为空时退回档案名）。
  String get primaryLabel {
    final model = activeProfile.model.trim();
    return model.isEmpty ? activeProfile.displayName : model;
  }

  bool get isConfigured =>
      activeProfile.chatUrl.isNotEmpty &&
      activeProfile.model.trim().isNotEmpty &&
      activeKey.isNotEmpty;

  Future<void> load() async {
    await profiles.load();
    final p = await SharedPreferences.getInstance();
    _config = AppConfig(
      thinkingLevel: p.getString(_kThinking) ?? 'auto',
      showReasoning: p.getBool(_kShowReasoning) ?? true,
      compatibilityMode: p.getBool(_kCompat) ?? false,
      convertTopSystem: p.getBool(_kCompatTop) ?? false,
      disableTimeout: p.getBool(_kDisableTimeout) ?? false,
      enableThinking: p.getBool(_kEnableThinking) ?? false,
      contextOn: p.getBool(_kContextOn) ?? true,
      maxHistoryRounds: p.getInt(_kMaxRounds) ?? 20,
      contextStrategy: p.getString(_kStrategy) ?? 'full',
      summaryScope: p.getString(_kSummaryScope) ?? 'all',
      proxyEnabled: p.getBool(_kProxyEnabled) ?? false,
      proxyHost: p.getString(_kProxyHost) ?? '',
      proxyPort: p.getString(_kProxyPort) ?? '',
      privacyMode: p.getBool(_kPrivacy) ?? false,
      fontScale: p.getDouble(_kFontScale) ?? 1.0,
      injectPersona: p.getBool(_kInjectPersona) ?? true,
      extraSystem: p.getString(_kExtraSystem) ?? '',
      bracketDim: p.getBool(_kBracketDim) ?? false,
      contentFilter: p.getBool(_kContentFilter) ?? false,
      filterWords: p.getString(_kFilterWords) ?? '',
      autoSplit: p.getBool(_kAutoSplit) ?? false,
      multiDelayMs: p.getInt(_kMultiDelay) ?? 700,
      maxPerSend: p.getInt(_kMaxPerSend) ?? 5,
      contextClean: p.getBool(_kContextClean) ?? true,
      extraParamsJson: p.getString(_kExtraParams) ?? '',
      doubleTapCopy: p.getBool(_kDoubleTapCopy) ?? true,
      replyHaptic: p.getBool(_kReplyHaptic) ?? false,
      charCount: p.getBool(_kCharCount) ?? false,
      memoryMode: p.getString(_kMemoryMode) ?? 'off',
      memoryScore: p.getInt(_kMemoryScore) ?? 35,
      memoryLimit: p.getInt(_kMemoryLimit) ?? 5,
      mcpAutoCall: p.getBool(_kMcpAutoCall) ?? true,
      tavilyKey: p.getString(_kTavilyKey) ?? '',
      gatewayOn: p.getBool(_kGatewayOn) ?? false,
      gatewayPort: p.getInt(_kGatewayPort) ?? 8080,
      gatewayKey: p.getString(_kGatewayKey) ?? '',
    );
    await _migrateLegacy(p);
    notifyListeners();
  }

  /// 把 1.1 及更早版本写在 `custom_url / api_key / model_name` 里的接入信息
  /// 搬到「自定义」档案，用户升级后无需重填。
  Future<void> _migrateLegacy(SharedPreferences p) async {
    final url = p.getString(_kLegacyUrl) ?? '';
    final key = p.getString(_kLegacyKey) ?? '';
    final model = p.getString(_kLegacyModel) ?? '';
    if (url.isEmpty && key.isEmpty && model.isEmpty) return;

    final custom = profiles.byId('custom');
    if (custom == null) return;
    if (custom.baseUrl.isEmpty && custom.model.isEmpty && url.isNotEmpty) {
      await profiles.save(
        custom.copyWith(
          baseUrl: url,
          model: model.isEmpty ? custom.model : model,
          protocol: ApiProtocol.openai,
        ),
      );
    }
    if (profiles.keyOf('custom').isEmpty && key.isNotEmpty) {
      await profiles.setKey('custom', key);
    }
    if (profiles.activeId != 'custom') await profiles.setActive('custom');
  }

  Future<void> update(void Function(AppConfig) mutate) async {
    mutate(_config);
    await _save();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kThinking, _config.thinkingLevel);
    await p.setBool(_kShowReasoning, _config.showReasoning);
    await p.setBool(_kCompat, _config.compatibilityMode);
    await p.setBool(_kCompatTop, _config.convertTopSystem);
    await p.setBool(_kDisableTimeout, _config.disableTimeout);
    await p.setBool(_kEnableThinking, _config.enableThinking);
    await p.setBool(_kContextOn, _config.contextOn);
    await p.setInt(_kMaxRounds, _config.maxHistoryRounds);
    await p.setString(_kStrategy, _config.contextStrategy);
    await p.setString(_kSummaryScope, _config.summaryScope);
    await p.setBool(_kProxyEnabled, _config.proxyEnabled);
    await p.setString(_kProxyHost, _config.proxyHost);
    await p.setString(_kProxyPort, _config.proxyPort);
    await p.setBool(_kPrivacy, _config.privacyMode);
    await p.setDouble(_kFontScale, _config.fontScale);
    await p.setBool(_kInjectPersona, _config.injectPersona);
    await p.setString(_kExtraSystem, _config.extraSystem);
    await p.setBool(_kBracketDim, _config.bracketDim);
    await p.setBool(_kContentFilter, _config.contentFilter);
    await p.setString(_kFilterWords, _config.filterWords);
    await p.setBool(_kAutoSplit, _config.autoSplit);
    await p.setInt(_kMultiDelay, _config.multiDelayMs);
    await p.setInt(_kMaxPerSend, _config.maxPerSend);
    await p.setBool(_kContextClean, _config.contextClean);
    await p.setString(_kExtraParams, _config.extraParamsJson);
    await p.setBool(_kDoubleTapCopy, _config.doubleTapCopy);
    await p.setBool(_kReplyHaptic, _config.replyHaptic);
    await p.setBool(_kCharCount, _config.charCount);
    await p.setString(_kMemoryMode, _config.memoryMode);
    await p.setInt(_kMemoryScore, _config.memoryScore);
    await p.setInt(_kMemoryLimit, _config.memoryLimit);
    await p.setBool(_kMcpAutoCall, _config.mcpAutoCall);
    await p.setString(_kTavilyKey, _config.tavilyKey);
    await p.setBool(_kGatewayOn, _config.gatewayOn);
    await p.setInt(_kGatewayPort, _config.gatewayPort);
    await p.setString(_kGatewayKey, _config.gatewayKey);
    notifyListeners();
  }

  // ---- 档案 ----

  Future<void> setActiveProfile(String id) async {
    await profiles.setActive(id);
    notifyListeners();
  }

  Future<void> saveProfile(ApiProfile profile) async {
    await profiles.save(profile);
    notifyListeners();
  }

  Future<void> setProfileKey(String id, String key) async {
    await profiles.setKey(id, key);
    notifyListeners();
  }

  Future<ApiProfile> createProfile({String name = '新档案'}) async {
    final p = await profiles.create(name: name);
    await profiles.setActive(p.id);
    notifyListeners();
    return p;
  }

  Future<void> deleteProfile(String id) async {
    await profiles.remove(id);
    notifyListeners();
  }

  LlmRequest toRequest() => LlmRequest(
        profile: activeProfile,
        apiKey: activeKey,
        thinkingLevel: _config.thinkingLevel,
        disableTimeout: _config.disableTimeout,
        enableThinking: _config.enableThinking,
        proxyEnabled: _config.proxyEnabled,
        proxyHost: _config.proxyHost,
        proxyPort: _config.proxyPort,
        extra: extraParams,
      );

  /// 把「额外请求参数」里的 JSON 解析成 Map；写坏了就当没填，不影响发消息。
  Map<String, dynamic> get extraParams {
    final raw = _config.extraParamsJson.trim();
    if (raw.isEmpty) return const {};
    try {
      final obj = jsonDecode(raw);
      if (obj is Map) return Map<String, dynamic>.from(obj);
    } catch (_) {
      // 留给设置页提示，这里静默忽略。
    }
    return const {};
  }

  /// 额外参数是不是合法 JSON（设置页用来提示）。
  bool get extraParamsValid {
    final raw = _config.extraParamsJson.trim();
    if (raw.isEmpty) return true;
    try {
      return jsonDecode(raw) is Map;
    } catch (_) {
      return false;
    }
  }

  ChatApi buildApi() => ChatApi(toRequest());

  /// 测试连接：发一条 ping，成功返回模型回显。
  Future<String> testConnection() async {
    final api = buildApi();
    final reply = await api.complete(const [
      {'role': 'user', 'content': 'ping'},
    ]);
    final text = reply.trim();
    return text.isEmpty ? '连接成功' : text;
  }

  // ---- 配置串导出 / 导入（不含 Key）----

  static const configPrefix = 'yuai://cfg/';

  String exportConfigString() {
    final obj = {
      'version': 1,
      'kind': 'config',
      'settings': _config.toMap(),
      'profiles': [
        for (final p in profiles.all.where((e) => e.custom)) p.toJson(),
      ],
    };
    return '$configPrefix${base64Url.encode(utf8.encode(jsonEncode(obj)))}';
  }

  /// 返回导入结果描述；格式不对时抛 [FormatException]。
  Future<String> importConfigString(String raw) async {
    final text = raw.trim();
    if (!text.startsWith(configPrefix)) {
      throw const FormatException('不是 yu.ai 配置串');
    }
    final decoded = utf8.decode(base64Url.decode(text.substring(configPrefix.length)));
    final obj = jsonDecode(decoded);
    if (obj is! Map) throw const FormatException('配置串内容不合法');
    final settings = obj['settings'];
    if (settings is Map) {
      _config.applyMap(Map<String, dynamic>.from(settings));
      await _save();
    }
    var imported = 0;
    final list = obj['profiles'];
    if (list is List) {
      imported = await profiles.importJson(jsonEncode(list));
    }
    notifyListeners();
    return '配置已导入（$imported 个档案）';
  }
}
