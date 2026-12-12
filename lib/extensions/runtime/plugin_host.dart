import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'permissions.dart';

/// 网络层统一把底层异常翻译成"人能看懂的一句话"，避免 UI 里出现一堆 SocketException 栈。
String describeNetworkError(Object error, String sourceName) {
  final text = error.toString();
  if (error is TimeoutException) return '连接失败：$sourceName 超时，源可能不可达';
  if (error is SocketException) {
    if (text.contains('Failed host lookup')) return '连接失败：$sourceName 域名解析不了';
    return '连接失败：$sourceName 无法建立连接';
  }
  if (error is HandshakeException) return '连接失败：$sourceName TLS 握手失败（证书或协议不匹配）';
  if (error is http.ClientException) return '连接失败：$sourceName ${error.message}';
  if (error is FormatException) return '连接失败：$sourceName 返回内容不是合法页面';
  if (error is FileSystemException) return '本地读写失败：$sourceName';
  return '连接失败：$sourceName ${text.replaceAll(RegExp(r'\s+'), ' ')}';
}

/// L-02 / L-03：源地址配置化，初始只注入一个内网源，代码里没有兜底地址。
class PluginSource {
  final String name;
  final String url;
  final bool builtin;
  final bool disabled;

  const PluginSource({
    required this.name,
    required this.url,
    this.builtin = false,
    this.disabled = false,
  });

  PluginSource copyWith({bool? disabled}) => PluginSource(
        name: name,
        url: url,
        builtin: builtin,
        disabled: disabled ?? this.disabled,
      );

  Map<String, dynamic> toJson() =>
      {'name': name, 'url': url, 'builtin': builtin, 'disabled': disabled};

  factory PluginSource.fromJson(Map<String, dynamic> json) => PluginSource(
        name: (json['name'] ?? '').toString(),
        url: (json['url'] ?? '').toString(),
        builtin: json['builtin'] == true,
        disabled: json['disabled'] == true,
      );
}

class PluginSourceStore {
  static const devSourceUrl = 'http://192.168.1.110:9090';
  static const _prefsKey = 'plugin_sources';

  Future<List<PluginSource>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      final defaults = [
        const PluginSource(name: 'dev-internal', url: devSourceUrl, builtin: true),
      ];
      await save(defaults);
      return defaults;
    }
    try {
      final data = jsonDecode(raw);
      if (data is! List) return [];
      return data
          .whereType<Map>()
          .map((e) => PluginSource.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<PluginSource> sources) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(sources.map((s) => s.toJson()).toList()));
  }

  Future<String> add(String name, String url) async {
    final normalized = url.trim().replaceAll(RegExp(r'/$'), '');
    if (normalized.isEmpty) return '源地址不能为空';
    final current = await load();
    if (current.any((s) => s.url.replaceAll(RegExp(r'/$'), '') == normalized)) {
      return '该源已存在';
    }
    await save([
      ...current,
      PluginSource(name: name.trim().isEmpty ? normalized : name.trim(), url: normalized),
    ]);
    return '';
  }

  Future<bool> remove(String name) async {
    final current = await load();
    final target = current.where((s) => s.name == name).toList();
    if (target.isEmpty) return false;
    if (target.first.builtin) return false;
    current.removeWhere((s) => s.name == name);
    await save(current);
    return true;
  }

  Future<void> setDisabled(String name, bool disabled) async {
    final current = await load();
    await save(current.map((s) => s.name == name ? s.copyWith(disabled: disabled) : s).toList());
  }
}

/// 扩展执行引擎。
/// 主线是 `javascript`（`.tar.xz` + `main.js`，跑在 QuickJS 里）。
/// `aiyu` 是兼容引擎：直接安装爱语格式的 `.zip` 模块（`manifest.json` + `js_entry`），
/// 由同一个 QuickJS 运行时加载，并注入 `AiyuNative` 兼容层。
/// Lua 与 Python 已从主线移除；Java（`.jar`）只占枚举位。
enum PluginEngine { javascript, aiyu, java, lua }

extension PluginEngineSupport on PluginEngine {
  /// JavaScript 与爱语兼容模块共用同一个 QuickJS 运行时。
  bool get hasRuntime =>
      this == PluginEngine.javascript || this == PluginEngine.aiyu;

  String get label => switch (this) {
        PluginEngine.javascript => 'JavaScript',
        PluginEngine.aiyu => '爱语兼容',
        PluginEngine.java => 'Java（未支持）',
        PluginEngine.lua => 'Lua（已移除）',
      };
}

PluginEngine engineFromFileName(String fileName) {
  final lower = fileName.toLowerCase();
  // 包格式是 tar.xz；早期的 .jsz 记录仍算 JavaScript，但安装闸门不再放行。
  if (lower.endsWith('.tar.xz') || lower.endsWith('.jsz')) {
    return PluginEngine.javascript;
  }
  // 爱语模块是 zip：包根有 manifest.json，入口由 js_entry/entry 指定。
  if (lower.endsWith('.zip')) return PluginEngine.aiyu;
  if (lower.endsWith('.jar')) return PluginEngine.java;
  // 其余（.lppk/.lpkg/.pyz 及未知后缀）曾由 Lua 承担，现已移除。
  return PluginEngine.lua;
}

