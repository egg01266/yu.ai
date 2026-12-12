import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:aiyu/core/llm/api_profile.dart';
import 'package:aiyu/core/llm/chat_api.dart';
import 'package:aiyu/core/memory/memory_retrieval.dart';
import 'package:aiyu/models/memory_note.dart';

/// 本地假服务端：按路径分别返回流式 / 非流式、OpenAI / Anthropic 几种格式。
Future<HttpServer> _mock() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    // 请求体由客户端异步写出，这里不读，直接按路径回包。
    unawaited(req.drain<void>());
    final res = req.response;
    void sse(List<Object> events) {
      res.headers.contentType = ContentType('text', 'event-stream');
      for (final e in events) {
        res.write('data: ${jsonEncode(e)}\n\n');
      }
      res.write('data: [DONE]\n\n');
      res.close();
    }

    // 客户端会在地址后面补上 /chat/completions 或 /v1/messages，这里只认前缀。
    final route = ['/o/sse', '/o/plain', '/a/sse', '/a/plain', '/badkey']
        .where((r) => req.uri.path.startsWith(r))
        .firstOrNull;
    switch (route) {
      case '/o/sse':
        sse([
          {
            'choices': [
              {
                'delta': {
                  'reasoning_content': '想一想',
                  'content': '你好',
                },
              },
            ],
          },
          {
            'choices': [
              {
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call_1',
                      'function': {'name': 'web', 'arguments': '{"q":"a'},
                    },
                  ],
                },
              },
            ],
          },
          {
            'choices': [
              {
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'function': {'arguments': '"}'},
                    },
                  ],
                },
                'finish_reason': 'tool_calls',
              },
            ],
          },
        ]);
      case '/o/plain':
        res.headers.contentType = ContentType('application', 'json');
        res.write(jsonEncode({
          'choices': [
            {
              'message': {
                'role': 'assistant',
                'content': '整段回复',
                'tool_calls': [
                  {
                    'id': 'call_9',
                    'type': 'function',
                    'function': {'name': 'calc', 'arguments': '{"a":1}'},
                  },
                ],
              },
              'finish_reason': 'tool_calls',
            },
          ],
        }));
        res.close();
      case '/a/sse':
        sse([
          {
            'type': 'content_block_start',
            'index': 0,
            'content_block': {'type': 'text', 'text': '你'},
          },
          {
            'type': 'content_block_delta',
            'index': 0,
            'delta': {'type': 'text_delta', 'text': '好'},
          },
          {
            'type': 'content_block_start',
            'index': 1,
            'content_block': {
              'type': 'tool_use',
              'id': 'toolu_1',
              'name': 'search',
            },
          },
          {
            'type': 'content_block_delta',
            'index': 1,
            'delta': {'type': 'input_json_delta', 'partial_json': '{"q":1}'},
          },
          {'type': 'message_stop'},
        ]);
      case '/a/plain':
        res.headers.contentType = ContentType('application', 'json');
        res.write(jsonEncode({
          'content': [
            {'type': 'text', 'text': '整段'},
            {
              'type': 'tool_use',
              'id': 'toolu_2',
              'name': 'search',
              'input': {'q': 2},
            },
          ],
        }));
        res.close();
      case '/badkey':
        res.statusCode = 401;
        res.headers.contentType = ContentType('application', 'json');
        res.write(jsonEncode({
          'error': {'message': 'Invalid API key'},
        }));
        res.close();
      default:
        res.statusCode = 404;
        res.close();
    }
  });
  return server;
}

/// 测试环境默认把网络请求换成假客户端，这里要连本机假服务端，改回真的。
class _RealHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  // 测试框架会把网络换成假客户端，还原成真的才能连本机假服务端。
  HttpOverrides.global = null;
  _tests();
}

void _tests() {
  late HttpServer server;
  late String base;

  setUp(() async {
    server = await _mock();
    base = 'http://${server.address.host}:${server.port}';
  });

  tearDown(() => server.close(force: true));

  ChatApi openAi(String path) => ChatApi(LlmRequest(
        profile: ApiProfile(id: 't', name: 't', baseUrl: '$base$path', model: 'm'),
        apiKey: 'k',
      ));

  ChatApi anthropic(String path) => ChatApi(LlmRequest(
        profile: ApiProfile(
          id: 't',
          name: 't',
          baseUrl: '$base$path',
          model: 'm',
          protocol: ApiProtocol.anthropic,
        ),
        apiKey: 'k',
      ));

  const msgs = [
    {'role': 'user', 'content': 'hi'},
  ];

  test('OpenAI 流式：正文、思考过程、分段拼起来的工具调用', () async {
    final chunks = <ChatChunk>[];
    final turn = await openAi('/o/sse')
        .chat(msgs, onChunk: chunks.add);
    expect(turn.text, '你好');
    expect(turn.reasoning, '想一想');
    expect(turn.toolCalls, hasLength(1));
    expect(turn.toolCalls.single.name, 'web');
    expect(turn.toolCalls.single.args, {'q': 'a'});
    expect(chunks.where((c) => !c.reasoning).map((c) => c.text).join(), '你好');
  });

  test('OpenAI 服务端不按流式返回时，整段 JSON 兜底', () async {
    final turn = await openAi('/o/plain').chat(msgs);
    expect(turn.text, '整段回复');
    expect(turn.toolCalls.single.args, {'a': 1});
  });

  test('Anthropic 流式：文本块与 tool_use 块', () async {
    final turn = await anthropic('/a/sse').chat(msgs);
    expect(turn.text, '你好');
    expect(turn.toolCalls.single.id, 'toolu_1');
    expect(turn.toolCalls.single.args, {'q': 1});
  });

  test('Anthropic 整段返回', () async {
    final turn = await anthropic('/a/plain').chat(msgs);
    expect(turn.text, '整段');
    expect(turn.toolCalls.single.args, {'q': 2});
  });

  test('带密钥错误时给出可读原因', () async {
    try {
      await openAi('/badkey').chat(msgs);
      fail('应当抛出异常');
    } on ChatApiException catch (e) {
      expect(e.message, contains('API Key'));
    }
  });

  test('记忆模糊匹配：相关的得分高，无关的不过线', () {
    final notes = [
      MemoryNote(
        id: '1',
        title: '生日',
        content: '用户的生日是 3 月 7 日',
        tags: ['生日'],
        createdAtMs: 0,
        updatedAtMs: 0,
      ),
      MemoryNote(
        id: '2',
        title: '工作',
        content: '用户在石家庄做软件开发',
        tags: ['工作'],
        createdAtMs: 0,
        updatedAtMs: 0,
      ),
    ];
    final picked = MemoryRetrieval.pick(notes, '我的生日是哪天',
        threshold: 35, limit: 5);
    expect(picked.map((e) => e.note.id), ['1']);
    final terms = MemoryRetrieval.terms('我的生日是哪天');
    expect(MemoryRetrieval.score(notes[0], terms),
        greaterThan(MemoryRetrieval.score(notes[1], terms)));
  });
}
