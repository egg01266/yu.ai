import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'api_profile.dart';

class ChatApiException implements Exception {
  final String message;
  ChatApiException(this.message);
  @override
  String toString() => message;
}

/// 一段增量输出。[reasoning] 为 true 表示这是思考过程，不是正文。
class ChatChunk {
  final String text;
  final bool reasoning;
  const ChatChunk(this.text, {this.reasoning = false});
}

/// 模型发起的一次工具调用（function calling）。
class ToolCall {
  final String id;
  final String name;
  /// 参数原文（JSON 字符串，模型没给时为空串）。
  final String arguments;

  const ToolCall({required this.id, required this.name, required this.arguments});

  /// 解析后的参数；不是合法 JSON 对象时返回空 Map。
  Map<String, dynamic> get args {
    try {
      final v = jsonDecode(arguments.isEmpty ? '{}' : arguments);
      if (v is Map) return Map<String, dynamic>.from(v);
    } catch (_) {}
    return const <String, dynamic>{};
  }
}

/// 一次请求的完整结果：正文、思考过程与待执行的工具调用。
class ChatTurn {
  final String text;
  final String reasoning;
  final List<ToolCall> toolCalls;

  const ChatTurn({
    required this.text,
    required this.reasoning,
    this.toolCalls = const [],
  });
}

/// 单次请求的接入参数。
class LlmRequest {
  const LlmRequest({
    required this.profile,
    required this.apiKey,
    this.thinkingLevel = 'auto',
    this.disableTimeout = false,
    this.enableThinking = false,
    this.proxyEnabled = false,
    this.proxyHost = '',
    this.proxyPort = '',
    this.extra = const {},
  });

  final ApiProfile profile;
  final String apiKey;
  final String thinkingLevel;
  final bool disableTimeout;
  final bool enableThinking;
  final bool proxyEnabled;
  final String proxyHost;
  final String proxyPort;

  /// 自定义请求参数：浅合并进请求体，同名键以这里为准。
  final Map<String, dynamic> extra;
}

/// 取出消息里的纯文本（content 可能是字符串，也可能是多模态分段数组）。
String contentText(Object? content) {
  if (content is String) return content;
  if (content is List) {
    final out = StringBuffer();
    for (final part in content) {
      if (part is Map && part['type'] == 'text' && part['text'] is String) {
        out.write(part['text']);
      }
    }
    return out.toString();
  }
  return '';
}

class _ToolAcc {
  String id = '';
  String name = '';
  final StringBuffer args = StringBuffer();
  ToolCall toCall() => ToolCall(
        id: id.isEmpty ? 'call_${name.hashCode.toRadixString(16)}' : id,
        name: name,
        arguments: args.toString(),
      );
}

/// 双协议对话客户端：OpenAI 兼容 + Anthropic Messages。
///
/// 消息统一用 OpenAI 的写法（content 为字符串或分段数组；助手消息可带
/// `tool_calls`；工具结果用 `role: tool`），发往 Anthropic 时再转换。
class ChatApi {
  ChatApi(this.request);

  final LlmRequest request;

  ApiProfile get profile => request.profile;

