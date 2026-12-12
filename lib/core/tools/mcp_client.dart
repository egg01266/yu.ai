import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 一台 MCP 服务器（streamable HTTP，JSON-RPC 2.0）。
class McpServer {
  final String name;
  final String url;
  final String token;

  const McpServer({required this.name, required this.url, this.token = ''});

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'token': token};

  factory McpServer.fromJson(Map<String, dynamic> m) => McpServer(
        name: (m['name'] ?? '').toString(),
        url: (m['url'] ?? '').toString(),
        token: (m['token'] ?? '').toString(),
      );
}

/// 极简 MCP 客户端：initialize → tools/list → tools/call。
class McpClient {
  McpClient(this.server);

  final McpServer server;
  final http.Client _http = http.Client();
  int _id = 0;

  /// 部分服务端在 initialize 之后要求每次请求都带回会话 id。
  String _sessionId = '';

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        if (server.token.isNotEmpty) 'Authorization': 'Bearer ${server.token}',
        if (_sessionId.isNotEmpty) 'Mcp-Session-Id': _sessionId,
      };

  Future<Map<String, dynamic>> _post(String method,
      [Map<String, dynamic>? params]) async {
    _id += 1;
    final resp = await _http
        .post(
          Uri.parse(server.url),
          headers: _headers,
          body: jsonEncode({
            'jsonrpc': '2.0',
            'id': _id,
            'method': method,
            if (params != null) 'params': params,
          }),
        )
        .timeout(const Duration(seconds: 30));
    final sid = resp.headers['mcp-session-id'];
    if (sid != null && sid.isNotEmpty) _sessionId = sid;
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw Exception('没有访问权限（HTTP ${resp.statusCode}），请检查令牌');
    }
    if (resp.statusCode >= 400) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final body = utf8.decode(resp.bodyBytes);
    // streamable HTTP 可能回 SSE（data: {...}），这里挑出带结果的那条。
    Map<String, dynamic>? parsed;
    try {
      final obj = jsonDecode(body);
      if (obj is Map) parsed = obj.cast<String, dynamic>();
    } catch (_) {
      parsed = null;
    }
    if (parsed == null) {
      for (final line in const LineSplitter().convert(body)) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty) continue;
        try {
          final obj = jsonDecode(data);
          if (obj is Map) parsed = obj.cast<String, dynamic>();
        } catch (_) {}
      }
    }
    if (parsed == null) throw Exception('服务端返回了无法解析的内容');
    return parsed;
  }

  Future<void> initialize() async {
    await _post('initialize', {
      'protocolVersion': '2024-11-05',
      'capabilities': const <String, dynamic>{},
      'clientInfo': {'name': 'yu.ai', 'version': '2.0.0'},
    });
    // notifications 不该有响应；有些实现仍会回包或报错，都无所谓。
    try {
      await _http
          .post(
            Uri.parse(server.url),
            headers: _headers,
            body: jsonEncode({
              'jsonrpc': '2.0',
              'method': 'notifications/initialized',
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> listTools() async {
    final resp = await _post('tools/list');
    final result = resp['result'];
    if (result is Map && result['tools'] is List) {
      return (result['tools'] as List)
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    final error = resp['error'];
    if (error is Map) throw Exception('${error['message'] ?? error}');
    return const [];
  }

  /// 调用工具，返回给模型看的文本。
  Future<String> callTool(String name, Map<String, dynamic> args) async {
    final resp = await _post('tools/call', {'name': name, 'arguments': args});
    final error = resp['error'];
    if (error is Map) throw Exception('${error['message'] ?? error}');
    final result = resp['result'];
    if (result is Map) {
      final content = result['content'];
      if (content is List) {
        final out = StringBuffer();
        for (final item in content.whereType<Map>()) {
          if (item['type'] == 'text' && item['text'] is String) {
            if (out.isNotEmpty) out.write('\n');
            out.write(item['text']);
          }
        }
        if (out.isNotEmpty) {
          // isError 为 true 表示工具自己报错，原样交给模型。
          return result['isError'] == true ? '工具执行出错：$out' : out.toString();
        }
      }
    }
    return const JsonEncoder.withIndent('  ').convert(result ?? {});
  }

  void close() => _http.close();
}

/// 已保存的 MCP 服务器列表（与「扩展 → MCP」页共用同一份存储）。
class McpServerStore {
  McpServerStore._();

  static const prefsKey = 'mcp_servers';

  static Future<List<McpServer>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return [
        for (final item in data.whereType<Map>())
          McpServer.fromJson(item.cast<String, dynamic>()),
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// 一个可以让模型调用的工具。
class AgentTool {
  final String name;
  final String description;
  final Map<String, dynamic> parameters;

  /// 模型给了参数后，由这里真正执行并返回文本结果。
  final Future<String> Function(Map<String, dynamic> args) run;

  const AgentTool({
    required this.name,
    required this.description,
    required this.parameters,
    required this.run,
  });

  Map<String, dynamic> toOpenAi() => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': parameters,
        },
      };
}

/// 收集本次请求可用的工具：MCP 服务器提供的 + 插件声明的。
///
/// MCP 工具名可能带点、斜杠，也不保证跨服务器不重名，所以对模型统一
/// 暴露成 `m<序号>_<清洗后的名字>`，内部再映射回去。
class AgentToolkit {
  AgentToolkit._(this._tools);

  final Map<String, AgentTool> _tools;

  bool get isEmpty => _tools.isEmpty;
  bool get isNotEmpty => _tools.isNotEmpty;

  List<Map<String, dynamic>> toOpenAi() =>
      [for (final t in _tools.values) t.toOpenAi()];

  /// 临时缓存各服务器的工具列表，避免每发一条消息都逐台握手。
  static final Map<String, DateTime> _listedAt = {};
  static final Map<String, List<Map<String, dynamic>>> _listed = {};

  static Future<AgentToolkit> collect({
    required List<McpServer> servers,
    bool mcpEnabled = true,
    List<AgentTool> extra = const [],
  }) async {
    final tools = <String, AgentTool>{};
    for (final t in extra) {
      tools[t.name] = t;
    }
    if (mcpEnabled) {
      var index = 0;
      for (final server in servers) {
        final url = server.url.trim();
        if (url.isEmpty) continue;
        final i = index++;
        List<Map<String, dynamic>> list;
        final cached = _listed[url];
        final at = _listedAt[url];
        if (cached != null &&
            at != null &&
            DateTime.now().difference(at) < const Duration(minutes: 5)) {
          list = cached;
        } else {
          final client = McpClient(server);
          try {
            await client.initialize();
            list = await client.listTools();
            _listed[url] = list;
            _listedAt[url] = DateTime.now();
          } catch (e) {
            debugPrint('[mcp] ${server.name} 获取工具失败：$e');
            list = const [];
          } finally {
            client.close();
          }
        }
        for (final t in list) {
          final rawName = (t['name'] ?? '').toString().trim();
          if (rawName.isEmpty) continue;
          final safe = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
          final exposed = 'm${i}_$safe';
          if (exposed.length > 64) continue;
          tools[exposed] = AgentTool(
            name: exposed,
            description: '[${server.name}] ${(t['description'] ?? '').toString()}',
            parameters: t['inputSchema'] is Map
                ? Map<String, dynamic>.from(t['inputSchema'] as Map)
                : const {'type': 'object', 'properties': <String, dynamic>{}},
            run: (args) => _callMcp(server, rawName, args),
          );
        }
      }
    }
    return AgentToolkit._(tools);
  }

  static Future<String> _callMcp(
      McpServer server, String name, Map<String, dynamic> args) async {
    final client = McpClient(server);
    try {
      await client.initialize();
      return await client.callTool(name, args);
    } finally {
      client.close();
    }
  }

  AgentTool? operator [](String name) => _tools[name];
}