PluginEngine engineFromName(String name) => PluginEngine.values.firstWhere(
      (e) => e.name == name,
      orElse: () => PluginEngine.lua,
    );

/// 从 manifest 推断引擎。爱语模块没有 `engine: aiyu`，只能靠特征认：
/// 有 `js_entry`，或者 `engine` 写的是 quickjs / hybrid，都按爱语兼容处理。
String _engineOfManifest(Map<dynamic, dynamic> m) {
  final raw = (m['engine'] ?? '').toString().toLowerCase();
  if (raw == 'aiyu') return PluginEngine.aiyu.name;
  if (m.containsKey('js_entry') || raw == 'quickjs' || raw == 'hybrid') {
    return PluginEngine.aiyu.name;
  }
  return engineFromName(raw.isEmpty ? 'javascript' : raw).name;
}

String engineLabel(String name) => engineFromName(name).label;

/// 因为部分插件源只是普通 HTTP 文件浏览页（无 index.json），
/// 名称/版本只能从链接文本与文件名里推断。
class PluginEntry {
  final String name;
  final String version;
  final String url;
  final String fileName;
  final bool isDirectory;
  final String sourceName;

  const PluginEntry({
    required this.name,
    required this.version,
    required this.url,
    required this.fileName,
    required this.isDirectory,
    required this.sourceName,
  });

  String get displayVersion => version.isEmpty ? '未标注版本' : version;

  /// 引擎由文件后缀决定：`.tar.xz` → JavaScript；其余后缀一律视为不受支持。
  PluginEngine get engine => engineFromFileName(fileName);
  bool get supported => engine.hasRuntime;
}

/// 解析 nginx / Apache 风格的 autoindex 页面，也兼容手写的 <a> 列表。
class DirectoryListingParser {
  static final _anchor = RegExp(
    r'''<a\s+[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>''',
    caseSensitive: false,
    dotAll: true,
  );
  static final _tags = RegExp(r'<[^>]+>');
  static final _version = RegExp(r'[-_ ]?v?([0-9]+(?:\.[0-9]+)+)');

  static List<PluginEntry> parse(
    String html, {
    required String baseUrl,
    required String sourceName,
  }) {
    final out = <PluginEntry>[];
    for (final match in _anchor.allMatches(html)) {
      final rawHref = match.group(1) ?? '';
      final rawText = (match.group(2) ?? '').replaceAll(_tags, '');
      if (rawHref.isEmpty) continue;
      if (rawHref.startsWith('?') ||
          rawHref.startsWith('#') ||
          rawHref.startsWith('http://') ||
          rawHref.startsWith('https://') ||
          rawHref.startsWith('mailto:') ||
          rawHref.startsWith('javascript:') ||
          rawHref == '../' ||
          rawHref == './') {
        continue;
      }
      final decodedPath = _safeDecode(rawHref);
      final segments = decodedPath.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty || decodedPath.contains('..')) continue;
      final isDir = rawHref.endsWith('/');
      final fileName = segments.last;
      if (!_looksLikeCandidate(fileName, isDir)) continue;

      final title = _safeDecode(rawText.trim().replaceAll(RegExp(r'[ \t\n\r]+'), ' '));
      final url = _resolve(baseUrl, rawHref);
      final parsed = _splitNameVersion(fileName, title);
      out.add(
        PluginEntry(
          name: parsed.$1,
          version: parsed.$2,
          url: url,
          fileName: fileName,
          isDirectory: isDir,
          sourceName: sourceName,
        ),
      );
    }
    return out;
  }

  /// 解码 URL 里的百分号编码，容错处理。
  ///
  /// 中文文件名在目录页里可能以三种形态出现：
  ///   1. 标准百分号编码（%E6%90%9C%E7%B4%A2.tar.xz）—— 解一次即可
  ///   2. 已经被服务器解码过的原始中文（搜索.tar.xz）—— decodeComponent 不报错，原样返回
  ///   3. 非法/残缺编码（%E6%90）—— decodeComponent 会抛异常
  ///
  /// 第 3 种以前会让整个目录解析直接崩掉（一个坏链接毁掉整个商店列表），
  /// 所以这里统一 catch 住，解不开就按原文用。
  static String _safeDecode(String s) {
    if (s.isEmpty) return s;
    if (!s.contains('%')) return s;
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  static bool _looksLikeCandidate(String fileName, bool isDir) {
    if (isDir) return !fileName.startsWith('.') && fileName != 'icons';
    final lower = fileName.toLowerCase();
    // Lua 的 .lppk/.lpkg/.zip 已不再支持，目录页里不再把它们列为候选；
    // 这样商店列表里不会出现「点进去才发现装不了」的条目。
    return lower.endsWith('.tar.xz');
  }

  static (String, String) _splitNameVersion(String fileName, String title) {
    var stem = fileName.replaceAll(
      RegExp(r'\.(tar\.xz)$', caseSensitive: false),
      '',
    );
    final versionMatch = _version.firstMatch(stem);
    var version = '';
    if (versionMatch != null) {
      version = versionMatch.group(1) ?? '';
      stem = stem.replaceRange(versionMatch.start, versionMatch.end, '');
    }
    var name = stem.replaceAll(RegExp(r'[-_ ]+$'), '').replaceAll(RegExp(r'[-_]+'), ' ');
    if (name.trim().isEmpty) name = title.trim();
    if (name.trim().isEmpty) name = fileName;
    return (name.trim(), version);
  }

  /// 把目录页里的相对链接拼成绝对 URL。
  ///
  /// 中文文件名必须重新做百分号编码，否则 `Uri.parse` 之后发出去的
  /// 请求行里带原始 UTF-8 字节，很多静态服务器会直接 400。
  /// 注意不能整体 encodeFull——那会把已经编码的 %XX 再编一遍变成 %25XX。
  static String _resolve(String baseUrl, String href) {
    final safePath = _encodePathPreservingEscapes(href);
    if (safePath.startsWith('/')) {
      final uri = Uri.parse(baseUrl);
      return '${uri.scheme}://${uri.authority}$safePath';
    }
    final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return '$base$safePath';
  }

  /// 逐字符编码，但放过已经是 %XX 形式的三元组和 URL 里的保留字符。
  static String _encodePathPreservingEscapes(String path) {
    final buf = StringBuffer();
    var i = 0;
    while (i < path.length) {
      final c = path[i];
      // 已经是 %XX，原样保留
      if (c == '%' &&
          i + 2 < path.length &&
          _isHex(path[i + 1]) &&
          _isHex(path[i + 2])) {
        buf.write(path.substring(i, i + 3));
        i += 3;
        continue;
      }
      // ASCII 里的路径安全字符原样保留
      if (c.codeUnitAt(0) < 0x80) {
        if (_pathSafeChar.hasMatch(c)) {
          buf.write(c);
        } else {
          buf.write(Uri.encodeComponent(c));
        }
        i++;
        continue;
      }
      // 非 ASCII（中文等）：按 UTF-8 编码
      buf.write(Uri.encodeComponent(c));
      i++;
    }
    return buf.toString();
  }

  static bool _isHex(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x46) || (u >= 0x61 && u <= 0x66);
  }

  /// URL 路径里不需要转义的 ASCII 字符。
  static final _pathSafeChar = RegExp(r"[A-Za-z0-9\-._~!$&()*+,;=:@/]");
}