  Dio _dio() {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout:
          request.disableTimeout ? null : const Duration(minutes: 3),
      headers: {
        'Content-Type': 'application/json',
        // 流式解析按纯文本读，避免服务端压缩导致 SSE 无法按行切分。
        'Accept-Encoding': 'identity',
      },
    ));

    if (profile.protocol == ApiProtocol.anthropic) {
      dio.options.headers['x-api-key'] = request.apiKey;
      dio.options.headers['anthropic-version'] = '2023-06-01';
      dio.options.headers['Accept'] = 'text/event-stream';
    } else {
      if (request.apiKey.isNotEmpty) {
        dio.options.headers['Authorization'] = 'Bearer ${request.apiKey}';
      }
      dio.options.headers['Accept'] = 'text/event-stream';
    }

    if (request.proxyEnabled && request.proxyHost.isNotEmpty) {
      final port = request.proxyPort.isEmpty ? '' : ':${request.proxyPort}';
      final proxy = 'http://${request.proxyHost}$port';
      final client = HttpClient();
      client.findProxy = (uri) => 'PROXY $proxy';
      client.badCertificateCallback = (cert, host, port) => true;
      dio.httpClientAdapter = IOHttpClientAdapter()
        ..createHttpClient = () => client;
    }
    return dio;
  }

  void _validate() {
    if (profile.chatUrl.isEmpty) throw ChatApiException('请先填写 API 地址');
    if (request.apiKey.isEmpty) throw ChatApiException('请先填写 API Key');
    if (profile.model.trim().isEmpty) throw ChatApiException('请先填写模型名称');
  }

  /// 流式输出（只要文字增量）。服务端忽略 stream 参数时自动回退成整段返回。
  Stream<ChatChunk> stream(
    List<Map<String, String>> messages, {
    CancelToken? cancelToken,
  }) {
    final ctrl = StreamController<ChatChunk>();
    var done = false;
    void finish() {
      if (done) return;
      done = true;
      unawaited(ctrl.close());
    }

    ctrl.onListen = () {
      chat(messages, cancelToken: cancelToken, onChunk: (c) {
        if (!done) ctrl.add(c);
      }).then((_) => finish(), onError: (Object e, StackTrace s) {
        if (done) return;
        ctrl.addError(e, s);
        finish();
      });
    };
    ctrl.onCancel = () {
      done = true;
      unawaited(ctrl.close());
    };
    return ctrl.stream;
  }

  /// 发起一次对话：边收边通过 [onChunk] 回调增量，结束后返回完整结果。
  ///
  /// [tools] 是 OpenAI 写法的工具定义；模型决定调用工具时，结果放在
  /// [ChatTurn.toolCalls]，由调用方执行后把 `role: tool` 消息补进来再问一轮。
  Future<ChatTurn> chat(
    List<Map<String, dynamic>> messages, {
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
    void Function(ChatChunk chunk)? onChunk,
  }) async {
    _validate();
    final isAnthropic = profile.protocol == ApiProtocol.anthropic;
    final body = isAnthropic
        ? _anthropicBody(messages, stream: true, tools: tools)
        : _openAiBody(messages, stream: true, tools: tools);

    Response<ResponseBody> resp;
    try {
      resp = await _dio().post<ResponseBody>(
        profile.chatUrl,
        data: body,
        options: Options(responseType: ResponseType.stream),
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      throw ChatApiException(_describe(e));
    }

    final raw = StringBuffer();
    // 服务端可能直接回整段 JSON（不是流），这里先收集原文，流式解析失败时兜底。
    final lines = (resp.data?.stream ?? const Stream<List<int>>.empty())
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final text = StringBuffer();
    final reasoning = StringBuffer();
    final toolAcc = <int, _ToolAcc>{};
    var sawData = false;

    void emit(ChatChunk c) {
      if (c.text.isEmpty) return;
      onChunk?.call(c);
    }

    try {
      await for (final line in lines) {
        final t = line.trim();
        if (t.isEmpty) continue;
        raw.writeln(t);
        if (!t.startsWith('data:')) continue;
        final payload = t.substring(5).trim();
        if (payload == '[DONE]') break;
        if (payload.isEmpty) continue;
        sawData = true;
        try {
          if (isAnthropic) {
            _readAnthropicEvent(payload, text, reasoning, toolAcc, emit);
          } else {
            _readOpenAiEvent(payload, text, reasoning, toolAcc, emit);
          }
        } on ChatApiException {
          rethrow;
        } catch (_) {
          // 半包/心跳行，忽略。
        }
      }
    } on DioException catch (e) {
      throw ChatApiException(_describe(e));
    }

    final calls = [for (final k in toolAcc.keys.toList()..sort()) toolAcc[k]!.toCall()];
    if (!sawData) {
      // 服务端没按流式返回，整段 JSON 兜底。
      final whole = isAnthropic
          ? _anthropicPlain(raw.toString(), text, reasoning, calls)
          : _openAiPlain(raw.toString(), text, reasoning, calls);
      if (!whole) throw ChatApiException('服务端未返回内容');
    } else if (text.isEmpty && reasoning.isEmpty && calls.isEmpty) {
      throw ChatApiException('服务端未返回内容');
    }
    return ChatTurn(
      text: text.toString(),
      reasoning: reasoning.toString(),
      toolCalls: calls,
    );
  }

  /// 非流式，用于「测试连接」。
  Future<String> complete(List<Map<String, String>> messages) async {
    final turn = await chat(messages);
    if (turn.text.trim().isEmpty && turn.toolCalls.isNotEmpty) {
      return '[请求调用工具：${turn.toolCalls.map((e) => e.name).join('、')}]';
    }
    return turn.text;
  }

  Future<void> testConnection() async {
    await complete(const [
      {'role': 'user', 'content': 'ping'},
    ]);
  }

  // ---- 请求体 ----

  Map<String, dynamic> _openAiBody(
    List<Map<String, dynamic>> messages, {
    required bool stream,
    List<Map<String, dynamic>>? tools,
  }) {
    final body = <String, dynamic>{
      'model': profile.model,
      'messages': messages,
      'stream': stream,
    };
    if (tools != null && tools.isNotEmpty) body['tools'] = tools;
    final effort = effortFor(
      baseUrl: profile.baseUrl,
      model: profile.model,
      level: request.thinkingLevel,
    );
    if (effort != null) body['reasoning_effort'] = effort;
    if (request.enableThinking) body['enable_thinking'] = true;
    if (request.extra.isNotEmpty) body.addAll(request.extra);
    return body;
  }

  /// 把 OpenAI 写法的消息转成 Anthropic Messages 的请求体。
  Map<String, dynamic> _anthropicBody(
    List<Map<String, dynamic>> messages, {
    required bool stream,
    List<Map<String, dynamic>>? tools,
  }) {
    final systems = <String>[];
    // 每一轮：role + 内容块列表。相邻同角色的轮次合并。
    final turns = <Map<String, dynamic>>[];
    final blocksOf = <List<Map<String, dynamic>>>[];

    void push(String role, List<Map<String, dynamic>> blocks) {
      if (blocks.isEmpty) return;
      if (turns.isNotEmpty && turns.last['role'] == role) {
        blocksOf.last.addAll(blocks);
      } else {
        turns.add({'role': role});
        blocksOf.add(blocks);
      }
    }

    for (final m in messages) {
      final role = m['role'] ?? 'user';
      final content = m['content'];
      if (role == 'system') {
        final t = contentText(content);
        if (t.isNotEmpty) systems.add(t);
        continue;
      }
      if (role == 'tool') {
        push('user', [
          {
            'type': 'tool_result',
            'tool_use_id': (m['tool_call_id'] ?? '').toString(),
            'content': contentText(content),
          },
        ]);
        continue;
      }
      final toolCalls = m['tool_calls'];
      if (role == 'assistant' && toolCalls is List) {
        final blocks = <Map<String, dynamic>>[];
        final t = contentText(content);
        if (t.isNotEmpty) blocks.add({'type': 'text', 'text': t});
        for (final tc in toolCalls.whereType<Map>()) {
          final fn = (tc['function'] as Map?) ?? const {};
          Map<String, dynamic> input;
          try {
            final parsed = jsonDecode((fn['arguments'] ?? '{}').toString());
            input = parsed is Map ? Map<String, dynamic>.from(parsed) : const {};
          } catch (_) {
            input = const {};
          }
          blocks.add({
            'type': 'tool_use',
            'id': (tc['id'] ?? '').toString(),
            'name': (fn['name'] ?? '').toString(),
            'input': input,
          });
        }
        push('assistant', blocks);
        continue;
      }
      final mapped = role == 'assistant' ? 'assistant' : 'user';
      if (content is List) {
        push(mapped, [
          for (final part in content.whereType<Map>()) _anthropicPart(part),
        ]);
      } else {
        push(mapped, [
          {'type': 'text', 'text': contentText(content)},
        ]);
      }
    }

    if (turns.isEmpty) {
      turns.add({'role': 'user'});
      blocksOf.add([
        {'type': 'text', 'text': '你好'},
      ]);
    }
    if (turns.first['role'] == 'assistant') {
      turns.insert(0, {'role': 'user'});
      blocksOf.insert(0, [
        {'type': 'text', 'text': '继续'},
      ]);
    }
    for (var i = 0; i < turns.length; i++) {
      final blocks = blocksOf[i];
      turns[i]['content'] = blocks.length == 1 && blocks.first['type'] == 'text'
          ? blocks.first['text']
          : blocks;
    }

    final body = <String, dynamic>{
      'model': profile.model,
      'max_tokens': 4096,
      'messages': turns,
      'stream': stream,
    };
    if (systems.isNotEmpty) body['system'] = systems.join('\n\n');
    if (tools != null && tools.isNotEmpty) {
      body['tools'] = [
        for (final t in tools)
          if (t['function'] is Map)
            {
              'name': (t['function']['name'] ?? '').toString(),
              'description': (t['function']['description'] ?? '').toString(),
              'input_schema': t['function']['parameters'] ??
                  const {'type': 'object', 'properties': <String, dynamic>{}},
            },
      ];
    }
    if (request.extra.isNotEmpty) body.addAll(request.extra);
    return body;
  }

  /// OpenAI 的分段内容 → Anthropic 内容块（图片转成 base64 image 块）。
  Map<String, dynamic> _anthropicPart(Map part) {
    final type = part['type']?.toString();
    if (type == 'image_url') {
      final raw = part['image_url'];
      final url = raw is Map ? (raw['url'] ?? '').toString() : raw.toString();
      final data = splitDataUrl(url);
      if (data != null) {
        return {
          'type': 'image',
          'source': {'type': 'base64', 'media_type': data.$1, 'data': data.$2},
        };
      }
      return {'type': 'text', 'text': '[图片]'};
    }
    return {'type': 'text', 'text': (part['text'] ?? '').toString()};
  }

  // ---- SSE 解析 ----

  void _readOpenAiEvent(
    String payload,
    StringBuffer text,
    StringBuffer reasoning,
    Map<int, _ToolAcc> toolAcc,
    void Function(ChatChunk) emit,
  ) {
    final obj = jsonDecode(payload);
    if (obj is! Map) return;
    final err = obj['error'];
    if (err is Map && err['message'] is String) {
      throw ChatApiException(err['message'].toString());
    }
    final choices = obj['choices'];
    if (choices is! List) return;
    for (final choice in choices.whereType<Map>()) {
      final delta = choice['delta'];
      if (delta is! Map) continue;
      final content = delta['content'];
      final piece = content is String ? content : contentText(content);
      if (piece.isNotEmpty) {
        text.write(piece);
        emit(ChatChunk(piece));
      }
      final think = delta['reasoning_content'] ?? delta['reasoning'];
      if (think is String && think.isNotEmpty) {
        reasoning.write(think);
        emit(ChatChunk(think, reasoning: true));
      }
      final calls = delta['tool_calls'];
      if (calls is List) {
        for (final c in calls.whereType<Map>()) {
          final idx = (c['index'] as num?)?.toInt() ?? toolAcc.length;
          final acc = toolAcc.putIfAbsent(idx, _ToolAcc.new);
          if ((c['id'] ?? '').toString().isNotEmpty) {
            acc.id = c['id'].toString();
          }
          final fn = c['function'];
          if (fn is Map) {
            if ((fn['name'] ?? '').toString().isNotEmpty) {
              acc.name = fn['name'].toString();
            }
            acc.args.write((fn['arguments'] ?? '').toString());
          }
        }
      }
    }
  }

  void _readAnthropicEvent(
    String payload,
    StringBuffer text,
    StringBuffer reasoning,
    Map<int, _ToolAcc> toolAcc,
    void Function(ChatChunk) emit,
  ) {
    final obj = jsonDecode(payload);
    if (obj is! Map) return;
    final type = obj['type']?.toString();
    if (type == 'error') {
      final err = obj['error'];
      if (err is Map && err['message'] is String) {
        throw ChatApiException(err['message'].toString());
      }
    }
    final index = (obj['index'] as num?)?.toInt() ?? 0;
    if (type == 'content_block_start') {
      final block = obj['content_block'];
      if (block is Map) {
        if (block['type'] == 'tool_use') {
          final acc = toolAcc.putIfAbsent(index, _ToolAcc.new);
          acc.id = (block['id'] ?? '').toString();
          acc.name = (block['name'] ?? '').toString();
        } else if (block['type'] == 'text') {
          final t = (block['text'] ?? '').toString();
          if (t.isNotEmpty) {
            text.write(t);
            emit(ChatChunk(t));
          }
        }
      }
    } else if (type == 'content_block_delta') {
      final delta = obj['delta'];
      if (delta is Map) {
        final t = delta['type']?.toString();
        if (t == 'text_delta' && delta['text'] is String) {
          text.write(delta['text']);
          emit(ChatChunk(delta['text'] as String));
        } else if (t == 'thinking_delta' && delta['thinking'] is String) {
          reasoning.write(delta['thinking']);
          emit(ChatChunk(delta['thinking'] as String, reasoning: true));
        } else if (t == 'input_json_delta' && delta['partial_json'] is String) {
          toolAcc.putIfAbsent(index, _ToolAcc.new).args.write(delta['partial_json']);
        }
      }
    }
  }

  bool _openAiPlain(
    String raw,
    StringBuffer text,
    StringBuffer reasoning,
    List<ToolCall> calls,
  ) {
    final obj = _firstJson(raw);
    if (obj == null) return false;
    final err = obj['error'];
    if (err is Map && err['message'] is String) {
      throw ChatApiException(err['message'].toString());
    }
    final choices = obj['choices'];
    if (choices is! List || choices.isEmpty) return false;
    final first = choices.first;
    if (first is! Map) return false;
    final msg = first['message'];
    if (msg is! Map) return false;
    final content = msg['content'];
    final t = content is String ? content : contentText(content);
    if (t.isNotEmpty) text.write(t);
    final think = msg['reasoning_content'] ?? msg['reasoning'];
    if (think is String) reasoning.write(think);
    final toolCalls = msg['tool_calls'];
    if (toolCalls is List) {
      for (final tc in toolCalls.whereType<Map>()) {
        final fn = tc['function'];
        if (fn is! Map) continue;
        calls.add(ToolCall(
          id: (tc['id'] ?? '').toString(),
          name: (fn['name'] ?? '').toString(),
          arguments: (fn['arguments'] ?? '').toString(),
        ));
      }
    }
    return true;
  }

  bool _anthropicPlain(
    String raw,
    StringBuffer text,
    StringBuffer reasoning,
    List<ToolCall> calls,
  ) {
    final obj = _firstJson(raw);
    if (obj == null) return false;
    final blocks = obj['content'];
    if (blocks is! List) return false;
    for (final b in blocks.whereType<Map>()) {
      switch (b['type']) {
        case 'text':
          text.write((b['text'] ?? '').toString());
        case 'thinking':
          reasoning.write((b['thinking'] ?? '').toString());
        case 'tool_use':
          final input = b['input'];
          calls.add(ToolCall(
            id: (b['id'] ?? '').toString(),
            name: (b['name'] ?? '').toString(),
            arguments: input is Map ? jsonEncode(input) : '{}',
          ));
      }
    }
    return true;
  }

  Map<String, dynamic>? _firstJson(String raw) {
    final start = raw.indexOf('{');
    if (start < 0) return null;
    try {
      final obj = jsonDecode(raw.substring(start));
      return obj is Map ? obj.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  String _describe(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '连接超时，请检查网络 / 代理 / 地址';
      case DioExceptionType.badResponse:
        final code = e.response?.statusCode;
        final hint = switch (code) {
          401 => 'API Key 无效或已过期',
          403 => '没有访问权限，请检查 Key 或账号状态',
          404 => '接口地址或模型名称不存在',
          429 => '请求过于频繁或额度不足',
          _ => null,
        };
        var body = e.response?.data?.toString() ?? '';
        if (body.length > 300) body = '${body.substring(0, 300)}…';
        final detail = body.isEmpty ? '' : '：$body';
        return hint == null
            ? '服务器返回错误 $code$detail'
            : '$hint（$code）$detail';
      case DioExceptionType.cancel:
        return '已停止生成';
      case DioExceptionType.connectionError:
        return '无法连接：${e.message}';
      default:
        return e.message ?? '网络错误';
    }
  }
}

/// 拆开 `data:<mime>;base64,<data>`；不是这种格式返回 null。
(String, String)? splitDataUrl(String url) {
  if (!url.startsWith('data:')) return null;
  final comma = url.indexOf(',');
  if (comma < 0) return null;
  final meta = url.substring(5, comma);
  final semi = meta.indexOf(';');
  return (
    semi < 0 ? 'application/octet-stream' : meta.substring(0, semi),
    url.substring(comma + 1),
  );
}
