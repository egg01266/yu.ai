import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import '../llm/chat_api.dart';
import '../../state/settings_controller.dart';

/// 局域网 OpenAI 网关：把本机配置的模型以 OpenAI 兼容接口开放给同一
/// 局域网里的其它设备 / 工具。
///
/// 提供：
/// - `GET  /v1/models`
/// - `POST /v1/chat/completions`（支持 stream，支持多模态 content 数组）
///
/// 请求里的 `model` 会被忽略，实际使用本机当前选中的模型与密钥。
class LanGateway extends ChangeNotifier {
  LanGateway(this._settings);

  final SettingsController _settings;
  HttpServer? _server;
  bool _running = false;
  String _error = '';
  String _lanIp = '';
  int _port = 0;

  bool get running => _running;
  String get error => _error;
  int get port => _port;

  /// 本机在局域网里的地址；没连 Wi-Fi 时为空。
  String get lanIp => _lanIp;

  /// 给别的设备填的接口地址。
  String get baseUrl => _lanIp.isEmpty ? '' : 'http://$_lanIp:$_port/v1';

  /// 网关是否已经按这个参数在跑。
  bool matches({required int port, required bool on}) =>
      _running == on && (!on || _port == port);

  Future<void> apply({required bool on, required int port}) async {
    if (on && _running && _port != port) await stop();
    if (on == _running) return;
    if (on) {
      await start(port: port);
    } else {
      await stop();
    }
  }

