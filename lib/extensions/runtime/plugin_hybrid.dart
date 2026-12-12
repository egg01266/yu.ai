import 'dart:convert';
import 'dart:io';

import 'plugin_host.dart';
import 'plugin_settings.dart';

/// 爱语 hybrid 模块的宿主侧支撑。
///
/// 这类模块的主界面是 `index.html`，页面里直接调
/// `window.AiyuNative.call(method, JSON.stringify(params))` 并**同步**拿返回值。
/// WebView 的 JS 通道只能异步 postMessage，所以同步的那部分由注入的 JS 侧
/// 自己扛（快照 + 本地镜像），Dart 这边只管真正的副作用。
class HybridModule {
  final InstalledPlugin plugin;
  final String entry;

  const HybridModule(this.plugin, this.entry);

  static Future<HybridModule?> load(InstalledPlugin plugin) async {
    if (engineFromName(plugin.engine) != PluginEngine.aiyu) return null;
    final entry = await PluginInstaller.aiyuHtmlEntry(plugin);
    if (entry == null) return null;
    return HybridModule(plugin, entry);
  }
}

/// 桥接层：把页面里的 `AiyuNative.call` 分流到我们的存储与文件系统。
class HybridBridge {
  final InstalledPlugin plugin;
  final void Function(String message) onLog;
  final void Function(String message) onToast;

  /// 页面侧的设置镜像。同步读全走它，写的时候先改它再落盘，
  /// 这样「写完立刻读」也不会读到旧值。
  final Map<String, String> _settings = {};

  HybridBridge({
    required this.plugin,
    required this.onLog,
    required this.onToast,
  });

  Map<String, String> get settings => _settings;

  Directory get dataDir => Directory('${plugin.dir}/data');

  /// 预热：设置、文件列表、最近会话、模型名。
  Future<Map<String, dynamic>> snapshot() async {
    Map<String, dynamic> raw = {};
    try {
      raw = await PluginKv.readAllRaw(plugin.id);
    } catch (_) {}
    _settings.clear();
    raw.forEach((k, v) => _settings[k] = v?.toString() ?? '');

    final files = <String>[];
    final texts = <String, String>{};
    try {
      final dir = dataDir;
      if (await dir.exists()) {
        await for (final e in dir.list(recursive: true)) {
          if (e is! File) continue;
          final rel = e.path.substring(dir.path.length + 1).replaceAll('\\', '/');
          files.add(rel);
          try {
            if (await e.length() <= 256 * 1024) texts[rel] = await e.readAsString();
          } catch (_) {}
        }
      }
    } catch (_) {}

    return {
      'id': plugin.id,
      'name': plugin.name,
      'version': plugin.version,
      'settings': _settings,
      'files': files,
      'texts': texts,
      'modelName': '',
    };
  }

  /// 页面发来的一条 op。错误一律吞掉并写日志，不能让它崩掉整页。
  Future<void> handle(String raw) async {
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      msg = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    final op = (msg['op'] ?? '').toString();
    final payload = msg['payload'] is Map
        ? Map<String, dynamic>.from(msg['payload'] as Map)
        : <String, dynamic>{};

    switch (op) {
      case 'log':
        onLog((payload['message'] ?? '').toString());
        break;
      case 'toast':
        onToast((payload['message'] ?? '').toString());
        break;
      case 'setSetting':
        await _setSetting((payload['key'] ?? '').toString(), payload['value']);
        break;
      case 'removeSetting':
        await _removeSetting((payload['key'] ?? '').toString());
        break;
      case 'writeFile':
        await _writeFile((payload['path'] ?? '').toString(), (payload['content'] ?? '').toString());
        break;
      case 'deleteFile':
        await _deleteFile((payload['path'] ?? '').toString());
        break;
      default:
        onLog('[hybrid] 未处理的 op：$op');
    }
  }