class PluginRepositoryClient {
  final http.Client _client = http.Client();

  Future<List<PluginEntry>> fetchListing(PluginSource source) async {
    final base = source.url.endsWith('/') ? source.url : '${source.url}/';
    http.Response resp;
    try {
      resp = await _client
          .get(Uri.parse(base))
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      throw Exception(describeNetworkError(e, source.name));
    }
    if (resp.statusCode >= 400) {
      throw Exception('连接失败：${source.name} 返回 HTTP ${resp.statusCode}');
    }
    return DirectoryListingParser.parse(
      resp.body,
      baseUrl: base,
      sourceName: source.name,
    );
  }

  Future<List<int>> fetchBytes(String url) async {
    try {
      final resp = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 45));
      if (resp.statusCode >= 400) throw Exception('下载失败：HTTP ${resp.statusCode}');
      return resp.bodyBytes;
    } catch (e) {
      if (e is Exception && e.toString().contains('下载失败')) rethrow;
      throw Exception(describeNetworkError(e, url));
    }
  }

  /// 有的源会放同名 .sha256 边车文件；没有就返回 null（由上层决定是否允许未签名安装）。
  Future<String?> fetchSidecarSha256(String url) async {
    for (final candidate in ['$url.sha256', '${url}sum']) {
      try {
        final resp = await _client.get(Uri.parse(candidate)).timeout(const Duration(seconds: 12));
        if (resp.statusCode == 200) {
          final token = resp.body.trim().split(RegExp(r'\s+')).first;
          if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(token)) return token.toLowerCase();
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  void close() => _client.close();
}

class InstalledPlugin {
  final String id;
  final String name;
  final String version;
  final String dir;
  final bool enabled;
  final List<String> granted;
  final bool signatureVerified;

  /// 'javascript' / 'java' / 'lua'，决定由哪个运行时接管。
  /// 只有 'javascript' 有真实运行时；'lua' 与历史残留的 'python' 记录一律视为不可用
  /// （保留记录与已装文件，用户可以自己在插件页卸载）。
  final String engine;

  const InstalledPlugin({
    required this.id,
    required this.name,
    required this.version,
    required this.dir,
    this.enabled = false,
    this.granted = const [],
    this.signatureVerified = false,
    this.engine = 'javascript',
  });

  /// 本地是否有能执行这个扩展的运行时。
  bool get runnable => engineFromName(engine).hasRuntime;

  /// 给 UI 用一句话说明为什么不能跑。
  String get unavailableReason => switch (engineFromName(engine)) {
        PluginEngine.javascript => '',
        PluginEngine.aiyu => '',
        PluginEngine.java => 'Java 引擎尚未接入',
        PluginEngine.lua => 'Lua 运行时已移除，该扩展无法再运行，请卸载后换用 .tar.xz 扩展',
      };

  InstalledPlugin copyWith({bool? enabled, List<String>? granted}) => InstalledPlugin(
        id: id,
        name: name,
        version: version,
        dir: dir,
        enabled: enabled ?? this.enabled,
        granted: granted ?? this.granted,
        signatureVerified: signatureVerified,
        engine: engine,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'dir': dir,
        'enabled': enabled,
        'granted': granted,
        'signatureVerified': signatureVerified,
        'engine': engine,
      };

  factory InstalledPlugin.fromJson(Map<String, dynamic> json) => InstalledPlugin(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        version: (json['version'] ?? '').toString(),
        dir: (json['dir'] ?? '').toString(),
        enabled: json['enabled'] == true,
        granted: (json['granted'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        signatureVerified: json['signatureVerified'] == true,
        // 旧记录没有 engine 字段时，默认不是 javascript —— 那批都是 Lua 装的。
        engine: (json['engine'] ?? 'lua').toString(),
      );
}

class PluginInstaller {
  static const _prefsKey = 'plugins_installed';

  final PluginRepositoryClient repo;
  PluginInstaller(this.repo);

  Future<Directory> _pluginsRoot() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/plugins');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<List<InstalledPlugin>> installed() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return _rebuildFromDisk(prefs);
    try {
      final data = jsonDecode(raw);
      if (data is! List) return _rebuildFromDisk(prefs);
      final list = data
          .whereType<Map>()
          .map((e) => InstalledPlugin.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      // 记录和磁盘上的目录可能对不上（历史版本安装失败过，或者被外部清掉）。
      // 磁盘上有目录却没记录时，按目录里的 manifest.json 重建，避免插件「凭空消失」。
      if (list.isEmpty) {
        final rebuilt = await _rebuildFromDisk(prefs);
        if (rebuilt.isNotEmpty) return rebuilt;
      }
      return list;
    } catch (_) {
      return _rebuildFromDisk(prefs);
    }
  }

  /// 记录丢了但插件目录还在时，按目录里的 manifest.json 重建列表。
  ///
  /// 这是自愈路径：只补登记，不改动插件内容。重建出来的插件一律按
  /// 「未启用、零授权」处理——不替用户做安全决定。
  Future<List<InstalledPlugin>> _rebuildFromDisk(SharedPreferences prefs) async {
    try {
      final root = await _pluginsRoot();
      if (!await root.exists()) return [];
      final rebuilt = <InstalledPlugin>[];
      await for (final pluginDir in root.list()) {
        if (pluginDir is! Directory) continue;
        await for (final versionDir in pluginDir.list()) {
          if (versionDir is! Directory) continue;
          final manifestFile = File('${versionDir.path}/manifest.json');
          if (!await manifestFile.exists()) continue;
          try {
            final m = jsonDecode(await manifestFile.readAsString());
            if (m is! Map) continue;
            rebuilt.add(
              InstalledPlugin(
                id: (m['id'] ?? pluginDir.path.split(Platform.pathSeparator).last).toString(),
                name: (m['name'] ?? '').toString(),
                version: (m['version'] ?? '').toString(),
                dir: versionDir.path,
                enabled: false,
                signatureVerified: m['verified'] == true,
                engine: _engineOfManifest(m),
              ),
            );
          } catch (_) {
            // 单个目录坏了不影响其它插件。
          }
        }
      }
      if (rebuilt.isNotEmpty) {
        await prefs.setString(
          _prefsKey,
          jsonEncode(rebuilt.map((p) => p.toJson()).toList()),
        );
      }
      return rebuilt;
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<InstalledPlugin> plugins) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(plugins.map((p) => p.toJson()).toList()));
  }

  String sha256Of(List<int> bytes) => sha256.convert(bytes).toString();

  /// 从插件源安装：下载 → 有边车 sha256 就校验 → 解包（防路径穿越）→ 记元数据（默认未启用）。
  Future<InstalledPlugin> install(
    PluginEntry entry, {
    required bool trustUnverified,
  }) async {
    _requireRuntime(entry.fileName);
    final bytes = await repo.fetchBytes(entry.url);
    final expected = await repo.fetchSidecarSha256(entry.url);
    final actual = sha256Of(Uint8List.fromList(bytes));
    if (expected != null && expected != actual) {
      throw Exception('哈希校验失败：期望 $expected，实际 $actual');
    }
    if (expected == null && !trustUnverified) {
      throw Exception('该包没有 sha256 边车文件，需要显式信任后才能安装');
    }
    return _unpack(
      bytes,
      name: entry.name,
      version: entry.version,
      source: entry.sourceName,
      sha: actual,
      verified: expected != null,
      engine: entry.engine.name,
    );
  }

  /// 从本地文件安装：没有源、也没有边车，所以必须 trustUnverified=true，
  /// 哈希由客户端自己算并记进托管清单，便于事后核对。
  Future<InstalledPlugin> installLocal(
    String path, {
    required bool trustUnverified,
  }) async {
    if (!trustUnverified) {
      throw Exception('本地包没有来源校验，需要显式信任后才能安装');
    }
    final file = File(path);
    if (!await file.exists()) throw Exception('文件不存在：$path');
    var fileName = file.path.split(Platform.pathSeparator).last;
    final bytes = await file.readAsBytes();

    // Android 的 SAF 会把超长文件名截断（persona-1.0.0.tar.xz → "persona-1"），
    // 按后缀判定就会误判格式。所以先看默认判定，过不了再按内容探测：
    // 后缀不认识、但里面是个带 plugin.json 的 tar.xz，就按包里的 id/version
    // 重建一个规整的文件名再走闸门。
    //
    // 注意顺序：闸门必须在探测之后，否则不认识的后缀会被直接拒掉，
    // 探测永远跑不到。
    if (engineFromFileName(fileName) != PluginEngine.javascript) {
      final probe = probePluginPackage(bytes);
      if (probe != null) fileName = '${probe.$1}-${probe.$2}.tar.xz';
    }
    _requireRuntime(fileName);

    final parsed = _parseNameVersion(fileName);
    final engine = engineFromFileName(fileName);
    if (engine == PluginEngine.aiyu) {
      return _unpackAiyuModule(
        bytes,
        fallbackName: parsed.$1,
        fallbackVersion: parsed.$2,
      );
    }
    return _unpack(
      bytes,
      name: parsed.$1,
      version: parsed.$2,
      source: 'local',
      sha: sha256Of(Uint8List.fromList(bytes)),
      verified: false,
      engine: engine.name,
    );
  }

  /// 看看这堆字节是不是一个插件包（tar.xz 里有 plugin.json）。
  /// 是的话返回 (id, version)，供调用方拼一个合法文件名。
  static (String, String)? probePluginPackage(List<int> bytes) {
    try {
      final archive = decodeTarXz(bytes);
      for (final f in archive) {
        if (!f.isFile || f.isSymbolicLink) continue;
        final name = _normalizeEntryPath(f.name);
        if (name == null || name != 'plugin.json') continue;
        final data = jsonDecode(utf8.decode(f.content as List<int>));
        if (data is! Map) continue;
        final id = (data['id'] ?? data['name'] ?? 'plugin').toString();
        final version = (data['version'] ?? '0.0.0').toString();
        return (id, version);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// xz 解压 + tar 解析，统一抛出人能看懂的原因。
  static Archive decodeTarXz(List<int> bytes) {
    List<int> tarBytes;
    try {
      tarBytes = XZDecoder().decodeBytes(bytes);
    } catch (e) {
      throw Exception('不是合法的 tar.xz：xz 解压失败（$e）');
    }
    try {
      return TarDecoder().decodeBytes(tarBytes);
    } catch (e) {
      throw Exception('不是合法的 tar 容器：$e');
    }
  }

  /// 把 tar 条目名规范成相对包根的路径：去掉 `./`、反斜杠，拒绝绝对路径与 `..`。
  /// 不合法的条目返回 null，由调用方决定报错。
  static String? _normalizeEntryPath(String raw) {
    var name = raw.replaceAll('\\', '/');
    while (name.startsWith('./')) {
      name = name.substring(2);
    }
    while (name.startsWith('/')) {
      name = name.substring(1);
    }
    if (name.isEmpty) return null;
    final segments = name.split('/');
    for (final s in segments) {
      if (s == '..' || s.contains('\u0000')) return null;
    }
    return segments.where((s) => s.isNotEmpty).join('/');
  }

  /// 解包上限，挡住压缩炸弹：条目数、单文件、总解压体积。
  static const int _maxEntries = 4096;
  static const int _maxEntryBytes = 16 * 1024 * 1024;
  static const int _maxTotalBytes = 64 * 1024 * 1024;

  /// 安装前的引擎闸门：放行 `.tar.xz`（本家）与 `.zip`（爱语模块），其余给出具体原因。
  /// 放在下载之前，避免为注定装不上的包白花流量。
  static void _requireRuntime(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.tar.xz')) return;
    if (lower.endsWith('.zip')) return;
    if (lower.endsWith('.jsz')) {
      throw Exception('扩展包格式已改为 tar.xz：请把 .jsz 重新打包成 <名称>-<版本>.tar.xz');
    }
    if (lower.endsWith('.pyz')) {
      throw Exception('Python 扩展已移除，不再支持 .pyz：请改用 JavaScript（.tar.xz）');
    }
    if (lower.endsWith('.jar')) {
      throw Exception('暂不支持 .jar 扩展：Java 引擎尚未接入，目前只有 JavaScript');
    }
    if (lower.endsWith('.lppk') ||
        lower.endsWith('.lpkg') ||
        lower.endsWith('.tar.gz')) {
      throw Exception('Lua 运行时已移除，不再支持 .lppk / .lpkg / .tar.gz：请改用 JavaScript（.tar.xz）');
    }
    throw Exception('无法识别的扩展格式：$fileName（支持 .tar.xz，或爱语模块 .zip）');
  }

  /// 从文件名推断名称与版本，规则与目录页解析保持一致。
  (String, String) _parseNameVersion(String fileName) {
    var stem = fileName.replaceAll(
      RegExp(r'\.(tar\.xz)$', caseSensitive: false),
      '',
    );
    final versionMatch = RegExp(r'[-_ ]?v?([0-9]+(?:\.[0-9]+)+)').firstMatch(stem);
    var version = '';
    if (versionMatch != null) {
      version = versionMatch.group(1) ?? '';
      stem = stem.replaceRange(versionMatch.start, versionMatch.end, '');
    }
    var name = stem.replaceAll(RegExp(r'[-_ ]+$'), '').replaceAll(RegExp(r'[-_]+'), ' ');
    if (name.trim().isEmpty) name = '未命名扩展';
    return (name.trim(), version);
  }

  Future<InstalledPlugin> _unpack(
    List<int> bytes, {
    required String name,
    required String version,
    required String source,
    required String sha,
    required bool verified,
    required String engine,
  }) async {
    // 先把包整个校验完，再动磁盘：坏包不该把磁盘上旧的同名版本删掉。
    final archive = decodeTarXz(bytes);
    final writes = <(String, List<int>)>[];
    final dirs = <String>[];
    var total = 0;

    for (final file in archive) {
      final rawName = file.name.replaceAll('\\', '/');
      if (rawName.isEmpty || rawName == './') continue;
      final path = _normalizeEntryPath(rawName);
      if (path == null) {
        throw Exception('插件包包含非法路径：${file.name}');
      }
      if (file.isSymbolicLink || file.nameOfLinkedFile.isNotEmpty) {
        throw Exception('插件包包含链接文件（symlink / hardlink），已拒绝：${file.name}');
      }
      if (!file.isFile) {
        dirs.add(path);
        continue;
      }
      final data = (file.content as List<int>?) ?? const <int>[];
      if (data.length > _maxEntryBytes) {
        throw Exception('插件包里的单个文件过大（>16 MB）：${file.name}');
      }
      total += data.length;
      if (total > _maxTotalBytes) {
        throw Exception('插件包解压后超过上限（64 MB）');
      }
      writes.add((path, data));
    }

    if (writes.length + dirs.length > _maxEntries) {
      throw Exception('插件包条目过多（上限 $_maxEntries 项）');
    }
    if (!writes.any((w) => w.$1 == 'main.js')) {
      throw Exception('插件包缺少入口 main.js（必须在包根）');
    }

    // 包内 plugin.json 才是权威的 id 与名字。只用文件名推名字的话，
    // 「persona-1.0.0.tar.xz」装出来就叫 persona，中文名「角色」会丢。
    var manifestName = name;
    var manifestId = name;
    for (final (path, data) in writes) {
      if (path != 'plugin.json' && path != 'luaness.plugin.json') continue;
      try {
        final m = jsonDecode(utf8.decode(data));
        if (m is Map) {
          final n = (m['name'] ?? '').toString().trim();
          final i = (m['id'] ?? '').toString().trim();
          if (n.isNotEmpty) manifestName = n;
          if (i.isNotEmpty) manifestId = i;
        }
      } catch (_) {
        // 清单坏了不影响安装，退回文件名推出来的值。
      }
      break;
    }

    final root = await _pluginsRoot();
    final safeId = manifestId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_').toLowerCase();
    final resolvedVersion = version.isEmpty ? 'unversioned' : version;
    final target = Directory('${root.path}/$safeId/$resolvedVersion');
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);

    final canonicalRoot = '${target.path}${Platform.pathSeparator}';
    for (final d in dirs) {
      final outPath = '${target.path}${Platform.pathSeparator}$d';
      if (!File(outPath).absolute.path.startsWith(canonicalRoot)) {
        throw Exception('插件包包含非法路径：$d');
      }
      await Directory(outPath).create(recursive: true);
    }
    for (final (path, data) in writes) {
      final outPath = '${target.path}${Platform.pathSeparator}$path';
      final canonical = File(outPath).absolute.path;
      if (!canonical.startsWith(canonicalRoot)) {
        throw Exception('插件包包含非法路径：$path');
      }
      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(data, flush: true);
    }

    final manifest = {
      'id': safeId,
      'name': manifestName,
      'version': resolvedVersion,
      'sha256': sha,
      'verified': verified,
      'kind': 'package',
      'source': source,
      'engine': engine,
      // 只有 JavaScript 引擎，入口固定为包根 main.js。
      'entry': 'main.js',
      'installedAt': DateTime.now().millisecondsSinceEpoch,
    };
    await File('${target.path}/manifest.json').writeAsString(jsonEncode(manifest));

    final record = InstalledPlugin(
      id: safeId,
      name: manifestName,
      version: resolvedVersion,
      dir: target.path,
      enabled: false,
      signatureVerified: verified,
      engine: engine,
    );
    final all = (await installed()).where((p) => p.id != safeId).toList()..add(record);
    await _save(all);
    return record;
  }
  /// 安装爱语格式的模块包（`.zip`，包根 `manifest.json`）。
  ///
  /// 与自家 `.tar.xz` 的区别：清单是作者自己写的 `manifest.json`，我们**原样保留**
  /// 在模块目录里（它同时是运行时的入口声明），只在安装记录里标明 `engine=aiyu`。
  /// 权限串也沿用它们的名字，运行前再翻译成我们的能力串。
  Future<InstalledPlugin> _unpackAiyuModule(
    List<int> bytes, {
    required String fallbackName,
    required String fallbackVersion,
  }) async {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (e) {
      throw Exception('不是合法的 zip 模块包：$e');
    }

    final writes = <(String, List<int>)>[];
    var total = 0;
    for (final file in archive) {
      final rawName = file.name.replaceAll('\\', '/');
      if (rawName.isEmpty || rawName == './') continue;
      final path = _normalizeEntryPath(rawName);
      if (path == null) throw Exception('模块包包含非法路径：${file.name}');
      if (!file.isFile) continue;
      final data = (file.content as List<int>?) ?? const <int>[];
      if (data.length > _maxEntryBytes) {
        throw Exception('模块包里的单个文件过大（>16 MB）：${file.name}');
      }
      total += data.length;
      if (total > _maxTotalBytes) throw Exception('模块包解压后超过上限（64 MB）');
      writes.add((path, data));
    }
    if (writes.length > _maxEntries) throw Exception('模块包条目过多（上限 $_maxEntries 项）');

    final manifestEntry = writes.where((w) => w.$1 == 'manifest.json').toList();
    if (manifestEntry.isEmpty) {
      throw Exception('不是爱语模块：包根缺少 manifest.json');
    }
    Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(utf8.decode(manifestEntry.first.$2));
      if (decoded is! Map) throw const FormatException('manifest.json 不是对象');
      manifest = Map<String, dynamic>.from(decoded);
    } catch (e) {
      throw Exception('manifest.json 无法解析：$e');
    }

    // 入口判定：爱语有两类模块——纯 JS 的（`js_entry`）和 hybrid 的
    // （`engine:hybrid` + `entry:index.html`，HTML 里自己调 AiyuNative.call）。
    // 后者本来也会被当成缺入口拒收，这里把两种都放行。
    final jsEntry = (manifest['js_entry'] ?? '').toString().trim();
    final rawEntry = (manifest['entry'] ?? '').toString().trim();
    final htmlEntry = rawEntry.toLowerCase().endsWith('.html') ? rawEntry : '';
    final hasJs = jsEntry.isNotEmpty && writes.any((w) => w.$1 == jsEntry);
    final hasHtml = htmlEntry.isNotEmpty && writes.any((w) => w.$1 == htmlEntry);
    if (!hasJs && !hasHtml) {
      final declared = jsEntry.isNotEmpty ? jsEntry : (rawEntry.isEmpty ? 'main.js' : rawEntry);
      throw Exception('模块声明的入口 $declared 不在包里');
    }

    final id = (manifest['id'] ?? fallbackName).toString();
    final name = (manifest['name'] ?? fallbackName).toString();
    final version = (manifest['version'] ?? fallbackVersion).toString();
    final safeId = id.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_').toLowerCase();

    final root = await _pluginsRoot();
    final resolvedVersion = version.isEmpty ? 'unversioned' : version;
    final target = Directory('${root.path}/$safeId/$resolvedVersion');
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);

    final canonicalRoot = '${target.path}${Platform.pathSeparator}';
    for (final (path, data) in writes) {
      final outPath = '${target.path}${Platform.pathSeparator}$path';
      if (!File(outPath).absolute.path.startsWith(canonicalRoot)) {
        throw Exception('模块包包含非法路径：$path');
      }
      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(data, flush: true);
    }

    final record = InstalledPlugin(
      id: safeId,
      name: name,
      version: resolvedVersion,
      dir: target.path,
      engine: PluginEngine.aiyu.name,
    );
    final all = (await installed()).where((p) => p.id != safeId).toList()..add(record);
    await _save(all);
    return record;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final all = await installed();
    await _save([
      for (final p in all) p.copyWith(enabled: p.id == id ? enabled : p.enabled),
    ]);
  }

  Future<void> grant(String id, String permission, bool granted) async {
    final all = await installed();
    await _save([
      for (final p in all)
        if (p.id != id)
          p
        else
          p.copyWith(
            granted: granted
                ? {...p.granted, permission}.toList()
                : p.granted.where((g) => g != permission).toList(),
          ),
    ]);
  }

  Future<void> uninstall(String id) async {
    final all = await installed();
    final target = all.where((p) => p.id == id).toList();
    if (target.isNotEmpty) {
      final dir = Directory(target.first.dir);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    all.removeWhere((p) => p.id == id);
    await _save(all);
  }

  /// 插件声明的权限来自包内 plugin.json（也兼容旧的 manifest.json）。
  ///
  /// F-079：`permissions` 是字符串数组，能力串直接照搬。
  /// 兼容点：声明了 `hosts` 但没写 `net:http` 的老包，自动补成
  /// `net:host:<域名>`，逐个主机授权，不会因为少写一条就全废。
  Future<List<String>> declaredPermissions(InstalledPlugin plugin) async {
    if (engineFromName(plugin.engine) == PluginEngine.aiyu) {
      return aiyuPermissions(plugin);
    }
    for (final name in ['plugin.json', 'manifest.json']) {
      final file = File('${plugin.dir}/$name');
      if (!await file.exists()) continue;
      try {
        final data = jsonDecode(await file.readAsString());
        if (data is! Map) continue;
        final declared = <String>[];
        if (data['permissions'] is List) {
          declared.addAll((data['permissions'] as List).map((e) => e.toString()));
        }
        final hosts = data['hosts'];
        if (hosts is List && !declared.contains(netAnyPermission)) {
          for (final host in hosts) {
            final clean = '$host'.trim().toLowerCase();
            if (clean.isEmpty) continue;
            final permission = '$hostPrefix$clean';
            if (!declared.contains(permission)) declared.add(permission);
          }
        }
        return normalizePermissions(declared);
      } catch (_) {
        continue;
      }
    }
    return [];
  }

  /// 爱语模块清单（原样保留在模块目录里，也是运行时的入口来源）。
  static Future<Map<String, dynamic>> aiyuManifest(InstalledPlugin plugin) async {
    final file = File('${plugin.dir}/manifest.json');
    if (!await file.exists()) return const {};
    try {
      final data = jsonDecode(await file.readAsString());
      return data is Map ? Map<String, dynamic>.from(data) : const {};
    } catch (_) {
      return const {};
    }
  }

  /// 爱语模块的 JS 入口：`js_entry` 优先，其次 `entry`（只要它是 .js）。
  static Future<String?> aiyuEntry(InstalledPlugin plugin) async {
    final m = await aiyuManifest(plugin);
    for (final key in ['js_entry', 'entry']) {
      final value = (m[key] ?? '').toString().trim();
      if (value.endsWith('.js')) return value;
    }
    final fallback = File('${plugin.dir}/main.js');
    return await fallback.exists() ? 'main.js' : null;
  }

  /// 爱语 hybrid 模块的 HTML 入口。
  ///
  /// 判定不放宽：`engine` 明确写 `hybrid` 的，或者 `entry` 是 `.html` 的。
  /// 光有 html 文件但清单没声明，不当成入口——避免把模块里的示例页当主界面。
  static Future<String?> aiyuHtmlEntry(InstalledPlugin plugin) async {
    final m = await aiyuManifest(plugin);
    final entry = (m['entry'] ?? '').toString().trim();
    if (!entry.toLowerCase().endsWith('.html')) return null;
    final engine = (m['engine'] ?? '').toString().trim().toLowerCase();
    if (engine.isNotEmpty && engine != 'hybrid' && engine != 'html') return null;
    final file = File('${plugin.dir}${Platform.pathSeparator}$entry');
    return await file.exists() ? entry : null;
  }

  /// 爱语权限串 → 我们的能力串。
  ///
  /// 两边不是一一对应：它们的 `register_instruction` 在我们的模型里对应
  /// 「扩展可以被 AI 当工具调用」，`display_floating_window` 我们没有对应能力
  /// （不影响运行，只是悬浮窗不会出现）。认不出来的串一律丢弃并记日志。
  static const Map<String, String> aiyuPermissionMap = {
    'access_network': netAnyPermission,
    'network': netAnyPermission,
    'read_app_files': 'fs:read',
    'write_app_files': 'fs:write',
    'read_module_files': 'fs:read',
    'write_module_files': 'fs:write',
    'read_chat_history': 'chat:read',
    'write_chat_history': 'chat:write',
    'inject_system_prompt': 'prompt:inject',
    'register_instruction': 'tool:invoke',
    'access_persona_settings': 'storage',
    'module_settings': 'storage',
  };

  static Future<List<String>> aiyuPermissions(InstalledPlugin plugin) async {
    final m = await aiyuManifest(plugin);
    final raw = <String>[
      if (m['permissions'] is List)
        ...(m['permissions'] as List).map((e) => e.toString()),
      if (m['permissions_on_install'] is List)
        ...(m['permissions_on_install'] as List).map((e) => e.toString()),
    ];
    final mapped = <String>[];
    for (final p in raw) {
      final ours = aiyuPermissionMap[p.trim().toLowerCase()];
      if (ours != null && !mapped.contains(ours)) mapped.add(ours);
    }
    return normalizePermissions(mapped);
  }
}