  Future<void> start({required int port}) async {
    if (_running) return;
    _error = '';
    try {
      await _refreshLanIp();
      final server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      _server = server;
      _port = port;
      _running = true;
      notifyListeners();
      server.listen(
        (req) => unawaited(_handle(req)),
        onError: (Object e) {
          _error = '网关出错：$e';
          notifyListeners();
        },
        onDone: () {
          _running = false;
          _server = null;
          notifyListeners();
        },
        cancelOnError: true,
      );
    } catch (e) {
      _error = '网关启动失败（端口 $port 可能被占用）：$e';
      _running = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _running = false;
    if (server != null) await server.close(force: true);
    notifyListeners();
  }

  Future<void> _refreshLanIp() async {
    try {
      final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final nic in list) {
        for (final addr in nic.addresses) {
          if (addr.isLoopback || addr.address.isEmpty) continue;
          _lanIp = addr.address;
          return;
        }
      }
    } catch (_) {}
    _lanIp = '';
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final key = _settings.config.gatewayKey.trim();
      if (key.isNotEmpty) {
        final auth = (req.headers.value('authorization') ?? '').trim();
        if (auth != 'Bearer $key') {
          await _json(res, 401, const {
            'error': {'message': 'Invalid API key', 'type': 'invalid_request_error'},
          });
        }
      }
      final path = req.uri.path.replaceFirst(RegExp(r'^/v1'), '');
      if (req.method == 'GET' && (path == '/models' || req.uri.path == '/v1/models')) {
        final model = _settings.activeProfile.model;
        await _json(res, 200, {
          'object': 'list',
          'data': [
            {'id': model, 'object': 'model', 'owned_by': 'yu.ai'},
          ],
        });
      }
      if (req.method == 'POST' &&
          (path == '/chat/completions' || req.uri.path == '/v1/chat/completions')) {
        await _chat(req, res);
      }
      await _json(res, 404, const {
        'error': {'message': 'Not found', 'type': 'invalid_request_error'},
      });
    } catch (e) {
      // 客户端中途断开时写入会抛异常，这里不用再回包。
      try {
        await _json(res, 500, {
          'error': {'message': '$e', 'type': 'server_error'},
        });
      } catch (_) {}
    }
  }

  Future<void> _chat(HttpRequest req, HttpResponse res) async {
    if (!_settings.isConfigured) {
      await _json(res, 503, const {
        'error': {'message': '手机上的 yu.ai 还没有配置模型与密钥', 'type': 'server_error'},
      });
    }
    final raw = await utf8.decoder.bind(req).join();
    Map<String, dynamic> body = const {};
    try {
      final obj = jsonDecode(raw.isEmpty ? '{}' : raw);
      body = obj is Map ? obj.cast<String, dynamic>() : const {};
    } catch (_) {
      await _json(res, 400, const {
        'error': {'message': '请求体不是合法 JSON', 'type': 'invalid_request_error'},
      });
    }

    // 只保留对话需要的字段，content 的字符串 / 分段数组两种写法都认。
    final messages = <Map<String, dynamic>>[];
    final rawMessages = body['messages'];
    if (rawMessages is List) {
      for (final m in rawMessages.whereType<Map>()) {
        final msg = <String, dynamic>{};
        for (final k in const ['role', 'content', 'tool_calls', 'tool_call_id', 'name']) {
          if (m.containsKey(k)) msg[k] = m[k];
        }
        if (msg['content'] is String) {
          msg['content'] = _cleanText(msg['content'] as String);
        }
        messages.add(msg);
      }
    }
    // 平台普遍要求首条是 system、相邻消息角色交替；这里做一次整理。
    final turns = _normalize(messages);
    if (turns.isEmpty) {
      await _json(res, 400, const {
        'error': {'message': 'messages 不能为空', 'type': 'invalid_request_error'},
      });
    }

    final stream = body['stream'] == true;
    final api = _settings.buildApi();
    final cancel = CancelToken();
    var disconnected = false;
    // 对方中途断开就不再往上游要内容。
    unawaited(res.done.then((_) {
      disconnected = true;
      cancel.cancel();
    }));

    final model = _settings.activeProfile.model;
    final id = 'chatcmpl-${DateTime.now().millisecondsSinceEpoch}';
    final created = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    if (stream) {
      res.headers.contentType =
          ContentType('text', 'event-stream', charset: 'utf-8');
      res.headers.set('Cache-Control', 'no-cache');
      res.bufferOutput = false;
      void send(Map<String, dynamic> delta, String? finish) {
        if (disconnected) return;
        res.write('data: ${jsonEncode({
              'id': id,
              'object': 'chat.completion.chunk',
              'created': created,
              'model': model,
              'choices': [
                {'index': 0, 'delta': delta, 'finish_reason': finish},
              ],
            })}\n\n');
        unawaited(res.flush().catchError((_) {}));
      }

      send(const {'role': 'assistant', 'content': ''}, null);
      final turn = await api.chat(
        turns,
        cancelToken: cancel,
        onChunk: (c) {
          if (!c.reasoning) send({'content': c.text}, null);
        },
      );
      if (!turn.toolCalls.isEmpty) {
        send(const {'content': '\n[模型请求调用外部工具，局域网网关不执行工具]'}, null);
      }
      send(const {}, 'stop');
      if (!disconnected) {
        res.write('data: [DONE]\n\n');
        await res.close();
      }
      return;
    }

    final turn = await api.chat(turns, cancelToken: cancel);
    var text = turn.text;
    if (text.isEmpty && turn.toolCalls.isNotEmpty) {
      text = '[模型请求调用工具：${turn.toolCalls.map((e) => e.name).join('、')}]';
    }
    var inChars = 0;
    for (final m in turns) {
      inChars += contentText(m['content']).length;
    }
    await _json(res, 200, {
      'id': id,
      'object': 'chat.completion',
      'created': created,
      'model': model,
      'choices': [
        {
          'index': 0,
          'message': {'role': 'assistant', 'content': text},
          'finish_reason': 'stop',
        },
      ],
      'usage': {
        'prompt_tokens': (inChars / 1.5).round(),
        'completion_tokens': (text.length / 1.5).round(),
        'total_tokens': ((inChars + text.length) / 1.5).round(),
      },
    });
  }

  /// 合并相邻的同角色消息，保证首条不是助手（多数服务端对此有要求）。
  static List<Map<String, dynamic>> _normalize(
      List<Map<String, dynamic>> messages) {
    final out = <Map<String, dynamic>>[];
    for (final m in messages) {
      var role = (m['role'] ?? 'user').toString();
      if (role == 'function') role = 'tool';
      if (!const ['system', 'user', 'assistant', 'tool'].contains(role)) {
        role = 'user';
      }
      final next = Map<String, dynamic>.from(m)..['role'] = role;
      final mergeable = role == 'user' ||
          (role == 'assistant' && m['tool_calls'] is! List);
      if (mergeable &&
          out.isNotEmpty &&
          out.last['role'] == role &&
          out.last['tool_calls'] is! List) {
        final merged = <Map<String, dynamic>>[
          for (final p in _partsOf(out.last['content'])) p,
          for (final p in _partsOf(next['content'])) p,
        ];
        out.last['content'] = merged.length == 1 && merged.first['type'] == 'text'
            ? merged.first['text']
            : merged;
        continue;
      }
      out.add(next);
    }
    if (out.isNotEmpty && out.first['role'] == 'assistant') {
      out.insert(0, {'role': 'user', 'content': '继续'});
    }
    return out;
  }

  static List<Map<String, dynamic>> _partsOf(dynamic content) {
    if (content is List) {
      return [
        for (final p in content.whereType<Map>())
          Map<String, dynamic>.from(p),
      ];
    }
    final t = contentText(content);
    return [
      {'type': 'text', 'text': t},
    ];
  }

  static String _cleanText(String s) =>
      s.codeUnits.any((c) => c == 0) ? s.replaceAll('\u0000', '') : s;

  Future<void> _json(HttpResponse res, int code, Object body) async {
    res.statusCode = code;
    res.headers.contentType =
        ContentType('application', 'json', charset: 'utf-8');
    res.write(jsonEncode(body));
    await res.close();
  }
}