  Future<void> _setSetting(String key, dynamic value) async {
    if (key.isEmpty) return;
    final text = value?.toString() ?? '';
    _settings[key] = text;
    try {
      await PluginKv.writeRaw(plugin.id, key, text);
    } catch (e) {
      onLog('[hybrid] 写设置失败 $key：$e');
    }
  }

  Future<void> _removeSetting(String key) async {
    if (key.isEmpty) return;
    _settings.remove(key);
    try {
      await PluginKv.writeRaw(plugin.id, key, null);
    } catch (e) {
      onLog('[hybrid] 删设置失败 $key：$e');
    }
  }

  /// 只允许写模块自己的 data 目录，`..` 一律拒绝。
  File? _safeFile(String rel) {
    final clean = rel.replaceAll('\\', '/');
    if (clean.isEmpty || clean.contains('..')) return null;
    final base = dataDir.path.replaceAll('\\', '/');
    return File('$base/$clean');
  }

  Future<void> _writeFile(String path, String content) async {
    final file = _safeFile(path);
    if (file == null) {
      onLog('[hybrid] 拒绝写入非法路径：$path');
      return;
    }
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(content, flush: true);
    } catch (e) {
      onLog('[hybrid] 写文件失败 $path：$e');
    }
  }

  Future<void> _deleteFile(String path) async {
    final file = _safeFile(path);
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      onLog('[hybrid] 删文件失败 $path：$e');
    }
  }
}

/// 拼出可以直接塞进 WebView 的一整页 HTML。
///
/// 为什么不用 `file://`：WebView 对本地文件的访问开关在各版本上不一致，
/// 与其赌，不如自己把相对引用的资源内联成 data URI，页面就是一段自包含 HTML。
class HybridPageBuilder {
  static const int _maxInlineBytes = 4 * 1024 * 1024;

