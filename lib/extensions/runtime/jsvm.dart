import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_js/flutter_js.dart';

import 'permissions.dart';
import 'plugin_card.dart';
import 'plugin_chat.dart';
import 'plugin_host.dart';
import 'plugin_http.dart';
import 'plugin_settings.dart';

/// JavaScript 桥的一条日志。运行页复用同一套渲染。
class JsLog {
  final String stream;
  final String text;
  const JsLog(this.stream, this.text);
  bool get isError => stream != 'stdout';
}

/// 扩展运行时：JavaScript（QuickJS）。
///
/// 引擎是 flutter_js 打包的 QuickJS 原生库，跑在 Dart 这一侧，不再需要
/// 隐藏 WebView，也不需要本地 HTTP 服务去喂入口脚本：
/// - 插件脚本直接从磁盘读出来 eval；
/// - 宿主能力通过 `sendMessage('LuanessHost', json)` 回到 Dart，异步完成后
///   再 eval 一次 `__hostResolve(id, result)` 把结果灌回 JS 侧。
///
/// 与旧的 WebView 实现相比：没有平台视图（不用再和 0×0 布局搏斗）、
/// 冷启动从「等页面加载」变成「建一个 context」，常驻内存低一个数量级。
/// 代价是脚本在 Dart 侧同步执行，死循环会卡住主 isolate——插件是用户
/// 主动安装的可信代码，这一点在文档里写明即可。
class JsVm {
  JavascriptRuntime? _runtime;
  bool _ready = false;
  Future<void>? _starting;

  final Map<String, InstalledPlugin> _current = {};
  final Map<String, List<String>> _hosts = {};
  final Map<String, Completer<void>> _runWaiters = {};

  final StreamController<JsLog> _logs = StreamController<JsLog>.broadcast();
  final StreamController<PluginCardData> _cards =
      StreamController<PluginCardData>.broadcast();

  Completer<String>? _toolWaiter;

  /// 等待一次「指令 handler」的返回值。爱语的 handler 可能是 async，
  /// 同步函数直接给值，异步函数靠这条通道回灌。
  Completer<String>? _invokeWaiter;

  /// 指令执行期间攒下来的图片路径（`attachImageToLastAssistant` 的落点）。
  final List<String> _pendingImages = [];
  bool _instructionMode = false;

  /// 取走这一轮指令挂上的图片。
  List<String> takePendingImages() {
    final out = List<String>.from(_pendingImages);
    _pendingImages.clear();
    return out;
  }

  /// 定时泵：QuickJS 的 Promise 回调需要主动跑 pending job 才会推进。
  Timer? _pump;
  Timer? _idle;

  /// 在途的宿主调用数量，用于判断「脚本跑完了」。
  int _inflight = 0;
  DateTime _lastActivity = DateTime.now();

  /// 一个运行时同一时刻只允许跑一个脚本：QuickJS 的全局作用域是共享的，
  /// 并发跑两个插件会互相覆盖 `luaness` 句柄（权限与身份都会串）。
  bool _busy = false;

  Stream<JsLog> get logs => _logs.stream;
  Stream<PluginCardData> get cards => _cards.stream;

  void Function(String message)? onToast;

  /// 由 Services 注入：给定 provider id 返回用户在聊天里为该家配置的 Key。
  Future<String> Function(String providerId)? _profileKeys;

  set profileKeyProvider(Future<String> Function(String providerId)? fn) {
    _profileKeys = fn;
  }

  /// 由 Services 注入：插件读写当前会话的通道。
  PluginChatAccess? chatAccess;

  /// 由 Services 注入：当前生效的模型名（爱语模块要读 `getCurrentModelName`）。
  String Function()? currentModelName;

  /// 由 Services 注入：插件运行期注入的系统提示词。
  RuntimePromptStore? runtimePrompts;

  // ------------------------------------------------------------ 启动

  /// 建好 QuickJS 上下文并装载宿主 shim。可重复调用，只会真正执行一次。
  Future<void> start() async {
    if (_ready) return;
    final pending = _starting;
    if (pending != null) return pending;

    final future = _boot();
    _starting = future;
    try {
      await future;
    } finally {
      _starting = null;
    }
  }

  Future<void> _boot() async {
    final runtime = getJavascriptRuntime(xhr: false);
    _runtime = runtime;
    runtime.onMessage('LuanessHost', (dynamic args) {
      if (args is Map) {
        unawaited(_onHost(Map<String, dynamic>.from(args)));
      } else if (args is List && args.isNotEmpty && args.first is Map) {
        unawaited(_onHost(Map<String, dynamic>.from(args.first as Map)));
      }
    });

    final result = runtime.evaluate(_bootstrap);
    if (result.isError) {
      _emit('stderr', '[引擎] 初始化失败：${result.stringResult}');
      throw Exception('JS 内核初始化失败：${result.stringResult}');
    }
    // 爱语兼容层与 luaness 桥共存：同一套通道，只是外面包一层同步门面。
    final compat = runtime.evaluate(_aiyuBootstrap);
    if (compat.isError) {
      _emit('stderr', '[引擎] 兼容层初始化失败：${compat.stringResult}');
    }
    // 调扩展里的具名函数（爱语指令的 handler 就是这种函数）。
    final invoker = runtime.evaluate(_invokeBootstrap);
    if (invoker.isError) {
      _emit('stderr', '[引擎] 指令调用器初始化失败：${invoker.stringResult}');
    }
    _ready = true;
    _emit('system', '[引擎] QuickJS 就绪');
  }

  /// 工具通道是否已就绪（引擎起起来了就能跑工具，不再依赖界面挂载）。
  bool get toolChannelReady => _ready;