  static final _attr = RegExp(
    r'''(src|href)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  static Future<String> build(HybridModule module, Map<String, dynamic> snapshot) async {
    final file = File('${module.plugin.dir}${Platform.pathSeparator}${module.entry}');
    var html = await file.readAsString();
    final root = module.plugin.dir.replaceAll('\\', '/');

    // 相对路径的 css/js/图片内联；http(s)、data:、# 一律不动。
    final replacements = <String, String>{};
    for (final m in _attr.allMatches(html)) {
      final raw = m.group(2) ?? '';
      if (raw.isEmpty) continue;
      final lower = raw.toLowerCase();
      if (lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.startsWith('data:') ||
          lower.startsWith('javascript:') ||
          lower.startsWith('mailto:') ||
          raw.startsWith('#')) {
        continue;
      }
      final path = raw.split('?').first.split('#').first;
      if (path.contains('..')) continue;
      final f = File('$root/$path');
      if (!await f.exists()) continue;
      try {
        final bytes = await f.readAsBytes();
        if (bytes.length > _maxInlineBytes) continue;
        final mime = _mimeOf(path);
        replacements[raw] = 'data:$mime;base64,${base64Encode(bytes)}';
      } catch (_) {}
    }
    replacements.forEach((from, to) {
      html = html.replaceAll('"$from"', '"$to"').replaceAll("'$from'", "'$to'");
    });

    final bridge = _bridgeScript(snapshot);
    final lower = html.toLowerCase();
    final headEnd = lower.indexOf('</head>');
    if (headEnd >= 0) {
      html = html.replaceRange(headEnd, headEnd, '$bridge\n');
    } else {
      html = '$bridge\n$html';
    }
    return html;
  }

  static String _mimeOf(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.css')) return 'text/css';
    if (lower.endsWith('.js')) return 'application/javascript';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.woff2')) return 'font/woff2';
    if (lower.endsWith('.json')) return 'application/json';
    return 'text/plain';
  }

  /// 页面的同步门面。
  ///
  /// 约定与爱语一致：`call(method, paramsJson)` 返回**字符串**，调用方自己 parse。
  /// 读操作全部命中快照或本地镜像；写操作先改镜像、再 fire-and-forget 通知 Dart。
  static String _bridgeScript(Map<String, dynamic> snapshot) {
    final json = jsonEncode(snapshot);
    return '''
<script>
(function () {
  var S = $json;
  var settings = S.settings || {};
  var texts = S.texts || {};
  var files = S.files || [];

  function post(op, payload) {
    try {
      window.__luanessHost.postMessage(JSON.stringify({ op: op, payload: payload || {} }));
    } catch (e) {}
  }
  function out(obj) { return JSON.stringify(obj); }
  function ok(extra) {
    var base = { success: true };
    if (extra) { for (var k in extra) base[k] = extra[k]; }
    return out(base);
  }

  window.AiyuNative = {
    call: function (method, paramsJson) {
      var p = {};
      try { p = JSON.parse(paramsJson || '{}'); } catch (e) {}

      switch (method) {
        case 'getModuleId': return out({ success: true, id: S.id, moduleId: S.id });
        case 'getModuleSdkVersion': return out({ success: true, version: 3 });
        case 'getCurrentModelName': return out({ modelName: S.modelName || '' });

        case 'getModuleSetting':
          if (p.key in settings) return out({ success: true, value: settings[p.key] });
          return out({ success: true, value: (p.default !== undefined ? p.default : null) });
        case 'setModuleSetting':
          settings[p.key] = p.value === undefined ? '' : String(p.value);
          post('setSetting', { key: p.key, value: p.value });
          return ok();
        case 'removeModuleSetting':
          delete settings[p.key];
          post('removeSetting', { key: p.key });
          return ok();

        case 'log':
          post('log', { message: (p.message || p.msg || '') });
          return ok();
        case 'showToast':
          post('toast', { message: (p.message || p.text || '') });
          return ok();

        case 'readDataFile':
          if (p.path in texts) return out({ success: true, content: texts[p.path] });
          return out({ success: false, error: 'file not found' });
        case 'writeDataFile':
          texts[p.path] = p.content === undefined ? '' : String(p.content);
          if (files.indexOf(p.path) < 0) files.push(p.path);
          post('writeFile', { path: p.path, content: p.content });
          return ok();
        case 'fileExists':
          return out({ exists: files.indexOf(p.path) >= 0, success: true });
        case 'listDataFiles':
          return out({ success: true, files: files });
        case 'deleteFile':
          var i = files.indexOf(p.path);
          if (i >= 0) files.splice(i, 1);
          delete texts[p.path];
          post('deleteFile', { path: p.path });
          return ok();

        case 'getChatImageDir':
          return out({ success: true, path: 'data/images' });

        // 悬浮窗、记忆、同步 HTTP 这些我们没有对应能力，如实说不支持，
        // 让页面自己降级，而不是给个假的成功。
        case 'isFloatingEnabled':
        case 'isFloatingPassthrough':
        case 'isFloatingVisible':
        case 'isShowOnStart':
        case 'isSurviveOnDestroy':
        case 'isKeepLastState':
        case 'isPersistent':
        case 'isHideInService':
          return out({ success: true, value: false });
        case 'showFloatingWindow':
        case 'hideFloatingWindow':
        case 'updateFloatingWindow':
        case 'setFloatingPassthrough':
        case 'setFloatingEnabled':
        case 'setShowOnStart':
        case 'setSurviveOnDestroy':
        case 'setKeepLastState':
        case 'setPersistent':
        case 'setHideInService':
        case 'disableFloatingWindow':
          return out({ success: false, error: 'unsupported: floating window' });
        case 'httpGet':
        case 'httpPost':
          return out({ error: 'unsupported: 同步 HTTP 在 HTML 模块里不可用' });
        default:
          return out({ success: false, error: 'unsupported: ' + method });
      }
    }
  };
})();
</script>
''';
  }
}