  void _pumpStart() {
    _pump ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      try {
        _runtime?.executePendingJob();
      } catch (e) {
        _emit('stderr', '[引擎] 事件循环异常：$e');
      }
    });
  }

  void _pumpStop() {
    _pump?.cancel();
    _pump = null;
  }

  void _emit(String stream, String text) {
    if (!_logs.isClosed) _logs.add(JsLog(stream, text));
    // 后台工具通道没有界面可看日志，排查只能靠 logcat；release 下不再输出。
    if (kDebugMode) debugPrint('[luaness.jsvm][$stream] $text');
  }

  JsEvalResult? _eval(String code, {String? label}) {
    final runtime = _runtime;
    if (runtime == null) return null;
    final result = runtime.evaluate(code);
    if (result.isError) {
      _emit('stderr', '${label ?? '执行'}出错：${result.stringResult}');
    }
    return result;
  }

  // ------------------------------------------------------------ 宿主调用

  Future<void> _onHost(Map<String, dynamic> message) async {
    final op = (message['op'] ?? '').toString();
    final id = (message['id'] ?? '').toString();

    // payload 是信封里的一层：JS 侧统一 post({id, op, payload})。
    // 拆包只做一次，下面所有分支都从 args 里取值——之前误用外层 message，
    // 导致 log 的文本永远是空的。
    var payload = message['payload'];
    if (payload is String) {
      try {
        payload = jsonDecode(payload);
      } catch (_) {
        payload = <String, dynamic>{};
      }
    }
    final args = payload is Map ? Map<String, dynamic>.from(payload) : <String, dynamic>{};

    switch (op) {
      // 一次性动作：不产生返回值，但必须把 JS 侧的 Promise 兑现，
      // 否则插件的 `await luaness.log.info(...)` 会永远挂住，后续步骤全不执行。
      case 'log':
        _emit(
          (args['level'] ?? 'info').toString() == 'error' ? 'stderr' : 'stdout',
          (args['message'] ?? '').toString(),
        );
        _resolve(id, jsonEncode({'ok': true}));
        return;
      case 'toast':
        _emit('stdout', (args['message'] ?? '').toString());
        onToast?.call((args['message'] ?? '').toString());
        _resolve(id, jsonEncode({'ok': true}));
        return;
      case 'ui.card':
        if (!_cards.isClosed) {
          _cards.add(PluginCardData.fromJson(args));
        }
        _resolve(id, jsonEncode({'ok': true}));
        return;
      case 'done':
        _finishRun();
        return;
      case 'run_error':
        _emit('stderr', (args['message'] ?? '脚本执行失败').toString());
        _finishRun();
        return;
      case 'tool_result':
        final waiter = _toolWaiter;
        if (waiter != null && !waiter.isCompleted) {
          final err = args['error'];
          if (err != null) {
            waiter.completeError(Exception(err.toString()));
          } else {
            waiter.complete((args['result'] ?? '').toString());
          }
        }
        return;
      case 'invoke_result':
        final invoker = _invokeWaiter;
        if (invoker != null && !invoker.isCompleted) {
          final err = args['error'];
          if (err != null) {
            _emit('stderr', '[指令] handler 抛错：$err');
            invoker.complete('');
          } else {
            invoker.complete((args['value'] ?? '').toString());
          }
        }
        return;
    }

    // 剩下的一律是「等回灌的调用」：带 id 就是一次 rpc。
    if (id.isEmpty) return;
    _inflight++;
    _lastActivity = DateTime.now();
    String result;
    try {
      result = await _dispatch(op, args);
    } catch (e) {
      result = jsonEncode({'ok': false, 'error': e.toString()});
    } finally {
      _inflight--;
      _lastActivity = DateTime.now();
    }
    // 两套 pending 表（宿主 / 爱语兼容层）互不相认，但 id 都是自增数字，
    // 光看 id 分不出该灌哪边（`showToast` 就走的是宿主 op）。
    // 所以统一两边都试一遍，谁有谁兑现。
    _resolve(id, result);
  }

  /// 把结果灌回 JS 侧对应 id 的 Promise。id 为空说明是单向通知，不用回。
  void _resolve(String id, String result) {
    if (id.isEmpty) return;
    _eval(
      '(function(){var i=${jsonEncode(id)},r=${jsonEncode(result)};'
      'try{__hostResolve(i,r);}catch(e){}'
      'try{__aiyuResolve(i,r);}catch(e){}})();',
      label: '回灌 $id',
    );
  }

  void _finishRun() {
    for (final waiter in _runWaiters.values) {
      if (!waiter.isCompleted) waiter.complete();
    }
    _runWaiters.clear();
    _idle?.cancel();
    _idle = null;
    _pumpStop();
    // 注意：不要在这里清 _toolWaiter。工具调用和「跑扩展」是两条独立路径，
    // 残留的空闲判定可能误发 done，那会把正在等的工具调用一起掐掉。
  }

  String get _activeId => _current.keys.isEmpty ? '' : _current.keys.last;
  InstalledPlugin? get _activePlugin => _current[_activeId];

  /// 当前插件是否被授予了 [permission]。`net:http` 对具体主机同样放行。
  bool _allows(String permission) {
    final plugin = _activePlugin;
    if (plugin == null) return false;
    return permissionAllows(plugin.granted, permission);
  }

  String _denied(String permission) =>
      jsonEncode({'ok': false, 'error': '未授权 $permission，操作被拒绝'});

  static const int _maxFileBytes = 8 * 1024 * 1024;

  // ---------------------------------------------------------- 爱语兼容层

  /// 每个扩展注册的「AI 指令」：pattern → {description, handler, ...}。
  /// 只做登记，真正的触发由聊天侧在拿到助手回复后扫描。
  final Map<String, Map<String, Map<String, dynamic>>> _aiyuInstructions = {};

  Map<String, Map<String, dynamic>> get aiyuInstructions =>
      Map.unmodifiable(_aiyuInstructions.map(
        (k, v) => MapEntry(k, Map<String, Map<String, dynamic>>.unmodifiable(v)),
      ));

  /// 启动前给兼容层灌的快照：能同步拿到的都放进来，读操作就不必再过宿主。
  Future<Map<String, dynamic>> _aiyuSnapshot(InstalledPlugin plugin) async {
    final dataDir = _dataDir(plugin);
    final cacheDir = Directory('${plugin.dir}/cache');
    final imageDir = Directory('${dataDir.path}/images');
    try {
      if (!await imageDir.exists()) await imageDir.create(recursive: true);
    } catch (_) {}

    final files = <String>[];
    // 同步读 API（readFile / readDataFile）没法等宿主，只能靠启动时预热。
    // 只热小文本文件，二进制与超过 256 KB 的留给异步路径。
    final fileCache = <String, String>{};
    try {
      if (await dataDir.exists()) {
        await for (final e in dataDir.list(recursive: true)) {
          if (e is! File) continue;
          final rel = e.path.substring(dataDir.path.length + 1).replaceAll('\\', '/');
          files.add(rel);
          try {
            if (await e.length() <= 256 * 1024) {
              fileCache[rel] = await e.readAsString();
            }
          } catch (_) {
            // 二进制文件按 UTF-8 读会炸，跳过就好。
          }
        }
      }
    } catch (_) {}

    Map<String, dynamic> settings = {};
    try {
      settings = await PluginKv.readAllRaw(plugin.id);
    } catch (_) {}

    final history = <Map<String, dynamic>>[];
    try {
      final messages = await chatAccess?.recent(limit: 40) ?? const [];
      for (final m in messages) {
        history.add({'role': m.role, 'content': m.content, 'time': m.ts});
      }
    } catch (_) {}

    String modelName = '';
    try {
      modelName = currentModelName?.call() ?? '';
    } catch (_) {}

    return {
      'id': plugin.id,
      'name': plugin.name,
      'dir': plugin.dir,
      'dataDir': dataDir.path,
      'cacheDir': cacheDir.path,
      'chatImageDir': imageDir.path,
      'sdkVersion': '2.10.3',
      'modelName': modelName,
      'theme': 'dark',
      'injectPrompt': runtimePrompts?.compose() ?? '',
      'settings': settings,
      'personas': const [],
      'currentPersonaId': '',
      'chatHistory': history,
      'dataFiles': files,
      'fileCache': fileCache,
      'floating': const {},
    };
  }

  /// 兼容层的写操作落地。返回 JSON 字符串（调用方不一定等结果）。
  Future<String> _aiyuOp(String name, Map<String, dynamic> p) async {
    final plugin = _activePlugin;
    if (plugin == null) return jsonEncode({'ok': false, 'error': '没有正在运行的扩展'});

    switch (name) {
      case 'log':
        _emit('stdout', (p['message'] ?? '').toString());
        return jsonEncode({'ok': true});
      case 'setSetting':
        if (!_allows('storage')) return _denied('storage');
        await PluginKv.writeRaw(plugin.id, (p['key'] ?? '').toString(), p['value']);
        return jsonEncode({'ok': true});
      case 'removeSetting':
        if (!_allows('storage')) return _denied('storage');
        await PluginKv.writeRaw(plugin.id, (p['key'] ?? '').toString(), null);
        return jsonEncode({'ok': true});
      case 'download':
        return _aiyuDownload(plugin, p);
      case 'copy':
      case 'move':
        final src = _sandboxFile(plugin, (p['src'] ?? '').toString());
        final dst = _sandboxFile(plugin, (p['dst'] ?? '').toString());
        if (src == null || dst == null) {
          return jsonEncode({'ok': false, 'error': '路径不合法'});
        }
        if (!await src.exists()) return jsonEncode({'ok': false, 'error': '源文件不存在'});
        await dst.parent.create(recursive: true);
        if (name == 'copy') {
          await src.copy(dst.path);
        } else {
          await src.rename(dst.path);
        }
        return jsonEncode({'ok': true});
      case 'attachImage':
        final path = (p['path'] ?? '').toString();
        if (!_allows('chat:write')) return _denied('chat:write');
        // 指令模式下，图片属于「这一条回复」，不能单独落一条消息——
        // 先攒着，等路由把 handler 的返回值写成回复时一起带上。
        if (_instructionMode) {
          if (path.isNotEmpty) _pendingImages.add(path);
          return jsonEncode({'ok': true});
        }
        final access = chatAccess;
        if (access == null) return jsonEncode({'ok': false, 'error': '会话通道未就绪'});
        await access.append(
          role: 'assistant',
          content: '![]($path)',
        );
        return jsonEncode({'ok': true});
      case 'replaceLast':
        // 替换消息需要拿到会话存储的写权限，兼容层先只记日志，避免静默改用户内容。
        _emit('system', '[爱语兼容] replaceLastAssistantContent 暂未接线，已忽略');
        return jsonEncode({'ok': false, 'error': '暂不支持替换最后一条消息'});
      case 'registerInstruction':
        final spec = p['spec'];
        if (spec is Map) {
          final pattern = (spec['pattern'] ?? '').toString();
          if (pattern.isNotEmpty) {
            final bucket = _aiyuInstructions.putIfAbsent(plugin.id, () => {});
            bucket[pattern] = Map<String, dynamic>.from(spec);
            // 运行期注册也要能被「聊天里来的指令」用到：JsVm 可能是这次运行
            // 的临时实例，注册结果必须落盘，否则出了这个进程就丢了。
            final persisted = <Map<String, dynamic>>[
              for (final item in bucket.values) item,
            ];
            await PluginKv.writeRaw(plugin.id, _kAiyuInstructions, persisted);
          }
        }
        return jsonEncode({'ok': true});
      case 'unregisterInstruction':
        final pattern = (p['pattern'] ?? '').toString();
        _aiyuInstructions[plugin.id]?.remove(pattern);
        await PluginKv.writeRaw(
          plugin.id,
          _kAiyuInstructions,
          [for (final item in _aiyuInstructions[plugin.id]?.values ?? const []) item],
        );
        return jsonEncode({'ok': true});
      case 'unregisterAllInstructions':
        _aiyuInstructions.remove(plugin.id);
        await PluginKv.writeRaw(plugin.id, _kAiyuInstructions, const []);
        return jsonEncode({'ok': true});
      case 'themeOverride':
      case 'removeThemeOverride':
        return jsonEncode({'ok': true});
      case 'http':
        return jsonEncode({'ok': false, 'error': '兼容层不支持同步 HTTP'});
      default:
        return jsonEncode({'ok': false, 'error': '兼容层未实现：$name'});
    }
  }

  Future<String> _aiyuDownload(InstalledPlugin plugin, Map<String, dynamic> p) async {
    final url = (p['url'] ?? '').toString();
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) {
      return jsonEncode({'ok': false, 'error': 'URL 不合法：$url'});
    }
    if (!_allows(netAnyPermission)) {
      final host = uri.host.toLowerCase();
      if (host.isEmpty || !_allows('$hostPrefix$host')) {
        return jsonEncode({'ok': false, 'error': '未授权访问 $host'});
      }
    }
    final target = _sandboxFile(plugin, (p['path'] ?? '').toString());
    if (target == null) return jsonEncode({'ok': false, 'error': '路径不合法'});
    try {
      final response = await pluginHttp(
        method: 'GET',
        uri: uri,
        hosts: _allows(netAnyPermission)
            ? const ['*']
            : [
                ...(_hosts[_activeId] ?? const []),
                ...grantedHosts(plugin.granted),
              ],
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _emit('stderr', '[爱语兼容] 下载失败 HTTP ${response.statusCode}：$url');
        return jsonEncode({'ok': false, 'error': 'HTTP ${response.statusCode}'});
      }
      await target.parent.create(recursive: true);
      await target.writeAsBytes(response.bodyBytes, flush: true);
      _emit('stdout', '[爱语兼容] 已下载 ${response.bodyBytes.length} B → ${target.path}');
      return jsonEncode({'ok': true, 'path': target.path, 'size': response.bodyBytes.length});
    } catch (e) {
      _emit('stderr', '[爱语兼容] 下载异常：$e');
      return jsonEncode({'ok': false, 'error': '$e'});
    }
  }

  /// 插件私有数据目录：`<插件目录>/data`。所有 fs.* 都关在这里面。
  Directory _dataDir(InstalledPlugin plugin) => Directory('${plugin.dir}/data');

  /// 目录 URI 可能以分隔符结尾，直接用 pathSegments.last 会拿到空串。
  String _baseName(String path) {
    final parts = path.replaceAll('\\', '/').split('/');
    for (var i = parts.length - 1; i >= 0; i--) {
      if (parts[i].isNotEmpty) return parts[i];
    }
    return path;
  }

  /// 把 JS 传来的相对路径规范化，越界一律返回 null。
  File? _sandboxFile(InstalledPlugin plugin, String rawPath) {
    var path = rawPath.replaceAll('\\', '/').trim();
    while (path.startsWith('/')) {
      path = path.substring(1);
    }
    if (path.isEmpty || path.contains('\u0000')) return null;
    final segments = <String>[];
    for (final part in path.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') return null;
      segments.add(part);
    }
    if (segments.isEmpty) return null;
    return File('${_dataDir(plugin).path}/${segments.join('/')}');
  }

  Future<String> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      withData: true,
      allowMultiple: false,
      type: FileType.any,
    );
    if (result == null || result.files.isEmpty) {
      return jsonEncode({'ok': false, 'error': '用户取消了选择'});
    }
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) {
      return jsonEncode({'ok': false, 'error': '无法读取文件内容'});
    }
    if (bytes.length > _maxFileBytes) {
      return jsonEncode({'ok': false, 'error': '文件超过 8 MB 上限'});
    }
    return jsonEncode({
      'ok': true,
      'name': file.name,
      'size': bytes.length,
      'base64': base64Encode(bytes),
    });
  }

  Future<String> _dispatch(String op, Map<String, dynamic> p) async {
    if (op.startsWith('aiyu.')) return _aiyuOp(op.substring(5), p);
    switch (op) {
      case 'file.pick':
        if (!_allows('file:read')) return _denied('file:read');
        return _pickFile();
      case 'file.save':
        if (!_allows('file:write')) return _denied('file:write');
        final name = (p['name'] ?? 'export.bin').toString();
        Uint8List bytes;
        try {
          bytes = base64Decode((p['base64'] ?? '').toString());
        } catch (_) {
          return jsonEncode({'ok': false, 'error': 'base64 内容不合法'});
        }
        if (bytes.length > _maxFileBytes) {
          return jsonEncode({'ok': false, 'error': '文件超过 8 MB 上限'});
        }
        final path = await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
        if (path == null) return jsonEncode({'ok': false, 'error': '用户取消了保存'});
        return jsonEncode({'ok': true, 'path': path, 'size': bytes.length});

      // ---------------------------------------------------------- 沙箱文件
      case 'fs.exists':
      case 'fs.list':
      case 'fs.read':
      case 'fs.write':
      case 'fs.remove':
        final plugin = _activePlugin;
        if (plugin == null) return jsonEncode({'ok': false, 'error': '没有正在运行的扩展'});
        final needWrite = op == 'fs.write' || op == 'fs.remove';
        final permission = needWrite ? 'fs:write' : 'fs:read';
        if (!_allows(permission)) return _denied(permission);
        return _fsOp(op, plugin, p);

      case 'log':
        _emit(
          (p['level'] ?? 'info').toString() == 'error' ? 'stderr' : 'stdout',
          (p['message'] ?? '').toString(),
        );
        return jsonEncode({'ok': true});
      case 'toast':
        _emit('stdout', (p['message'] ?? '').toString());
        onToast?.call((p['message'] ?? '').toString());
        return jsonEncode({'ok': true});
      case 'ui.card':
        if (!_cards.isClosed) {
          _cards.add(PluginCardData.fromJson(Map<String, dynamic>.from(p)));
        }
        return jsonEncode({'ok': true});

      case 'http.get':
      case 'http.post':
        final url = (p['url'] ?? '').toString();
        final uri = Uri.tryParse(url);
        if (uri == null) return jsonEncode({'ok': false, 'error': 'URL 解析失败'});
        if (!_allows(netAnyPermission)) {
          // 没有「任意网络」权限时，退回到逐主机检查。
          final host = uri.host.toLowerCase();
          if (host.isEmpty || !_allows('$hostPrefix$host')) {
            return jsonEncode({
              'ok': false,
              'error': '未授权访问 ${host.isEmpty ? '该地址' : host}：'
                  '请在「权限」里授予 net:http 或 net:host:$host',
            });
          }
        }
        // 协议限制交给 pluginHttp 统一判断：公网强制 https，
        // 回环/私有网段允许明文 http（本地服务没法签证书）。
        if (uri.scheme != 'https' && uri.scheme != 'http') {
          return jsonEncode({'ok': false, 'error': '只支持 http / https，收到：${uri.scheme}'});
        }
        final headers = (p['headers'] as Map?)?.map((k, v) => MapEntry('$k', '$v'));
        final response = await pluginHttp(
          method: op == 'http.get' ? 'GET' : 'POST',
          uri: uri,
          hosts: _allows(netAnyPermission)
              // 已授予「任意网络」时不再受声明白名单约束。
              ? const ['*']
              : [
                  ...(_hosts[_activeId] ?? const []),
                  ...grantedHosts(_activePlugin?.granted ?? const []),
                ],
          headers: headers ?? const {},
          body: op == 'http.post' ? (p['body'] ?? '').toString() : null,
          contentType: (p['contentType'] ?? 'application/json').toString(),
        );
        return jsonEncode({
          'ok': true,
          'status': response.statusCode,
          'body': decodeBody(response),
        });

      case 'storage.get':
      case 'settings.get':
        if (!_allows('storage')) return _denied('storage');
        final value = await PluginKv.readRaw(_activeId, (p['key'] ?? '').toString());
        return jsonEncode({'ok': true, 'value': value ?? p['default']});
      case 'storage.set':
      case 'settings.set':
        if (!_allows('storage')) return _denied('storage');
        await PluginKv.writeRaw(_activeId, (p['key'] ?? '').toString(), p['value']);
        return jsonEncode({'ok': true});
      case 'settings.all':
        if (!_allows('storage')) return _denied('storage');
        return jsonEncode({'ok': true, 'value': await PluginKv.readAllRaw(_activeId)});

      case 'secret.get':
        if (!_allows('secret:read')) return _denied('secret:read');
        final value = await PluginKv.readSecret(_activeId, (p['key'] ?? '').toString());
        return jsonEncode({'ok': true, 'value': value});
      case 'secret.set':
        if (!_allows('secret:write')) return _denied('secret:write');
        await PluginKv.writeSecret(
          _activeId,
          (p['key'] ?? '').toString(),
          (p['value'] ?? '').toString(),
        );
        return jsonEncode({'ok': true});

      case 'llm.key':
        // 复用「聊天里已经配好的」服务商 Key，避免同一把 key 让用户填两遍。
        //
        // 这比 secret:read 更敏感：它跨了插件命名空间，读到的是主应用的凭证。
        // 所以单独一个权限 llm:key，用户必须明确授予；而且只返回 Key 本身，
        // 不暴露 baseUrl / 模型名等其他配置。
        if (!_allows('llm:key')) return _denied('llm:key');
        final providerId = (p['provider'] ?? '').toString();
        final key = await _llmKeyOf(providerId);
        _emit('system', '[工具] llm.key provider=$providerId 长度=${key.length}');
        return jsonEncode({'ok': true, 'value': key});

      // ---------------------------------------------------------- 会话
      case 'chat.read':
        if (!_allows('chat:read')) return _denied('chat:read');
        final access = chatAccess;
        if (access == null) return jsonEncode({'ok': false, 'error': '会话通道未就绪'});
        final limit = (p['limit'] is num) ? (p['limit'] as num).toInt() : 30;
        final list = await access.recent(limit: limit.clamp(1, 200));
        return jsonEncode({
          'ok': true,
          'session': access.sessionId,
          'messages': [
            for (final m in list)
              {
                'role': m.role,
                'content': m.content,
                'time': m.ts,
              }
          ],
        });
      case 'chat.append':
        if (!_allows('chat:write')) return _denied('chat:write');
        final access = chatAccess;
        if (access == null) return jsonEncode({'ok': false, 'error': '会话通道未就绪'});
        final text = (p['text'] ?? '').toString();
        if (text.trim().isEmpty) return jsonEncode({'ok': false, 'error': '内容为空'});
        final written = await access.append(role: 'assistant', content: text);
        if (!written) return jsonEncode({'ok': false, 'error': '当前没有打开的会话'});
        return jsonEncode({'ok': true});

      // ---------------------------------------------------------- 提示词
      case 'prompt.inject':
        if (!_allows('prompt:inject')) return _denied('prompt:inject');
        final store = runtimePrompts;
        if (store == null) return jsonEncode({'ok': false, 'error': '提示词通道未就绪'});
        store.set(_activeId, (p['text'] ?? '').toString());
        return jsonEncode({'ok': true});
      case 'prompt.clear':
        if (!_allows('prompt:inject')) return _denied('prompt:inject');
        runtimePrompts?.clear(_activeId);
        return jsonEncode({'ok': true});

      default:
        return jsonEncode({'ok': false, 'error': '未知操作：$op'});
    }
  }

  Future<String> _fsOp(String op, InstalledPlugin plugin, Map<String, dynamic> p) async {
    if (op == 'fs.list') {
      final dir = _dataDir(plugin);
      if (!await dir.exists()) {
        return jsonEncode({'ok': true, 'entries': const []});
      }
      final entries = <Map<String, dynamic>>[];
      await for (final entity in dir.list(recursive: false)) {
        final stat = await entity.stat();
        entries.add({
          'name': _baseName(entity.path),
          'dir': stat.type == FileSystemEntityType.directory,
          'size': stat.size,
        });
      }
      entries.sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
      return jsonEncode({'ok': true, 'entries': entries});
    }

    final file = _sandboxFile(plugin, (p['path'] ?? '').toString());
    if (file == null) {
      return jsonEncode({'ok': false, 'error': '路径不合法：只能访问扩展自己的数据目录'});
    }

    switch (op) {
      case 'fs.exists':
        return jsonEncode({'ok': true, 'exists': await file.exists()});
      case 'fs.read':
        if (!await file.exists()) return jsonEncode({'ok': false, 'error': '文件不存在'});
        final size = await file.length();
        if (size > _maxFileBytes) {
          return jsonEncode({'ok': false, 'error': '文件超过 8 MB 上限'});
        }
        return jsonEncode({'ok': true, 'text': await file.readAsString()});
      case 'fs.write':
        final text = (p['text'] ?? '').toString();
        if (utf8.encode(text).length > _maxFileBytes) {
          return jsonEncode({'ok': false, 'error': '内容超过 8 MB 上限'});
        }
        await file.parent.create(recursive: true);
        // 原子写：先写 .tmp 再改名，中途被杀不会留下半截文件。
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        await tmp.rename(file.path);
        return jsonEncode({'ok': true, 'size': utf8.encode(text).length});
      case 'fs.remove':
        if (await file.exists()) {
          await file.delete();
          return jsonEncode({'ok': true});
        }
        final dir = Directory(file.path);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
          return jsonEncode({'ok': true});
        }
        return jsonEncode({'ok': false, 'error': '文件不存在'});
    }
    return jsonEncode({'ok': false, 'error': '未知文件操作：$op'});
  }

  /// 读聊天里配置的某家服务商 Key。
  ///
  /// 只认内置的 provider id（deepseek / kimi / openai / anthropic / gemini），
  /// 不接受任意字符串——否则插件能拿它当「列出所有密钥」的探针。
  Future<String> _llmKeyOf(String providerId) async {
    const allowed = {'deepseek', 'kimi', 'openai', 'anthropic', 'gemini'};
    if (!allowed.contains(providerId)) {
      _emit('system', '[工具] llm.key 拒绝未知 provider=$providerId');
      return '';
    }
    final fn = _profileKeys;
    if (fn == null) {
      _emit('stderr', '[工具] llm.key 未注入 profileKeyProvider');
      return '';
    }
    try {
      return await fn(providerId);
    } catch (e) {
      _emit('stderr', '[工具] llm.key 读取失败：$e');
      return '';
    }
  }

  Future<List<String>> _loadHosts(InstalledPlugin plugin) async {
    final file = File('${plugin.dir}/plugin.json');
    if (!await file.exists()) return const [];
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return const [];
      final raw = data['hosts'];
      if (raw is! List) return const [];
      return [for (final h in raw) '$h'.trim().toLowerCase()];
    } catch (_) {
      return const [];
    }
  }

  Future<String> _readEntry(InstalledPlugin plugin) async {
    if (engineFromName(plugin.engine) == PluginEngine.aiyu) {
      final entry = await PluginInstaller.aiyuEntry(plugin);
      if (entry == null) {
        throw Exception('爱语模块没有可执行的 JS 入口（js_entry / entry 都不是 .js）');
      }
      final file = File('${plugin.dir}/$entry');
      if (!await file.exists()) {
        throw Exception('爱语模块入口不存在：$entry');
      }
      return file.readAsString();
    }
    final file = File('${plugin.dir}/main.js');
    if (!await file.exists()) {
      throw Exception('扩展包缺少 main.js：${plugin.dir}');
    }
    return file.readAsString();
  }

  // ------------------------------------------------------------ 工具调用

  /// 工具插件：加载 plugin 的 main.js，调用它导出的 `luaness.tools[name]`，
  /// 把返回的字符串交给模型。
  ///
  /// 和 [runPlugin] 的区别：这条路径没有界面，不等空闲判定，只等一次返回值。
  Future<String> callTool(
    InstalledPlugin plugin,
    String toolName,
    Map<String, dynamic> args,
  ) async {
    await start();
    if (_busy) throw StateError('该扩展正在运行中，请等它结束');
    _busy = true;
    try {
      return await _callTool(plugin, toolName, args);
    } finally {
      _busy = false;
    }
  }

  Future<String> _callTool(
    InstalledPlugin plugin,
    String toolName,
    Map<String, dynamic> args,
  ) async {
    _current[plugin.id] = plugin;
    _hosts[plugin.id] = await _loadHosts(plugin);

    // 预取这个插件可能用到的密钥，直接注入到 JS 侧，避免在工具调用过程中
    // 再做一次「JS → Dart → JS」的异步往返——那条路径在工具执行上下文里
    // 会卡住（宿主与脚本的 Promise 生命周期对不齐）。
    final secrets = <String, String>{};
    final llmKeys = <String, String>{};
    final kv = <String, dynamic>{};
    try {
      kv.addAll(await PluginKv.readAllRaw(plugin.id));
      if (plugin.granted.contains('secret:read')) {
        final manifest = await _readManifestForPrefetch(plugin);
        for (final name in manifest) {
          final v = await PluginKv.readSecret(plugin.id, name);
          if (v != null && v.isNotEmpty) secrets[name] = v;
        }
      }
      if (plugin.granted.contains('llm:key')) {
        for (final p in const ['kimi', 'deepseek', 'openai', 'anthropic', 'gemini']) {
          final k = await _llmKeyOf(p);
          if (k.isNotEmpty) llmKeys[p] = k;
        }
      }
    } catch (_) {
      // 预取失败不阻断：JS 侧拿不到就按「未配置」处理。
    }

    final source = await _readEntry(plugin);
    final waiter = Completer<String>();
    _toolWaiter = waiter;
    _emit(
      'system',
      '[工具] $toolName（kv=${kv.length} secret=${secrets.length} llmKey=${llmKeys.length}）',
    );
    _pumpStart();
    _eval('__luanessToolPrepare(${jsonEncode(jsonEncode(secrets))}, '
        '${jsonEncode(jsonEncode(llmKeys))}, ${jsonEncode(jsonEncode(kv))});');
    final started = _eval(
      '__luanessToolRun(${jsonEncode(source)}, ${jsonEncode(toolName)}, '
      '${jsonEncode(jsonEncode(args))});',
      label: '执行工具 $toolName',
    );
    if (started == null || started.isError) {
      _pumpStop();
      if (identical(_toolWaiter, waiter)) _toolWaiter = null;
      throw Exception('扩展脚本执行失败：${started?.stringResult ?? '引擎未就绪'}');
    }
    try {
      return await waiter.future.timeout(const Duration(seconds: 70));
    } on TimeoutException {
      _emit('stderr', '工具调用超时：$toolName');
      rethrow;
    } finally {
      if (identical(_toolWaiter, waiter)) _toolWaiter = null;
      _pumpStop();
    }
  }

  /// 读插件 plugin.json 里 settings 的 secret 字段名，用于预取。
  Future<List<String>> _readManifestForPrefetch(InstalledPlugin plugin) async {
    final file = File('${plugin.dir}/plugin.json');
    if (!await file.exists()) return const [];
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return const [];
      final settings = data['settings'];
      if (settings is! List) return const [];
      return [
        for (final item in settings)
          if (item is Map && item['type'] == 'secret' && item['key'] != null)
            item['key'].toString(),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ------------------------------------------------------------ 运行扩展

  Future<void> runPlugin(InstalledPlugin plugin, {String? action}) async {
    await start();
    if (_busy) throw StateError('该扩展正在运行中，请等它结束');
    _busy = true;
    try {
      await _runPlugin(plugin, action: action);
    } finally {
      _busy = false;
    }
  }

  Future<void> _runPlugin(InstalledPlugin plugin, {String? action}) async {
    _current[plugin.id] = plugin;
    _hosts[plugin.id] = await _loadHosts(plugin);

    final source = await _readEntry(plugin);
    final waiter = Completer<void>();
    _runWaiters[plugin.id] = waiter;
    _emit('stdout', '运行 ${plugin.name}${action == null ? '' : '（$action）'}');

    _pumpStart();
    _lastActivity = DateTime.now();
    _eval('__luanessPrepare(${jsonEncode(action)});', label: '准备运行环境');

    if (engineFromName(plugin.engine) == PluginEngine.aiyu) {
      // 爱语模块用的是同步的 AiyuNative 桥：先把能同步给的数据一次性灌进去，
      // 之后所有写操作走「乐观返回 + 串行队列」，读操作读快照。
      final snapshot = await _aiyuSnapshot(plugin);
      // manifest 里声明的指令（`instructions[].pattern`）在爱语里是安装时就登记的，
      // 我们这边没有安装钩子，就放在每次运行前补一遍，声明式与运行期注册并存。
      final manifest = await PluginInstaller.aiyuManifest(plugin);
      final declared = manifest['instructions'];
      if (declared is List) {
        final bucket = _aiyuInstructions.putIfAbsent(plugin.id, () => {});
        for (final item in declared) {
          if (item is! Map) continue;
          final pattern = (item['pattern'] ?? '').toString();
          if (pattern.isEmpty) continue;
          bucket[pattern] = Map<String, dynamic>.from(item);
        }
      }
      _eval(
        '__aiyuPrepare(${jsonEncode(jsonEncode(snapshot))});',
        label: '注入 AiyuNative 兼容层',
      );
    }

    final result = _eval(
      '__luanessRunSource(${jsonEncode(source)});',
      label: '执行 ${plugin.name}',
    );
    if (result != null && result.isError) {
      _runWaiters.remove(plugin.id);
      _pumpStop();
      throw Exception(result.stringResult);
    }
    // 脚本跑完了判「空闲」：连续 1.5 秒没有在途宿主调用，就认为这一轮结束。
    _idle?.cancel();
    _idle = Timer.periodic(const Duration(milliseconds: 400), (timer) {
      if (_inflight > 0) {
        _lastActivity = DateTime.now();
        return;
      }
      if (DateTime.now().difference(_lastActivity) >
          const Duration(milliseconds: 1500)) {
        timer.cancel();
        _idle = null;
        _finishRun();
      }
    });

    await waiter.future.timeout(const Duration(minutes: 3), onTimeout: () {
      _emit('stderr', '超过 3 分钟仍未结束，已判定失败');
    });
    _runWaiters.remove(plugin.id);
  }

  /// 在扩展的全局作用域里调一个具名函数，等它的返回值。
  ///
  /// 爱语的「指令」就是一个全局函数（`instructions[].handler`），
  /// 所以只要把入口跑一遍、再按名字调它即可。返回值靠 `invoke_result`
  /// 通道回灌：同步函数立即回，async 函数等它 resolve；超时按空值处理，
  /// 不让一条卡死的扩展把聊天流程拖住。
  Future<String> callHandler(
    InstalledPlugin plugin,
    String handler,
    List<String> args, {
    Duration timeout = const Duration(seconds: 30),
    bool keepPump = false,
  }) async {
    await start();
    if (_busy) throw StateError('扩展正在运行，指令暂不可用');
    _busy = true;
    _instructionMode = true;
    _pendingImages.clear();
    final completer = Completer<String>();
    _invokeWaiter = completer;
    try {
      _current[plugin.id] = plugin;
      _hosts[plugin.id] = await _loadHosts(plugin);
      final source = await _readEntry(plugin);

      _pumpStart();
      _lastActivity = DateTime.now();
      _eval('__luanessPrepare("aiyu-instruction");', label: '准备指令环境');

      if (engineFromName(plugin.engine) == PluginEngine.aiyu) {
        final manifest = await PluginInstaller.aiyuManifest(plugin);
        final declared = manifest['instructions'];
        if (declared is List) {
          final bucket = _aiyuInstructions.putIfAbsent(plugin.id, () => {});
          for (final item in declared) {
            if (item is! Map) continue;
            final pattern = (item['pattern'] ?? '').toString();
            if (pattern.isEmpty) continue;
            bucket[pattern] = Map<String, dynamic>.from(item);
          }
        }
        final snapshot = await _aiyuSnapshot(plugin);
        _eval(
          '__aiyuPrepare(${jsonEncode(jsonEncode(snapshot))});',
          label: '注入 AiyuNative 兼容层',
        );
      }

      final boot = _eval(
        '__luanessRunSource(${jsonEncode(source)});',
        label: '加载 ${plugin.name}',
      );
      if (boot != null && boot.isError) {
        throw Exception(boot.stringResult);
      }
      _eval(
        '__luanessInvoke(${jsonEncode(handler)}, ${jsonEncode(jsonEncode(args))});',
        label: '调用 $handler',
      );
      // 爱语那边是「乐观返回 + 串行队列」：handler 早就 return 了，真正的
      // 下载/写盘还在队列里跑。等队列清空再收工，否则运行时一销毁，
      // 后面那些活儿全丢（表现就是「下载成功但没有文件」）。
      await _aiyuDrain(timeout);
      if (kDebugMode && _pendingImages.isNotEmpty) {
        debugPrint('[luaness.jsvm] 指令附图 ${_pendingImages.length} 张');
      }
      return await completer.future.timeout(timeout, onTimeout: () {
        _emit('stderr', '[指令] $handler 超过 ${timeout.inSeconds}s 未返回');
        return '';
      });
    } finally {
      _busy = false;
      _instructionMode = false;
      _invokeWaiter = null;
      _idle?.cancel();
      _idle = null;
      if (!keepPump) _pumpStop();
      _runWaiters.remove(plugin.id);
    }
  }

  /// 等兼容层的串行队列清空（最多等 [limit]）。
  Future<void> _aiyuDrain(Duration limit) async {
    // 先让出一拍：handler 里的 `fire()` 是丢进 Promise 链的，微任务还没跑起来
    // 时队列看起来是空的，直接判空闲会把后面的下载/写盘/附图全漏掉。
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final deadline = DateTime.now().add(limit);
    var quiet = 0;
    while (DateTime.now().isBefore(deadline)) {
      final r = _eval('__aiyuPendingCount()');
      final n = int.tryParse((r?.stringResult ?? '0').trim()) ?? 0;
      if (n <= 0) {
        quiet++;
        if (quiet >= 3) return; // 连续三拍都空，才算真跑完
      } else {
        quiet = 0;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      _lastActivity = DateTime.now();
    }
  }

  /// 这条扩展声明了哪些指令（manifest + 运行期注册的合并结果）。
  ///
  /// 纯读操作，不需要起 JS 引擎，所以做成静态的：指令路由可以在
  /// 每条聊天消息上低成本地扫一遍所有扩展。
  static Future<List<Map<String, dynamic>>> instructionsOf(
    InstalledPlugin plugin,
  ) async {
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    void take(dynamic raw) {
      if (raw is! List) return;
      for (final item in raw) {
        if (item is! Map) continue;
        final spec = Map<String, dynamic>.from(item);
        final pattern = (spec['pattern'] ?? '').toString();
        if (pattern.isEmpty || !seen.add(pattern)) continue;
        out.add(spec);
      }
    }

    final manifest = await PluginInstaller.aiyuManifest(plugin);
    take(manifest['instructions']);
    take(await PluginKv.readRaw(plugin.id, _kAiyuInstructions));
    return out;
  }

  static const String _kAiyuInstructions = '__aiyu_instructions';

  Future<void> dispose() async {
    _pumpStop();
    _idle?.cancel();
    _idle = null;
    try {
      _runtime?.dispose();
    } catch (e) {
      debugPrint('[luaness.jsvm] dispose 失败：$e');
    }
    _runtime = null;
    _ready = false;
    onToast = null;
    if (!_logs.isClosed) await _logs.close();
    if (!_cards.isClosed) await _cards.close();
  }

  /// 宿主导入脚本。所有能力都挂在一个 `luaness` 全局对象上，
  /// 与旧 WebView 版本保持同一套名字，插件包不用改。
  static const String _bootstrap = r'''
(function () {
  'use strict';
  if (globalThis.__luanessBooted) return;
  globalThis.__luanessBooted = true;

  var pending = new Map();
  var seq = 0;

  function post(obj) { sendMessage('LuanessHost', JSON.stringify(obj)); }

  function call(op, payload) {
    return new Promise(function (resolve, reject) {
      var id = String(++seq);
      pending.set(id, { resolve: resolve, reject: reject });
      post({ id: id, op: op, payload: payload || {} });
    });
  }

  // 宿主回灌：result 是 JSON 字符串
  globalThis.__hostResolve = function (id, result) {
    var entry = pending.get(id);
    if (!entry) return;
    pending.delete(id);
    var data;
    try { data = JSON.parse(result); } catch (e) { data = { ok: false, error: '宿主返回无法解析' }; }
    if (data && data.ok === false) {
      var err = new Error(data.error || '调用失败');
      err.code = 'E_HOST';
      err.result = data;
      entry.reject(err);
    } else {
      entry.resolve(data);
    }
  };

  function jsonOut(value) {
    if (typeof value === 'string') return value;
    try { return JSON.stringify(value === undefined ? null : value); }
    catch (e) { return String(value); }
  }

  function buildApi(action) {
    var api = {
      http: {
        get: function (url, headers) {
          return call('http.get', { url: url, headers: headers || {} });
        },
        post: function (url, body, headers, contentType) {
          return call('http.post', {
            url: url, body: body, headers: headers || {},
            contentType: contentType || 'application/json'
          });
        }
      },
      storage: {
        get: function (key, dflt) {
          return call('storage.get', { key: key, default: dflt === undefined ? null : dflt })
            .then(function (r) { return r.value; });
        },
        set: function (key, value) { return call('storage.set', { key: key, value: value }); }
      },
      settings: {
        get: function (key, dflt) {
          return call('settings.get', { key: key, default: dflt === undefined ? null : dflt })
            .then(function (r) { return r.value; });
        },
        set: function (key, value) { return call('settings.set', { key: key, value: value }); },
        all: function () { return call('settings.all').then(function (r) { return r.value; }); }
      },
      secret: {
        get: function (key) { return call('secret.get', { key: key }).then(function (r) { return r.value; }); },
        set: function (key, value) { return call('secret.set', { key: key, value: value }); }
      },
      llmKey: function (provider) {
        return call('llm.key', { provider: provider }).then(function (r) { return r.value; });
      },
      file: {
        pick: function () { return call('file.pick'); },
        save: function (name, base64) { return call('file.save', { name: name, base64: base64 }); }
      },
      fs: {
        read: function (path) { return call('fs.read', { path: path }).then(function (r) { return r.text; }); },
        write: function (path, text) { return call('fs.write', { path: path, text: text }); },
        list: function () { return call('fs.list').then(function (r) { return r.entries; }); },
        remove: function (path) { return call('fs.remove', { path: path }); },
        exists: function (path) { return call('fs.exists', { path: path }).then(function (r) { return r.exists; }); }
      },
      chat: {
        current: function (limit) { return call('chat.read', { limit: limit }); },
        append: function (text) { return call('chat.append', { text: text }); }
      },
      prompt: {
        inject: function (text) { return call('prompt.inject', { text: text }); },
        clear: function () { return call('prompt.clear'); }
      },
      log: {
        info: function (m) { return call('log', { level: 'info', message: String(m) }); },
        warn: function (m) { return call('log', { level: 'warn', message: String(m) }); },
        error: function (m) { return call('log', { level: 'error', message: String(m) }); }
      },
      ui: {
        card: function (data) { return call('ui.card', data || {}); }
      },
      args: action || null,
      toast: function (m) { return call('toast', { message: String(m) }); },
      finish: function () { post({ op: 'done' }); }
    };
    // 工具模式：插件给 luaness.tools 赋值后，runtime 能取到它。
    Object.defineProperty(api, 'tools', {
      configurable: true,
      enumerable: true,
      set: function (v) { globalThis.LUANESS_TOOLS = v; },
      get: function () { return globalThis.LUANESS_TOOLS; }
    });
    return api;
  }

  function resetOptions() {
    globalThis.LUANESS_TOOLS = null;
  }

  globalThis.__luanessPrepare = function (action) {
    resetOptions();
    globalThis.luaness = buildApi(action);
    globalThis.__action = action || null;
  };

  // 直接在全局作用域执行插件源码（间接 eval，不用 Function 构造器）。
  globalThis.__luanessRunSource = function (source) {
    (0, eval)(source);
  };

  // ---- 工具调用 ----
  globalThis.__luanessToolPrepare = function (secretsJson, llmKeysJson, kvJson) {
    resetOptions();
    globalThis.luaness = buildApi(null);
    var secrets = {}, keys = {}, kv = {};
    try { secrets = JSON.parse(secretsJson || '{}') || {}; } catch (e) { secrets = {}; }
    try { keys = JSON.parse(llmKeysJson || '{}') || {}; } catch (e) { keys = {}; }
    try { kv = JSON.parse(kvJson || '{}') || {}; } catch (e) { kv = {}; }
    globalThis.luaness.secret.get = function (key) { return Promise.resolve(secrets[key] || null); };
    globalThis.luaness.llmKey = function (provider) { return Promise.resolve(keys[provider] || ''); };
    globalThis.luaness.storage.get = function (key, dflt) {
      if (Object.prototype.hasOwnProperty.call(kv, key)) return Promise.resolve(kv[key]);
      return Promise.resolve(dflt === undefined ? null : dflt);
    };
    globalThis.luaness.settings.get = globalThis.luaness.storage.get;
  };

  globalThis.__luanessToolRun = function (source, toolName, argsJson) {
    var done = false;
    function finish(result) {
      if (done) return;
      done = true;
      post({ op: 'tool_result', result: jsonOut(result) });
    }
    function fail(message) {
      if (done) return;
      done = true;
      post({ op: 'tool_result', error: String(message) });
    }
    try {
      (0, eval)(source);
    } catch (e) {
      return fail(e && e.message ? e.message : e), true;
    }
    var tools = globalThis.LUANESS_TOOLS;
    if (!tools || typeof tools !== 'object') {
      return fail('main.js 没有导出 luaness.tools'), true;
    }
    var fn = tools[toolName];
    if (typeof fn !== 'function') {
      return fail('缺工具：' + toolName + '（已导出：' + Object.keys(tools).join(',') + '）'), true;
    }
    var args = {};
    try { args = JSON.parse(argsJson || '{}'); } catch (e) { args = {}; }
    try {
      var out = fn(args);
      if (out && typeof out.then === 'function') {
        out.then(finish, function (e) { fail(e && e.message ? e.message : e); });
      } else {
        finish(out);
      }
    } catch (e) {
      fail(e && e.message ? e.message : e);
    }
    return true;
  };

  globalThis.luaness = buildApi(null);
  post({ op: 'booted' });
})();
''';

  /// 调扩展里的具名函数。
  ///
  /// 指令系统的 handler 是扩展包顶层声明的全局函数，参数是正则捕获组。
  /// 结果统一走消息通道回灌（`invoke_result`），这样同步/异步函数一套处理。
  static const String _invokeBootstrap = r'''
(function () {
  'use strict';
  if (globalThis.__luanessInvoke) return;

  function send(payload) {
    try {
      sendMessage('LuanessHost', JSON.stringify({ op: 'invoke_result', payload: payload }));
    } catch (e) {}
  }

  globalThis.__luanessInvoke = function (name, argsJson) {
    var args = [];
    try { args = JSON.parse(argsJson || '[]') || []; } catch (e) { args = []; }
    var fn = null;
    try { fn = globalThis[name]; } catch (e) { fn = null; }
    if (typeof fn !== 'function') {
      send({ error: 'handler 不存在：' + name });
      return;
    }
    var ret;
    try {
      ret = fn.apply(null, args);
    } catch (e) {
      send({ error: (e && e.message) ? e.message : String(e) });
      return;
    }
    if (ret && typeof ret.then === 'function') {
      ret.then(function (v) {
        send({ value: v === undefined || v === null ? '' : String(v) });
      }, function (e) {
        send({ error: (e && e.message) ? e.message : String(e) });
      });
      return;
    }
    send({ value: ret === undefined || ret === null ? '' : String(ret) });
  };
})();
''';

  /// 爱语模块兼容层。
  ///
  /// 那边的模块是按「同步原生调用」写的（`AiyuNative.getChatImageDir()` 直接返回字符串），
  /// 而我们的宿主通道是异步 Promise。所以这里做三层：
  ///   1. 启动时把能预先取到的数据整包灌进来（`__aiyuPrepare`），读操作直接命中内存；
  ///   2. 写操作「乐观返回 + 串行队列」，调用先后顺序与实际执行顺序一致；
  ///   3. 需要真结果的少数调用（同步 HTTP）明确返回错误，而不是假装成功。
  static const String _aiyuBootstrap = r'''
(function () {
  'use strict';
  if (globalThis.__aiyuBooted) return;
  globalThis.__aiyuBooted = true;

  var pending = new Map();
  var seq = 0;
  var ctx = {
    id: '', name: '', dir: '', dataDir: '', cacheDir: '', chatImageDir: '',
    sdkVersion: '', modelName: '', theme: 'light', injectPrompt: '',
    settings: {}, personas: [], currentPersonaId: '', chatHistory: [],
    floating: {}, fileCache: {}
  };

  function post(obj) { sendMessage('LuanessHost', JSON.stringify(obj)); }

  // 写操作：发出去就不等，但保持顺序（Promise 链串行）。
  var chain = Promise.resolve();
  var active = 0;
  function fire(op, payload) {
    chain = chain.then(function () {
      return new Promise(function (resolve) {
        active++;
        var id = String(++seq);
        pending.set(id, resolve);
        post({ id: id, op: op, payload: payload || {} });
      });
    }).catch(function () { /* 单条失败不阻断队列 */ });
    return chain;
  }

  // 宿主侧等指令跑完时用：还有多少条排队中的写操作。
  globalThis.__aiyuPendingCount = function () { return active; };

  globalThis.__aiyuResolve = function (id, result) {
    var fn = pending.get(id);
    if (!fn) return;
    pending.delete(id);
    active--;
    fn(result);
  };

  function ok(extra) {
    var out = { success: true };
    if (extra) for (var k in extra) out[k] = extra[k];
    return JSON.stringify(out);
  }
  function err(message) { return JSON.stringify({ error: String(message) }); }

  // 爱语的路径是绝对路径；我们只认识沙箱内的。把绝对路径折回相对路径。
  function toRelative(path) {
    var p = String(path || '').replace(/\\/g, '/').replace(/\/+/g, '/');
    var roots = [ctx.dataDir, ctx.cacheDir, ctx.chatImageDir, ctx.dir];
    for (var i = 0; i < roots.length; i++) {
      var root = String(roots[i] || '').replace(/\\/g, '/').replace(/\/+$/, '');
      if (root && p.indexOf(root + '/') === 0) {
        return p.substring(root.length + 1);
      }
    }
    return null;
  }

  function settingGet(key, dflt) {
    if (Object.prototype.hasOwnProperty.call(ctx.settings, key)) {
      return JSON.stringify({ success: true, value: ctx.settings[key] });
    }
    return JSON.stringify({ success: true, value: dflt === undefined ? '' : dflt });
  }

  function settingSet(key, value) {
    ctx.settings[String(key)] = value;
    fire('aiyu.setSetting', { key: String(key), value: value });
    return ok();
  }

  function fileWrite(path, content) {
    var rel = toRelative(path);
    if (rel === null) return err('path outside module sandbox');
    var text = String(content == null ? '' : content);
    // 同步 API 写完马上就要能读回来，所以缓存与目录清单当场更新。
    ctx.fileCache = ctx.fileCache || {};
    ctx.fileCache[rel] = text;
    ctx.dataFiles = ctx.dataFiles || [];
    if (ctx.dataFiles.indexOf(rel) < 0) ctx.dataFiles.push(rel);
    fire('fs.write', { path: rel, text: text });
    return ok({ path: path });
  }

  function fileRead(path) {
    var rel = toRelative(path);
    if (rel === null) return err('path outside module sandbox');
    // 同步读：只能读内存里的（启动预热 + 本进程写过的），未命中就明确报错，不假装成功。
    var cache = ctx.fileCache || {};
    if (Object.prototype.hasOwnProperty.call(cache, rel)) {
      return cache[rel];
    }
    return err('sync read not cached: ' + rel);
  }

  function download(url, savePath) {
    var rel = toRelative(savePath);
    if (rel === null) return err('path outside module sandbox');
    fire('aiyu.download', { url: String(url), path: rel });
    // 乐观返回：真实结果通过日志与「附加图片」的后续调用体现。
    return ok({ path: savePath, pending: true });
  }

  function httpSync(method, url, body, headers) {
    fire('aiyu.http', { method: method, url: String(url), body: body, headers: headers });
    return err('同步 HTTP 不可用：请在扩展里改用 luaness.http（异步）');
  }

  function build() {
    var api = {
      // ---- 基础 ----
      log: function (msg) {
        fire('aiyu.log', { message: String(msg == null ? '' : msg) });
        return true;
      },
      showToast: function (msg) {
        fire('toast', { message: String(msg == null ? '' : msg) });
        return true;
      },
      getModuleId: function () { return ctx.id; },
      getModuleSdkVersion: function () { return ctx.sdkVersion; },
      getModuleDir: function () { return ctx.dir; },
      getModuleDataDir: function () { return ctx.dataDir; },
      getModuleCacheDir: function () { return ctx.cacheDir; },
      getChatImageDir: function () { return ctx.chatImageDir; },
      getCurrentModelName: function () { return ctx.modelName; },
      getAppTheme: function () { return ctx.theme; },
      getCurrentPersonaId: function () { return ctx.currentPersonaId; },

      // ---- 模块设置 ----
      getModuleSetting: function (key, dflt) { return settingGet(key, dflt); },
      setModuleSetting: function (key, value) { return settingSet(key, value); },
      removeModuleSetting: function (key) {
        delete ctx.settings[String(key)];
        fire('aiyu.removeSetting', { key: String(key) });
        return ok();
      },

      // ---- 文件（限定在模块沙箱内）----
      readFile: function (path) { return fileRead(path); },
      writeFile: function (path, content) { return fileWrite(path, content); },
      readDataFile: function (name) { return fileRead(ctx.dataDir + '/' + name); },
      writeDataFile: function (name, content) {
        return fileWrite(ctx.dataDir + '/' + name, content);
      },
      listDataFiles: function () { return JSON.stringify(ctx.dataFiles || []); },
      listFiles: function () { return JSON.stringify(ctx.dataFiles || []); },
      fileExists: function (path) {
        var rel = toRelative(path);
        if (rel === null) return false;
        return (ctx.dataFiles || []).indexOf(rel) >= 0;
      },
      deleteFile: function (path) {
        var rel = toRelative(path);
        if (rel === null) return err('path outside module sandbox');
        fire('fs.remove', { path: rel });
        return ok();
      },
      copyFile: function (src, dst) {
        var a = toRelative(src), b = toRelative(dst);
        if (a === null || b === null) return err('path outside module sandbox');
        fire('aiyu.copy', { src: a, dst: b });
        return ok();
      },
      moveFile: function (src, dst) {
        var a = toRelative(src), b = toRelative(dst);
        if (a === null || b === null) return err('path outside module sandbox');
        fire('aiyu.move', { src: a, dst: b });
        return ok();
      },

      // ---- 网络 ----
      downloadFile: function (url, savePath) { return download(url, savePath); },
      httpGet: function (url, headers) { return httpSync('GET', url, null, headers); },
      httpPost: function (url, body, headers) { return httpSync('POST', url, body, headers); },

      // ---- 聊天 ----
      getChatHistory: function () { return JSON.stringify(ctx.chatHistory || []); },
      appendChatMessage: function (role, content) {
        fire('chat.append', { text: String(content == null ? '' : content), role: String(role || 'assistant') });
        return ok();
      },
      replaceLastAssistantContent: function (content) {
        fire('aiyu.replaceLast', { text: String(content == null ? '' : content) });
        return ok();
      },
      attachImageToLastAssistant: function (path) {
        fire('aiyu.attachImage', { path: String(path == null ? '' : path) });
        return ok();
      },

      // ---- 人设 ----
      getPersonaList: function () {
        return JSON.stringify({ personas: ctx.personas, current_id: ctx.currentPersonaId });
      },
      getPersonaSetting: function (key, dflt) { return settingGet('persona.' + key, dflt); },
      setPersonaSetting: function (key, value) { return settingSet('persona.' + key, value); },

      // ---- 提示词 ----
      getInjectPrompt: function () { return ctx.injectPrompt; },
      setInjectPrompt: function (text) {
        ctx.injectPrompt = String(text == null ? '' : text);
        fire('prompt.inject', { text: ctx.injectPrompt });
        return ok();
      },
      removeInjectPrompt: function () {
        ctx.injectPrompt = '';
        fire('prompt.clear', {});
        return ok();
      },

      // ---- 指令注册 ----
      registerInstruction: function (spec) {
        fire('aiyu.registerInstruction', { spec: spec });
        return ok();
      },
      unregisterInstruction: function (pattern) {
        fire('aiyu.unregisterInstruction', { pattern: String(pattern) });
        return ok();
      },
      unregisterAllInstructions: function () {
        fire('aiyu.unregisterAllInstructions', {});
        return ok();
      },

      // ---- 主题 ----
      setThemeOverride: function (key, value) {
        fire('aiyu.themeOverride', { key: String(key), value: String(value) });
        return ok();
      },
      getThemeOverride: function (key) {
        var bag = ctx.themeOverrides || {};
        return bag[String(key)] === undefined ? '' : String(bag[String(key)]);
      },
      removeThemeOverride: function (key) {
        fire('aiyu.removeThemeOverride', { key: String(key) });
        return ok();
      },

      // ---- 悬浮窗：能力未接线，统一回报「不支持」但不炸 ----
      isFloatingEnabled: function () { return false; },
      isFloatingPassthrough: function () { return false; },
      isShowOnStart: function () { return false; },
      isSurviveOnDestroy: function () { return false; },
      isKeepLastState: function () { return false; },
      isHideInService: function () { return false; },
      isPersistent: function () { return false; },
      showFloatingWindow: function () { return ok({ unsupported: 'floating_window' }); },
      hideFloatingWindow: function () { return ok(); },
      disableFloatingWindow: function () { return ok(); },
      updateFloatingWindow: function () { return ok(); },
      setFloatingPassthrough: function () { return ok(); },
      setShowOnStart: function () { return ok(); },
      setSurviveOnDestroy: function () { return ok(); },
      setKeepLastState: function () { return ok(); },
      setHideInService: function () { return ok(); },
      setPersistent: function () { return ok(); },

      // ---- 记忆：没有对应能力，明确返回不支持 ----
      addMemory: function () { return err('addMemory 暂不支持'); },
      getMemoryList: function () { return JSON.stringify([]); }
    };
    return api;
  }

  globalThis.__aiyuPrepare = function (snapshotJson) {
    var snap = {};
    try { snap = JSON.parse(snapshotJson) || {}; } catch (e) { snap = {}; }
    for (var key in ctx) {
      if (Object.prototype.hasOwnProperty.call(snap, key)) ctx[key] = snap[key];
    }
    ctx.fileCache = ctx.fileCache || {};
    globalThis.AiyuNative = build();
    return true;
  };
})();
''';
}