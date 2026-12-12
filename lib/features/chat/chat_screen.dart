import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/llm/chat_api.dart';
import '../../core/llm/context_assembler.dart';
import '../../core/memory/memory_retrieval.dart';
import '../../core/media/media_store.dart';
import '../../core/tools/mcp_client.dart';
import '../../core/tools/web_search.dart';
import '../../core/ui/system_toast.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../extensions/extension_controller.dart';
import '../../models/chat_message.dart';
import '../../models/chat_role.dart';
import '../../models/chat_session.dart';
import '../../models/persona.dart';
import '../../state/persona_controller.dart';
import '../../state/reply_hub.dart';
import '../../state/session_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/usage_store.dart';
import 'chat_record_screen.dart';
import 'chat_stats_screen.dart';
import 'forward_sheet.dart';
import 'select_actions.dart';

/// 聊天页：分组气泡 + 小尾巴 + 流式正文 + 思考过程折叠。
class ChatScreen extends StatefulWidget {
  final String sessionId;
  const ChatScreen({super.key, required this.sessionId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// 这次回复挂在全局登记处上，页面销毁不会把它带走。
  ReplyTask? _task;
  bool _streaming = false;
  String _streamText = '';
  String _streamReasoning = '';
  bool _hasText = false;
  bool _showJump = false;

  bool _searching = false;
  String _query = '';
  final _searchCtrl = TextEditingController();

  /// 多选模式与选中的消息 id。
  bool _selecting = false;
  final Set<String> _selected = {};

  /// 拖拽引用：把消息拖到输入栏上时，高亮 + 记住要引用的内容。
  bool _dragHover = false;
  String _quoteText = '';

  /// 这次发送要不要先联网搜索。
  bool _webOn = false;

  /// 待发送的图片 / 视频。
  PickedMedia? _attach;

  /// 正在执行的工具（给用户看的进度）。
  String _streamTool = '';

  /// 这次对话上传到 Kimi 的临时文件，用完要删。
  final Set<String> _uploadedFiles = {};

  /// dispose 里不能再查 Provider，提前留个引用。
  late final SessionController _sessionRef;
  late final ExtensionController _extRef;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<SessionController>().activateSession(widget.sessionId);
    });
    _sessionRef = context.read<SessionController>();
    _extRef = context.read<ExtensionController>();
    // 上次退出这个会话时如果回复还没跑完，重新挂上去接着显示。
    final running = ReplyHub.instance.of(widget.sessionId);
    if (running != null && running.running) {
      _task = running;
      _streaming = true;
      _streamText = running.textValue;
      _streamReasoning = running.reasoningValue;
      _streamTool = running.toolStatus;
      running.addListener(_onTaskChanged);
    }
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final atBottom =
          _scroll.position.maxScrollExtent - _scroll.position.pixels < 120;
      if (atBottom == _showJump) setState(() => _showJump = !atBottom);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  @override
  void dispose() {
    // 注意：这里不取消请求。回复挂在 ReplyHub 上继续跑，
    // 跑完自己落库；用户再进来就能看到完整回答。
    _task?.removeListener(_onTaskChanged);
    // 离开会话：消息写回分片并从内存卸载（会话退役落盘）。
    _sessionRef.deactivateSession(widget.sessionId);
    _input.dispose();
    _focus.dispose();
    _searchCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 回复任务有了新进展（新字 / 新工具状态 / 已结束）。
  void _onTaskChanged() {
    final task = _task;
    if (!mounted || task == null) return;
    setState(() {
      _streamText = task.textValue;
      _streamReasoning = task.reasoningValue;
      _streamTool = task.toolStatus;
      if (!task.running) _streaming = false;
    });
    if (task.running) {
      _jumpToBottom();
    } else {
      // 已经收尾的任务不用再听它的消息了。
      task.removeListener(_onTaskChanged);
      if (identical(_task, task)) _task = null;
    }
  }

  /// 用户主动点「停止」。
  void _stopReply() {
    final task = _task;
    if (task == null) {
      // 请求还没真正发出去（比如卡在联网搜索），直接把界面放开。
      if (_streaming) setState(() => _streaming = false);
      return;
    }
    task.stop();
    ReplyHub.instance.stop(widget.sessionId);
  }

  void _jumpToBottom({bool animate = false}) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      if (animate) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      } else {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    if (_streaming) {
      // 注意：这里的「停止」是用户主动点的；直接退出页面不会走这里。
      _stopReply();
      return;
    }
    var rawText = _input.text.trim();
    final attach = _attach;
    if (rawText.isEmpty && attach == null) return;
    if (rawText.isEmpty) rawText = attach!.isVideo ? '请看看这个视频' : '请看看这张图片';
    final settings = context.read<SettingsController>();
    final sessions = context.read<SessionController>();
    // 后面可能已经离开页面，这些引用先拿好，避免用到已销毁的 context。
    final personas = context.read<PersonaController>();
    final usageStore = context.read<UsageStore>();
    final session = sessions.getSession(widget.sessionId);
    if (session == null) return;

    if (!settings.isConfigured) {
      await SystemToast.show(context, '请先在「我的 → 设置」里配置服务与密钥');
      return;
    }

    final cfg = settings.config;

    // 内容过滤：命中词表就地等长打码，本地记录保留原文。
    final text = _applyContentFilter(rawText, cfg.contentFilter, cfg.filterWords);

    // 拖拽引用：把被拖进来的那段话以引用块形式放在消息前面。
    final quote = _quoteText.trim();
    final composed =
        quote.isEmpty ? text : '> ${quote.replaceAll('\n', ' ')}\n\n$text';

    // 多行自动分割：按行拆成多条依次发出，模拟真人连发。带附件时不拆。
    var pieces = attach != null || !cfg.autoSplit
        ? <String>[composed]
        : composed
            .split('\n')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
    if (pieces.isEmpty) return;

    // 单次发送上限：超出部分不再发送（输入框已清空，避免误发）。
    final cap = cfg.maxPerSend <= 0 ? pieces.length : cfg.maxPerSend;
    final limited = pieces.length > cap;
    if (limited) pieces = pieces.sublist(0, cap);

    final historySnapshot = List<ChatMessage>.from(session.messages);

    _input.clear();
    setState(() {
      _streaming = true;
      _streamText = '';
      _streamReasoning = '';
      _streamTool = '';
      _query = '';
      _searching = false;
      _quoteText = '';
      _attach = null;
    });

    // 带附件时先联网查一下文字部分，查到的来源挂在这条消息上。
    List<WebHit> hits = const [];
    if (_webOn) {
      hits = await _webSearch(rawText, settings);
    }

    final created = <ChatMessage>[];
    for (var i = 0; i < pieces.length; i++) {
      final withMedia = attach != null && i == pieces.length - 1;
      final msg = ChatMessage(
        id: 'm${DateTime.now().microsecondsSinceEpoch}_$i',
        role: ChatRole.user,
        content: pieces[i],
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        imagePath: withMedia ? attach.path : null,
        meta: {
          if (withMedia && attach.isVideo) 'mediaType': 'video',
          if (hits.isNotEmpty) 'search': [for (final h in hits) h.toMap()],
        },
      );
      created.add(msg);
      await sessions.addMessage(widget.sessionId, msg);
      _jumpToBottom(animate: true);
      if (i < pieces.length - 1 && cfg.multiDelayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: cfg.multiDelayMs));
      }
    }
    if (limited && mounted) {
      await SystemToast.show(context, '单次最多 $cap 条，多出来的已省略');
    }

    AgentToolkit? toolkit;
    try {
      toolkit = await _collectTools(settings);
    } catch (_) {
      // 工具拉取失败只影响工具调用，不影响这次对话本身。
      toolkit = null;
    }

    final payload = _buildPayload(
      history: [
        ...historySnapshot,
        ...created.take(created.length - 1),
      ],
      latestUser: created.last,
      settings: settings,
      persona: personas.byId(session.personaId),
      clean: cfg.contextClean,
      webHits: hits,
      toolEnabled: toolkit != null,
    );

    // 从这里开始，回复挂在 ReplyHub 上：退出聊天框、把应用切到后台都不影响它，
    // 只会断开界面上的显示，请求本身接着跑，拿到完整回复再落库。
    final task = ReplyHub.instance.begin(widget.sessionId);
    _task = task;
    task.addListener(_onTaskChanged);

    final api = settings.buildApi();
    final toolLog = <Map<String, dynamic>>[];
    final usage = usageStore;
    var failed = false;

    void take(ChatChunk chunk) {
      if (chunk.reasoning) {
        task.writeReasoning(chunk.text);
      } else {
        task.writeText(chunk.text);
      }
    }

    try {
      await _fillMedia(payload, settings);
      // 模型可以先调用工具再回答：把工具结果补回对话，最多追问 5 轮。
      for (var round = 0; ; round++) {
        if (task.cancelled) throw ChatApiException('已停止生成');
        final lastRound = round >= 5;
        final turn = await api.chat(
          payload,
          cancelToken: task.token,
          tools: lastRound ? null : toolkit?.toOpenAi(),
          onChunk: take,
        );
        if (task.cancelled) throw ChatApiException('已停止生成');
        if (turn.toolCalls.isEmpty) break;
        if (lastRound) break;

        payload.add({
          'role': 'assistant',
          if (turn.text.trim().isNotEmpty) 'content': turn.text,
          'tool_calls': [
            for (final tc in turn.toolCalls)
              {
                'id': tc.id,
                'type': 'function',
                'function': {'name': tc.name, 'arguments': tc.arguments},
              },
          ],
        });
        for (final tc in turn.toolCalls) {
          if (task.cancelled) throw ChatApiException('已停止生成');
          task.setToolStatus('正在调用 ${tc.name}');
          var ok = true;
          String result;
          final tool = toolkit?[tc.name];
          try {
            if (tool == null) {
              ok = false;
              result = '没有名为 ${tc.name} 的工具';
            } else {
              result = await tool.run(tc.args);
            }
          } catch (e) {
            ok = false;
            result = '工具执行失败：$e';
          }
          toolLog.add({
            'name': tc.name,
            'args': tc.arguments,
            'ok': ok,
            'result': result.length > 600 ? '${result.substring(0, 600)}…' : result,
          });
          payload.add({
            'role': 'tool',
            'tool_call_id': tc.id,
            'content': result.length > 8000 ? result.substring(0, 8000) : result,
          });
        }
        if (round == 4) {
          payload.add({'role': 'user', 'content': '请直接根据已有结果回答，不要再调用工具。'});
        }
      }
      task.setToolStatus('');
    } catch (e) {
      failed = true;
      final cancelled = e is ChatApiException && e.message == '已停止生成';
      if (!cancelled && mounted) {
        await SystemToast.show(
            context, e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      await _releaseUploads(settings);

      final content = task.textValue;
      final think = task.reasoningValue;

      // 不管界面还在不在，回复都要存下来：这时候用户可能早就退到会话列表了。
      if (content.trim().isNotEmpty) {
        final msg = ChatMessage(
          id: 'a${DateTime.now().microsecondsSinceEpoch}',
          role: ChatRole.assistant,
          content: content,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          meta: {
            if (think.isNotEmpty) 'reasoning': think,
            if (toolLog.isNotEmpty) 'tools': toolLog,
            if (failed) 'interrupted': true,
          },
        );
        await sessions.addMessage(widget.sessionId, msg);
        if (cfg.replyHaptic && mounted) HapticFeedback.mediumImpact();
      }

      // 用量统计：按收发的字符数粗估 token，用来盯住当日花费。
      var inChars = 0;
      for (final m in payload) {
        inChars += contentText(m['content']).length;
      }
      final over = await usage.record(
        inChars: inChars,
        outChars: content.length + think.length,
      );

      // 收尾：从登记处摘掉，界面若还在就恢复输入栏。
      ReplyHub.instance.end(task);
      task.removeListener(_onTaskChanged);
      if (identical(_task, task)) _task = null;

      if (mounted) {
        setState(() {
          _streaming = false;
          _streamText = '';
          _streamReasoning = '';
          _streamTool = task.toolStatus;
        });
        if (content.trim().isNotEmpty) {
          _jumpToBottom(animate: true);
        } else if (!failed) {
          // 出错时已经弹过具体原因，这里只在「请求成功但没内容」时兜底提示一次。
          await SystemToast.show(context, '没有收到内容，请检查服务配置');
        }
        if (over) {
          await SystemToast.show(
            context,
            '今日用量约 ${usage.todayCost.toStringAsFixed(2)} 元，已超过提醒线',
          );
        }
      }
    }
  }

  /// 内容过滤：把词表里的词替换成等长「＊」，不改本地记录。
  static String _applyContentFilter(
    String text,
    bool enabled,
    String words,
  ) {
    if (!enabled) return text;
    final list = words
        .split(RegExp(r'[,，;；\n]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (list.isEmpty) return text;
    var out = text;
    for (final w in list) {
      out = out.replaceAll(w, '＊' * w.length);
    }
    return out;
  }

  /// 上下文清洗：剔掉已撤回、空白和连续重复的消息，省钱也省注意力。
  static List<ChatMessage> _cleanHistory(List<ChatMessage> input) {
    final out = <ChatMessage>[];
    for (final m in input) {
      if (m.meta['revoked'] == true) continue;
      if (m.content.trim().isEmpty) continue;
      if (out.isNotEmpty &&
          out.last.role == m.role &&
          out.last.content.trim() == m.content.trim()) {
        continue;
      }
      out.add(m);
    }
    return out;
  }

  List<Map<String, dynamic>> _buildPayload({
    required List<ChatMessage> history,
    required ChatMessage latestUser,
    required SettingsController settings,
    Persona? persona,
    bool clean = true,
    List<WebHit> webHits = const [],
    bool toolEnabled = false,
  }) {
    final cfg = settings.config;
    var usable = history.where((m) => m.content.trim().isNotEmpty).toList();
    if (clean) usable = _cleanHistory(usable);

    final limit = cfg.contextOn ? cfg.maxHistoryRounds * 2 : 0;
    final assembled = ContextAssembler.assemble(
      history: usable,
      limit: limit,
      strategy: cfg.contextOn
          ? ContextStrategy.fromKey(cfg.contextStrategy)
          : ContextStrategy.latestOnly,
      latestUser: latestUser,
    );

    // 人设设定 + 附加系统提示词，合并成一条 system 放在最前面。
    final systemParts = <String>[];

    // 记忆：默认不带；打开后按相关度挑几条，或者带上完整记忆库。
    final memories = _sessionRef.memories;
    if (cfg.memoryMode == 'full' && memories.isNotEmpty) {
      systemParts.add(
        '下面是你保存的长期记忆（关于用户或过往对话）。回答时自然参考，不要逐条复述：\n'
        '${MemoryRetrieval.toPrompt(memories)}',
      );
    } else if (cfg.memoryMode == 'fuzzy' && memories.isNotEmpty) {
      final picked = MemoryRetrieval.pick(
        memories,
        latestUser.content,
        threshold: cfg.memoryScore,
        limit: cfg.memoryLimit,
      );
      if (picked.isNotEmpty) {
        systemParts.add(
          '下面是与这句话相关的长期记忆。回答时自然参考，不要逐条复述：\n'
          '${MemoryRetrieval.toPrompt(picked.map((e) => e.note))}',
        );
      }
    }
    if (cfg.injectPersona) {
      final p = persona?.systemPrompt.trim() ?? '';
      if (p.isNotEmpty) systemParts.add(p);
    }
    final extraSystem = cfg.extraSystem.trim();
    if (extraSystem.isNotEmpty) systemParts.add(extraSystem);

    if (webHits.isNotEmpty) {
      systemParts.add(
        '下面是针对用户这句话的联网搜索结果，回答时可以参考；'
        '用到了哪几条，就在回答末尾列出对应的来源链接：\n'
        '${TavilySearch.toPrompt(webHits)}',
      );
    }
    if (toolEnabled) {
      systemParts.add(
        '你可以调用工具（function calling）。只有需要实时信息或用户明确要求时才调用，'
        '能直接回答的不要调用。',
      );
    }

    final payload = <Map<String, dynamic>>[];
    // 附件：图片体积小，最近 3 张留在上下文里，方便追问；视频每次都要上传，
    // 只在发出的那一轮带上。其余的历史附件用一句话代替。
    final keptMedia = <String>{};
    for (final m in assembled.reversed) {
      if (keptMedia.length >= 3) break;
      if (m.imagePath == null) continue;
      final isVideo = m.meta['mediaType'] == 'video';
      if (isVideo && !identical(m, latestUser)) continue;
      keptMedia.add(m.id);
    }

    for (final m in assembled) {
      final media = m.imagePath;
      if (media == null) {
        payload.add({'role': m.role.code, 'content': m.content});
        continue;
      }
      final isVideo = m.meta['mediaType'] == 'video';
      if (keptMedia.contains(m.id)) {
        payload.add({
          'role': 'user',
          'content': [
            {'type': 'text', 'text': m.content},
          ],
          '__media': {
            'path': media,
            'video': isVideo,
            'mime': MediaStore.mimeOf(
              MediaStore.extOf(media),
              isVideo ? MediaKind.video : MediaKind.image,
            ),
          },
        });
        continue;
      }
      payload.add({
        'role': m.role.code,
        'content': '${m.content}${isVideo ? '（这里发过一个视频）' : '（这里发过一张图片）'}',
      });
    }

    if (systemParts.isNotEmpty) {
      payload.insert(0, {
        'role': 'system',
        'content': systemParts.join('\n\n'),
      });
    }

    // 与 ContextAssembler.toRequestPayload 相同的兼容处理：
    // 兼容模式把 system 降级为 user（是否连第一条一起转由开关决定）。
    for (var i = 0; i < payload.length; i++) {
      var role = payload[i]['role'];
      if (role == 'system' && cfg.compatibilityMode) {
        final isTop = i == 0;
        if (!isTop || cfg.convertTopSystem) role = 'user';
      }
      payload[i]['role'] = role;
    }
    return payload;
  }

  /// 把带附件的消息换成模型能读的内容分段。
  Future<void> _fillMedia(
      List<Map<String, dynamic>> payload, SettingsController settings) async {
    final profile = settings.activeProfile;
    final provider = MediaStore.providerOf(profile);
    for (final entry in payload) {
      final info = entry['__media'];
      if (info is! Map) continue;
      entry.remove('__media');
      final path = (info['path'] ?? '').toString();
      final isVideo = info['video'] == true;
      final parts = (entry['content'] as List).cast<Map<String, dynamic>>();
      try {
        if (!File(path).existsSync()) {
          parts.add(const {
            'type': 'text',
            'text': '（附件文件已经不在了）',
          });
          continue;
        }
        final media = PickedMedia(
          path: path,
          kind: isVideo ? MediaKind.video : MediaKind.image,
          mime: (info['mime'] ?? '').toString(),
        );
        if (isVideo && provider == MediaProvider.kimi) {
          // Kimi 官方做法：先上传，再用 ms://文件ID 引用。
          final uploaded = await MediaStore.videoPart(
            media: media,
            profile: profile,
            apiKey: settings.activeKey,
          );
          _uploadedFiles.add(uploaded.fileId);
          parts.add(uploaded.part);
        } else {
          parts.add(await MediaStore.imagePart(media));
        }
      } catch (e) {
        throw ChatApiException(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  /// 这次对话上传到 Kimi 的临时文件，用完就删，不占服务端配额。
  Future<void> _releaseUploads(SettingsController settings) async {
    final ids = _uploadedFiles.toList();
    _uploadedFiles.clear();
    if (ids.isEmpty) return;
    final profile = settings.activeProfile;
    final key = settings.activeKey;
    for (final id in ids) {
      unawaited(KimiFiles.delete(
          fileId: id, baseUrl: profile.baseUrl, apiKey: key));
    }
  }

  Future<List<WebHit>> _webSearch(
      String text, SettingsController settings) async {
    final key = settings.config.tavilyKey.trim();
    if (key.isEmpty) {
      if (mounted) {
        await SystemToast.show(
            context, '请先在「设置 → 联网与工具」里填写 Tavily API Key');
      }
      return const [];
    }
    if (mounted) setState(() => _streamTool = '正在联网搜索');
    try {
      final hits = await TavilySearch.search(text, key);
      if (hits.isEmpty && mounted) {
        await SystemToast.show(context, '联网搜索没有找到结果');
      }
      return hits;
    } catch (e) {
      if (mounted) {
        await SystemToast.show(context, e.toString().replaceFirst('Exception: ', ''));
      }
      return const [];
    } finally {
      if (mounted) setState(() => _streamTool = '');
    }
  }

  /// 这次请求模型可以调用的工具（MCP 服务器 + 插件声明的工具）。
  Future<AgentToolkit?> _collectTools(SettingsController settings) async {
    final ext = _extRef;
    final extra = <AgentTool>[
      for (final t in ext.tools.tools.values)
        AgentTool(
          name: t.name,
          description: t.description,
          parameters: t.parameters,
          run: (args) => ext.vm.callTool(t.plugin, t.name, args),
        ),
    ];
    final servers = settings.config.mcpAutoCall
        ? await McpServerStore.load()
        : const <McpServer>[];
    if (extra.isEmpty && servers.isEmpty) return null;
    final kit = await AgentToolkit.collect(
      servers: servers,
      extra: extra,
      mcpEnabled: settings.config.mcpAutoCall,
    );
    return kit.isEmpty ? null : kit;
  }

  Future<void> _pickAttach() async {
    final settings = context.read<SettingsController>();
    final provider = MediaStore.providerOf(settings.activeProfile);
    if (provider == MediaProvider.none) {
      await SystemToast.show(context, '发图片 / 视频目前只支持 Kimi 和 DeepSeek');
      return;
    }
    final kind = await showModalBottomSheet<MediaKind>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('图片'),
              subtitle: const Text('JPG / PNG / GIF / WebP 等'),
              onTap: () => Navigator.pop(ctx, MediaKind.image),
            ),
            if (provider == MediaProvider.kimi)
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: const Text('视频'),
                subtitle: const Text('不超过 100 MB，会先上传到 Kimi'),
                onTap: () => Navigator.pop(ctx, MediaKind.video),
              ),
            ListTile(
              leading: const Icon(Icons.close_rounded),
              title: const Text('取消'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;
    if (provider == MediaProvider.deepseek) {
      // DeepSeek 官方文档：目前只有 deepseek-flash 支持图片输入。
      if (!settings.activeProfile.model.toLowerCase().contains('flash')) {
        await SystemToast.show(context, 'DeepSeek 官方接口里只有 deepseek-flash 能看图，当前模型可能不支持');
      }
    }
    try {
      final media = await MediaStore.pick(kind);
      if (!mounted) return;
      if (media == null) {
        await SystemToast.show(context, '不支持这个文件格式');
        return;
      }
      final reason = MediaStore.rejectReason(
        provider: provider,
        kind: media.kind,
        ext: MediaStore.extOf(media.path),
        bytes: await File(media.path).length(),
      );
      if (reason != null) {
        await MediaStore.delete(media.path);
        if (mounted) await SystemToast.show(context, reason);
        return;
      }
      setState(() => _attach = media);
      _focus.requestFocus();
    } catch (e) {
      if (mounted) await SystemToast.show(context, '选择文件失败：$e');
    }
  }

  Future<void> _pickBackground(ChatSession session) async {
    final sessions = context.read<SessionController>();
    final picked = await MediaStore.pick(MediaKind.image);
    if (!mounted) return;
    if (picked == null) {
      await SystemToast.show(context, '背景图请选择 JPG / PNG / WebP 等图片');
      return;
    }
    await sessions.setBackground(session.id, picked.path);
    if (mounted) await SystemToast.show(context, '聊天背景已更新');
  }

  Future<void> _copyMessage(ChatMessage msg) async {
    final text = msg.content.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    await HapticFeedback.lightImpact();
    if (mounted) await SystemToast.show(context, '已复制');
  }

  Future<void> _editMessage(ChatSession session, ChatMessage msg) async {
    final ctrl = TextEditingController(text: msg.content);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('编辑消息'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 6,
          minLines: 2,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final text = ctrl.text.trim();
    if (text.isEmpty || text == msg.content) return;
    msg.content = text;
    await context.read<SessionController>().updateMessage(session.id, msg);
  }

  /// 联网搜索用到的来源列表。
  Future<void> _showSources(List<Map<String, dynamic>> sources) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          children: [
            for (var i = 0; i < sources.length; i++)
              ListTile(
                leading: Text(
                  '${i + 1}',
                  style: TextStyle(fontSize: 14, color: context.tg.accent),
                ),
                title: Text(
                  (sources[i]['title'] ?? '').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5),
                ),
                subtitle: Text(
                  (sources[i]['url'] ?? '').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () {
                  final url = (sources[i]['url'] ?? '').toString();
                  final uri = Uri.tryParse(url);
                  if (uri == null || url.isEmpty) return;
                  launchUrl(uri, mode: LaunchMode.externalApplication);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMessageActions(ChatSession session, ChatMessage msg) async {
    final p = context.tg;
    final sessions = context.read<SessionController>();
    final fav = msg.favorite;
    final revoked = msg.meta['revoked'] == true;
    final merged = msg.meta['merged'] is List;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!revoked && merged is! List && msg.imagePath != null)
              ListTile(
                leading: Icon(Icons.image_outlined, color: p.secondaryText),
                title: Text(msg.meta['mediaType'] == 'video' ? '视频文件' : '查看图片'),
                onTap: () {
                  Navigator.pop(ctx);
                  _viewImage(msg.imagePath!);
                },
              ),
            if (!revoked && merged is! List && msg.role == ChatRole.user)
              ListTile(
                leading: Icon(Icons.edit_outlined, color: p.secondaryText),
                title: const Text('编辑消息'),
                onTap: () {
                  Navigator.pop(ctx);
                  _editMessage(session, msg);
                },
              ),
            if (msg.meta['search'] is List)
              ListTile(
                leading: Icon(Icons.travel_explore_rounded, color: p.secondaryText),
                title: const Text('搜索来源'),
                onTap: () {
                  Navigator.pop(ctx);
                  final list = msg.meta['search'] as List;
                  _showSources([
                    for (final s in list)
                      if (s is Map) s.cast<String, dynamic>(),
                  ]);
                },
              ),
            if (!revoked && merged is! List)
              ListTile(
                leading: Icon(Icons.copy_all_outlined, color: p.secondaryText),
                title: const Text('复制文本'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await Clipboard.setData(ClipboardData(text: msg.content));
                  if (mounted) await SystemToast.show(context, '已复制');
                },
              ),
            if (merged)
              ListTile(
                leading: Icon(Icons.article_outlined, color: p.secondaryText),
                title: const Text('查看聊天记录'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openRecord(msg);
                },
              ),
            if (!revoked && msg.content.length > 200)
              ListTile(
                leading: Icon(Icons.fullscreen_rounded, color: p.secondaryText),
                title: const Text('全屏阅读'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ChatRecordScreen.text(
                      title: '全文',
                      text: msg.content,
                    ),
                  ));
                },
              ),
            if (!revoked)
              ListTile(
                leading: Icon(
                  fav ? Icons.bookmark : Icons.bookmark_border,
                  color: p.secondaryText,
                ),
                title: Text(fav ? '取消收藏' : '收藏'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await sessions.toggleFavoriteMessage(session.id, msg.id);
                },
              ),
            ListTile(
              leading: Icon(Icons.checklist_rounded, color: p.secondaryText),
              title: const Text('多选'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() {
                  _selecting = true;
                  _selected
                    ..clear()
                    ..add(msg.id);
                });
              },
            ),
            ListTile(
              leading: Icon(Icons.forward_rounded, color: p.secondaryText),
              title: const Text('转发'),
              onTap: () async {
                Navigator.pop(ctx);
                await _forward([msg]);
              },
            ),
            if (msg.role == ChatRole.user && !revoked)
              ListTile(
                leading: Icon(Icons.undo_rounded, color: p.secondaryText),
                title: const Text('撤回'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await sessions.revokeMessage(session.id, msg.id);
                },
              ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: p.danger),
              title: Text('删除消息', style: TextStyle(color: p.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                await sessions.deleteMessage(session.id, msg.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 打开合并转发出来的聊天记录。
  Future<void> _viewImage(String path) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _ImageViewer(path: path),
    ));
  }

  void _openRecord(ChatMessage msg) {
    final raw = msg.meta['merged'];
    if (raw is! List) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatRecordScreen.record(
        title: (msg.meta['mergedFrom'] ?? '') == ''
            ? '聊天记录'
            : '来自 ${msg.meta['mergedFrom']}',
        items: [
          for (final item in raw)
            if (item is Map) item.cast<String, dynamic>(),
        ],
      ),
    ));
  }

  List<ChatMessage> get _selectedMessages {
    final session = context.read<SessionController>().getSession(widget.sessionId);
    if (session == null) return const [];
    return session.messages.where((m) => _selected.contains(m.id)).toList();
  }

  void _exitSelect() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  Future<void> _forward(List<ChatMessage> picked) async {
    final sessions = context.read<SessionController>();
    final session = sessions.getSession(widget.sessionId);
    if (session == null || picked.isEmpty) return;
    final result = await showForwardSheet(
      context,
      sessions: sessions.sessions,
      excludeId: session.id,
      count: picked.length,
    );
    if (result == null || !mounted) return;
    if (result.merged) {
      await sessions.forwardMerged(
        result.sessionId,
        picked,
        fromTitle: session.title,
      );
    } else {
      await sessions.forwardMessages(
        result.sessionId,
        picked,
        fromTitle: session.title,
      );
    }
    if (!mounted) return;
    _exitSelect();
    await SystemToast.show(context, result.merged ? '已合并转发' : '已转发');
  }

  Future<void> _copySelected() async {
    final picked = _selectedMessages;
    if (picked.isEmpty) return;
    final text = picked.map((m) => m.content).join('\n\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _exitSelect();
    await SystemToast.show(context, '已复制 ${picked.length} 条');
  }

  Future<void> _favoriteSelected() async {
    final sessions = context.read<SessionController>();
    final picked = _selectedMessages;
    for (final m in picked) {
      if (!m.favorite) {
        await sessions.toggleFavoriteMessage(widget.sessionId, m.id);
      }
    }
    if (!mounted) return;
    _exitSelect();
    await SystemToast.show(context, '已收藏');
  }

  Future<void> _deleteSelected() async {
    final sessions = context.read<SessionController>();
    final picked = _selectedMessages;
    if (picked.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('删除 ${picked.length} 条消息？'),
        content: const Text('删除后不会出现在这个会话里。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await sessions.deleteMessages(widget.sessionId, picked.map((e) => e.id));
    if (!mounted) return;
    _exitSelect();
  }


  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final sessions = context.watch<SessionController>();
    final settings = context.watch<SettingsController>();
    final session = sessions.getSession(widget.sessionId);
    final persona = context.watch<PersonaController>().byId(session?.personaId);

    if (session == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('会话')),
        body: const Center(child: Text('会话已被删除')),
      );
    }

    final messages = _query.trim().isEmpty
        ? session.messages
        : session.messages
            .where((m) => m.content.toLowerCase().contains(_query.toLowerCase()))
            .toList();

    final items = _buildItems(session, messages, p, settings.config.fontScale);

    return Scaffold(
      backgroundColor: p.chatTop,
      appBar: _selecting
          ? _buildSelectBar(p, session)
          : _buildAppBar(session, settings.primaryLabel, p, persona),
      // 输入栏放在 body 的 Column 里，而不是 bottomNavigationBar：
      // Scaffold 的 bottomNavigationBar 不会被键盘顶起（只有 body 会被压缩），
      // 放进去就会出现「键盘盖住输入框」。
      body: DecoratedBox(
        // 聊天背景：会话里设置了背景图就铺满，上面压一层淡淡的遮罩保证气泡看得清。
        decoration: BoxDecoration(
          image: session.bgPath.isNotEmpty && File(session.bgPath).existsSync()
              ? DecorationImage(
                  image: FileImage(File(session.bgPath)),
                  fit: BoxFit.cover,
                )
              : null,
          gradient: LinearGradient(
            colors: [p.chatTop, p.chatBottom],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: session.bgPath.isNotEmpty && File(session.bgPath).existsSync()
            ? ColoredBox(
                color: p.isDark ? const Color(0x88000000) : const Color(0x40FFFFFF),
                child: _body(context, session, messages, items, settings, persona, p),
              )
            : _body(context, session, messages, items, settings, persona, p),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    ChatSession session,
    List<ChatMessage> messages,
    List<Widget> items,
    SettingsController settings,
    Persona? persona,
    TgPalette p,
  ) {
    return Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: messages.isEmpty && !_streaming
                        ? _EmptyChat(
                            pal: p,
                            model: settings.primaryLabel,
                            personaName: persona?.name ?? '',
                            tagline: persona?.tagline ?? '',
                            colorSeed: persona?.colorSeed ?? 0,
                          )
                        : ListView(
                            controller: _scroll,
                            padding: const EdgeInsets.only(top: 4, bottom: 12),
                            children: items,
                          ),
                  ),
                  Positioned(
                    right: 12,
                    bottom: 14,
                    child: AnimatedOpacity(
                      opacity: _showJump ? 1 : 0,
                      duration: TgMotion.fast,
                      child: IgnorePointer(
                        ignoring: !_showJump,
                        child: GestureDetector(
                          onTap: () => _jumpToBottom(animate: true),
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: p.appBar,
                              shape: BoxShape.circle,
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x33000000),
                                  blurRadius: 6,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Icon(Icons.keyboard_arrow_down,
                                size: 26, color: p.secondaryText),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_selecting)
              SelectActions(
                count: _selected.length,
                allSelected: _selected.length == session.messages.length,
                onSelectAll: () {
                  setState(() {
                    if (_selected.length == session.messages.length) {
                      _selected.clear();
                    } else {
                      _selected
                        ..clear()
                        ..addAll(session.messages.map((m) => m.id));
                    }
                  });
                },
                onForward: () => _forward(_selectedMessages),
                onCopy: _copySelected,
                onFavorite: _favoriteSelected,
                onDelete: _deleteSelected,
              )
            else
              DragTarget<String>(
                onWillAcceptWithDetails: (d) {
                  if (d.data.trim().isEmpty) return false;
                  setState(() => _dragHover = true);
                  return true;
                },
                onLeave: (_) => setState(() => _dragHover = false),
                onAcceptWithDetails: (d) {
                  setState(() {
                    _dragHover = false;
                    _quoteText = d.data;
                  });
                  _focus.requestFocus();
                  SystemToast.show(context, '已引用这条消息，写完发送');
                },
                  builder: (context, candidate, rejected) {
                  return _InputBar(
                    controller: _input,
                    focus: _focus,
                    streaming: _streaming,
                    hasText: _hasText || _attach != null,
                    dragHover: _dragHover,
                    quote: _quoteText,
                    onClearQuote: () => setState(() => _quoteText = ''),
                    onSend: _send,
                    onAttach: _pickAttach,
                    onEmoji: () => SystemToast.show(context, '表情面板暂未接入'),
                    webOn: _webOn,
                    onToggleWeb: () => setState(() => _webOn = !_webOn),
                    attachPath: _attach?.path,
                    attachIsVideo: _attach?.isVideo ?? false,
                    onRemoveAttach: () => setState(() => _attach = null),
                    showCharCount: settings.config.charCount,
                  );
                },
              ),
          ],
        );
  }

  /// 多选模式下的顶栏：只留「关闭 + 已选条数」。
  PreferredSizeWidget _buildSelectBar(TgPalette p, ChatSession session) {
    return AppBar(
      backgroundColor: p.appBar,
      elevation: 0,
      scrolledUnderElevation: 0,
      leadingWidth: 44,
      leading: IconButton(
        onPressed: _exitSelect,
        icon: Icon(Icons.close_rounded, size: 24, color: p.primaryText),
      ),
      title: Text(
        '已选 ${_selected.length} 条',
        style: TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w600,
          color: p.primaryText,
        ),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(0.5),
        child: Container(height: 0.5, color: p.divider),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    ChatSession session,
    String modelLabel,
    TgPalette p,
    Persona? persona,
  ) {
    final title = persona?.name ?? session.title;
    final subtitle = _streaming
        ? '正在生成'
        : (persona != null
            ? (persona.tagline.isEmpty ? modelLabel : persona.tagline)
            : modelLabel);
    return AppBar(
      backgroundColor: p.appBar,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 0,
      leadingWidth: 44,
      leading: IconButton(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: Icon(Icons.arrow_back, size: 24, color: p.primaryText),
      ),
      title: _searching
          ? TextField(
              controller: _searchCtrl,
              autofocus: true,
              onChanged: (v) => setState(() => _query = v),
              style: TextStyle(fontSize: 16, color: p.primaryText),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索本会话',
                filled: true,
                fillColor: p.searchField,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
              ),
            )
          : Row(
              children: [
                TgAvatar(
                  name: title,
                  size: 36,
                  showOnline: true,
                  colorSeed: persona?.colorSeed,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w600,
                          color: p.primaryText,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: _streaming ? p.accent : p.secondaryText,
                              ),
                            ),
                          ),
                          if (_streaming) ...[
                            const SizedBox(width: 4),
                            TypingDots(size: 3.5, color: p.accent),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
      actions: [
        IconButton(
          onPressed: () {
            setState(() {
              _searching = !_searching;
              if (!_searching) {
                _query = '';
                _searchCtrl.clear();
              }
            });
          },
          icon: Icon(
            _searching ? Icons.close : Icons.search,
            size: 22,
            color: p.secondaryText,
          ),
        ),
        IconButton(
          onPressed: () => _showMore(session),
          icon: Icon(Icons.more_vert, size: 22, color: p.secondaryText),
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(0.5),
        child: Container(height: 0.5, color: p.divider),
      ),
    );
  }

  /// 粘贴导出的 JSON，新建一个会话。
  Future<void> _importRecord() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('导入聊天记录'),
        content: TextField(
          controller: ctrl,
          maxLines: 8,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '粘贴「导出聊天记录」复制出来的 JSON',
          ),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final sessions = context.read<SessionController>();
    final created = await sessions.importSessionJson(ctrl.text.trim());
    if (!mounted) return;
    if (created == null) {
      await SystemToast.show(context, '这段内容不是有效的聊天记录');
      return;
    }
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => ChatScreen(sessionId: created.id),
    ));
  }

  Future<void> _showMore(ChatSession session) async {
    final p = context.tg;
    final sessions = context.read<SessionController>();
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.wallpaper_rounded, color: p.secondaryText),
              title: const Text('聊天背景'),
              subtitle: Text(
                session.bgPath.isEmpty ? '从相册选一张图当作这个会话的背景' : '换一张，或恢复默认背景',
                style: const TextStyle(fontSize: 11.5),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _pickBackground(session);
              },
            ),
            if (session.bgPath.isNotEmpty)
              ListTile(
                leading: Icon(Icons.refresh_rounded, color: p.secondaryText),
                title: const Text('恢复默认背景'),
                onTap: () {
                  Navigator.pop(ctx);
                  context.read<SessionController>().setBackground(session.id, '');
                },
              ),
            ListTile(
              leading: Icon(Icons.insights_outlined, color: p.secondaryText),
              title: const Text('聊天统计'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ChatStatsScreen(sessionId: session.id),
                ));
              },
            ),
            ListTile(
              leading: Icon(Icons.ios_share_rounded, color: p.secondaryText),
              title: const Text('导出聊天记录'),
              subtitle: const Text(
                '复制成 JSON，换机或备份用',
                style: TextStyle(fontSize: 11.5),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final json = await sessions.exportSessionJson(session.id);
                await Clipboard.setData(ClipboardData(text: json));
                if (mounted) await SystemToast.show(context, '已复制聊天记录 JSON');
              },
            ),
            ListTile(
              leading: Icon(Icons.file_download_outlined, color: p.secondaryText),
              title: const Text('导入聊天记录'),
              subtitle: const Text(
                '粘贴导出过的 JSON，会新建一个会话',
                style: TextStyle(fontSize: 11.5),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await _importRecord();
              },
            ),
            ListTile(
              leading: Icon(Icons.cleaning_services_outlined, color: p.secondaryText),
              title: const Text('清空会话消息'),
              onTap: () async {
                Navigator.pop(ctx);
                for (final m in List<ChatMessage>.from(session.messages)) {
                  await sessions.deleteMessage(session.id, m.id);
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: p.danger),
              title: Text('删除会话', style: TextStyle(color: p.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                await sessions.deleteSession(session.id);
                if (mounted) Navigator.of(context).maybePop();
              },
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildItems(
    ChatSession session,
    List<ChatMessage> messages,
    TgPalette p,
    double fontScale,
  ) {
    final items = <Widget>[];
    DateTime? lastDay;

    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      final time = DateTime.fromMillisecondsSinceEpoch(m.timestampMs);
      final isOut = m.role == ChatRole.user;

      if (lastDay == null || !TgTime.sameDay(lastDay, time)) {
        items.add(TgChip(text: TgTime.dateChip(time)));
        lastDay = time;
      }

      final prev = i > 0 ? messages[i - 1] : null;
      final next = i + 1 < messages.length ? messages[i + 1] : null;

      bool sameGroup(ChatMessage? other) {
        if (other == null) return false;
        if ((other.role == ChatRole.user) != isOut) return false;
        final t = DateTime.fromMillisecondsSinceEpoch(other.timestampMs);
        if (!TgTime.sameDay(t, time)) return false;
        return (t.millisecondsSinceEpoch - time.millisecondsSinceEpoch).abs() <
            5 * 60 * 1000;
      }

      items.add(_Bubble(
        key: ValueKey(m.id),
        message: m,
        isOut: isOut,
        isLastInGroup: !sameGroup(next),
        groupedTop: sameGroup(prev),
        showAvatar: !sameGroup(next),
        avatarName: session.title,
        fontScale: fontScale,
        streamingCursor: false,
        selecting: _selecting,
        selected: _selected.contains(m.id),
        onTapSelect: () {
          setState(() {
            if (!_selected.remove(m.id)) _selected.add(m.id);
            if (_selected.isEmpty) _selecting = false;
          });
        },
        onLongPress: _selecting
            ? () => setState(() {
                  if (!_selected.remove(m.id)) _selected.add(m.id);
                  if (_selected.isEmpty) _selecting = false;
                })
            : () => _showMessageActions(session, m),
        onQuote: (text) => setState(() => _quoteText = text),
        onDoubleTap: context.read<SettingsController>().config.doubleTapCopy
            ? () => _copyMessage(m)
            : null,
        onOpenImage: m.imagePath == null ? null : () => _viewImage(m.imagePath!),
        onShowSources: () {
          final list = m.meta['search'];
          if (list is List) {
            _showSources([
              for (final s in list)
                if (s is Map) s.cast<String, dynamic>(),
            ]);
          }
        },
        onOpenRecord: () => _openRecord(m),
        onOpenText: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChatRecordScreen.text(title: '全文', text: m.content),
        )),
      ));
    }

    if (_streaming) {
      items.add(_Bubble(
        message: ChatMessage(
          id: 'stream',
          role: ChatRole.assistant,
          content: _streamText,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          meta: {
            if (_streamReasoning.isNotEmpty) 'reasoning': _streamReasoning,
            if (_streamTool.isNotEmpty) 'running': _streamTool,
          },
        ),
        isOut: false,
        isLastInGroup: true,
        groupedTop: false,
        showAvatar: true,
        avatarName: session.title,
        fontScale: fontScale,
        streamingCursor: true,
        onLongPress: null,
      ));
    }
    return items;
  }
}

/// 空会话提示。
class _EmptyChat extends StatelessWidget {
  const _EmptyChat({
    required this.pal,
    required this.model,
    this.personaName = '',
    this.tagline = '',
    this.colorSeed = 0,
  });

  final TgPalette pal;
  final String model;
  final String personaName;
  final String tagline;
  final int colorSeed;

  @override
  Widget build(BuildContext context) {
    final hasPersona = personaName.isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasPersona) ...[
              TgAvatar(
                name: personaName,
                size: 64,
                colorSeed: colorSeed,
              ),
              const SizedBox(height: 12),
              Text(
                personaName,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: pal.primaryText,
                ),
              ),
              if (tagline.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  tagline,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: pal.secondaryText),
                ),
              ],
              const SizedBox(height: 16),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: pal.dateChip,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                '当前模型：$model',
                style: TextStyle(fontSize: 12.5, color: pal.chipText),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              hasPersona ? '发一条消息，它会以这个身份回你' : '发一条消息开始对话',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: pal.chipText),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单条气泡。
class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.isOut,
    required this.isLastInGroup,
    required this.groupedTop,
    required this.showAvatar,
    required this.avatarName,
    required this.fontScale,
    required this.streamingCursor,
    required this.onLongPress,
    this.selecting = false,
    this.selected = false,
    this.onTapSelect,
    this.onQuote,
    this.onDoubleTap,
    this.onOpenImage,
    this.onShowSources,
    this.onOpenRecord,
    this.onOpenText,
  });

  final ChatMessage message;
  final bool isOut;
  final bool isLastInGroup;
  final bool groupedTop;
  final bool showAvatar;
  final String avatarName;
  final double fontScale;
  final bool streamingCursor;
  final VoidCallback? onLongPress;

  /// 多选模式。
  final bool selecting;
  final bool selected;
  final VoidCallback? onTapSelect;

  /// 拖拽引用（把这条消息拖到输入栏）。
  final ValueChanged<String>? onQuote;

  /// 双击气泡复制。
  final VoidCallback? onDoubleTap;

  /// 点开气泡里的图片 / 视频。
  final VoidCallback? onOpenImage;

  /// 查看「这条消息联网搜到了哪些来源」。
  final VoidCallback? onShowSources;

  /// 合并转发卡片点开。
  final VoidCallback? onOpenRecord;

  /// 长文全屏阅读。
  final VoidCallback? onOpenText;

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    final screenW = MediaQuery.sizeOf(context).width;
    final maxW = screenW * TgSize.maxBubbleFactor;
    final bubbleColor = isOut ? p.outBubble : p.inBubble;
    final textColor = isOut ? p.outBubbleText : p.inBubbleText;
    final timeColor = isOut ? p.outTime : p.inTime;

    final radius = BorderRadius.only(
      topLeft: Radius.circular(groupedTop ? 12 : 12),
      topRight: const Radius.circular(12),
      bottomLeft: Radius.circular(isLastInGroup && !isOut ? 4 : 12),
      bottomRight: Radius.circular(isLastInGroup && isOut ? 4 : 12),
    );

    final reasoning = (message.meta['reasoning'] ?? '').toString();

    // 撤回：留占位，不显示原文。
    if (message.meta['revoked'] == true) {
      return Padding(
        padding: EdgeInsets.only(
          top: groupedTop ? 2 : 7,
          left: isOut ? 46 : 54,
          right: isOut ? 54 : 46,
        ),
        child: Row(
          mainAxisAlignment:
              isOut ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                '${isOut ? '你' : '对方'}撤回了一条消息',
                style: TextStyle(
                  fontSize: 12.5,
                  fontStyle: FontStyle.italic,
                  color: p.secondaryText,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 合并转发：一张「聊天记录」卡片。
    final merged = message.meta['merged'];
    if (merged is List) {
      return Padding(
        padding: EdgeInsets.only(
          top: groupedTop ? 2 : 7,
          left: isOut ? 46 : 8,
          right: isOut ? 8 : 46,
        ),
        child: Row(
          mainAxisAlignment:
              isOut ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: GestureDetector(
                onTap: onOpenRecord,
                child: Container(
                  constraints: BoxConstraints(maxWidth: maxW),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(
                    color: bubbleColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.forum_outlined, size: 16, color: textColor),
                          const SizedBox(width: 6),
                          Text(
                            '聊天记录',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: textColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${merged.length} 条 · 点击查看',
                        style: TextStyle(fontSize: 12, color: timeColor),
                      ),
                      if (merged.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          (merged.first is Map
                                  ? '${(merged.first as Map)['content'] ?? ''}'
                                  : '')
                              .replaceAll('\n', ' '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: timeColor),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final dimBrackets =
        context.select<SettingsController, bool>((s) => s.config.bracketDim);
    final bodySpans = _contentSpans(
      message.content,
      TextStyle(fontSize: 16 * fontScale, height: 1.28, color: textColor),
      dimBrackets ? p.inTime : null,
    );

    final content = Container(
      constraints: BoxConstraints(maxWidth: maxW),
      padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
      decoration: BoxDecoration(
        color: bubbleColor,
        borderRadius: radius,
        boxShadow: p.isDark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x12000000),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reasoning.isNotEmpty) _ReasoningBlock(text: reasoning, pal: p),
          if (message.meta['tools'] is List)
            _ToolBlock(
              tools: (message.meta['tools'] as List)
                  .whereType<Map>()
                  .map((e) => e.cast<String, dynamic>())
                  .toList(),
              pal: p,
            ),
          if ((message.meta['running'] ?? '').toString().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(strokeWidth: 1.6, color: p.accent),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      '${message.meta['running']}…',
                      style: TextStyle(fontSize: 12.5, color: timeColor),
                    ),
                  ),
                ],
              ),
            ),
          if (message.imagePath != null && message.imagePath!.isNotEmpty)
            _MediaTile(
              path: message.imagePath!,
              isVideo: message.meta['mediaType'] == 'video',
              onTap: onOpenImage,
            ),
          if (message.meta['search'] is List)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: GestureDetector(
                onTap: onShowSources,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.public, size: 12, color: p.accent),
                      const SizedBox(width: 4),
                      Text(
                        '联网搜索 · ${(message.meta['search'] as List).length} 条来源',
                        style: TextStyle(fontSize: 12, color: p.accent),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (message.content.isEmpty && streamingCursor)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: TypingDots(size: 5, color: p.inTime),
            )
          else
            Text.rich(
              TextSpan(
                children: [
                  ...bodySpans,
                  if (streamingCursor)
                    TextSpan(
                      text: ' ▍',
                      style: TextStyle(
                        fontSize: 16 * fontScale,
                        color: p.accent,
                      ),
                    ),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.bottom,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8, top: 3),
                      child: _Meta(
                        time: message.timestampMs,
                        color: timeColor,
                        favorite: message.favorite,
                        interrupted: message.meta['interrupted'] == true,
                        accent: p.accent,
                      ),
                    ),
                  ),
                ],
              ),
              // 超长消息先折叠，长按有「全屏阅读」看全文。
              maxLines: message.content.length > 420 ? 12 : null,
              overflow: message.content.length > 420
                  ? TextOverflow.ellipsis
                  : TextOverflow.clip,
            ),
        ],
      ),
    );

    final bubble = Stack(
      clipBehavior: Clip.none,
      children: [
        content,
        if (isLastInGroup)
          Positioned(
            left: isOut ? null : -7,
            right: isOut ? -7 : null,
            bottom: 0,
            child: CustomPaint(
              size: const Size(TgSize.tailWidth, TgSize.tailHeight),
              painter: BubbleTailPainter(color: bubbleColor, isOut: isOut),
            ),
          ),
      ],
    );

    final row = Padding(
      padding: EdgeInsets.only(
        top: groupedTop ? 2 : 7,
        left: isOut ? 46 : 8,
        right: isOut ? 8 : 46,
      ),
      child: Row(
        mainAxisAlignment: isOut ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isOut)
            SizedBox(
              width: 36,
              child: showAvatar
                  ? Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 1),
                        child: TgAvatar(name: avatarName, size: 30),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          Flexible(
            child: GestureDetector(
              onLongPress: onLongPress,
              onDoubleTap: onDoubleTap,
              child: bubble,
            ),
          ),
        ],
      ),
    );

    // 多选模式：点整行切换勾选。
    if (selecting) {
      return GestureDetector(
        onTap: onTapSelect,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          children: [
            row,
            Positioned(
              left: isOut ? 12 : 48,
              top: 10,
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: selected ? p.accent : Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? p.accent : p.secondaryText,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check, size: 14, color: Colors.white)
                    : null,
              ),
            ),
          ],
        ),
      );
    }

    // 拖拽引用：长按抓起，拖到底部输入栏；原地松手就当作要打开菜单。
    if (onQuote != null && message.content.trim().isNotEmpty) {
      return LongPressDraggable<String>(
        data: message.content,
        delay: const Duration(milliseconds: 200),
        feedback: Material(
          color: Colors.transparent,
          child: Container(
            constraints: BoxConstraints(maxWidth: maxW),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Text(
              message.content,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, color: textColor),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: row),
        onDragEnd: (details) {
          if (!details.wasAccepted) onLongPress?.call();
        },
        child: row,
      );
    }

    return row;
  }
}

/// 气泡里的图片 / 视频缩略图。
class _MediaTile extends StatelessWidget {
  const _MediaTile({
    required this.path,
    required this.isVideo,
    this.onTap,
  });

  final String path;
  final bool isVideo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    if (!file.existsSync()) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Text(
          isVideo ? '（视频文件已不存在）' : '（图片已不存在）',
          style: TextStyle(fontSize: 12.5, color: TgTheme.of(context).secondaryText),
        ),
      );
    }
    Widget child;
    if (isVideo) {
      child = Container(
        width: 210,
        height: 122,
        color: const Color(0xFF1C1F24),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.play_circle_fill,
                size: 42, color: Colors.white),
            const SizedBox(height: 6),
            const Text('视频', style: TextStyle(fontSize: 12, color: Colors.white70)),
          ],
        ),
      );
    } else {
      child = Image.file(
        file,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          width: 210,
          height: 122,
          color: const Color(0x1F000000),
          alignment: Alignment.center,
          child: const Icon(Icons.broken_image_outlined, size: 32),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 这条回复用到的工具调用：默认只显示一行，点开看参数和结果。
class _ToolBlock extends StatefulWidget {
  const _ToolBlock({required this.tools, required this.pal});

  final List<Map<String, dynamic>> tools;
  final TgPalette pal;

  @override
  State<_ToolBlock> createState() => _ToolBlockState();
}

class _ToolBlockState extends State<_ToolBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.pal;
    final names = [
      for (final t in widget.tools) (t['name'] ?? '').toString(),
    ];
    final failed = widget.tools.any((t) => t['ok'] == false);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() => _open = !_open),
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          decoration: BoxDecoration(
            color: p.isDark ? const Color(0x14FFFFFF) : const Color(0x0F000000),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    failed ? Icons.error_outline : Icons.build_circle_outlined,
                    size: 14,
                    color: failed ? p.danger : p.secondaryText,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '调用了 ${names.length} 个工具：${names.join('、')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: p.secondaryText),
                    ),
                  ),
                  Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: p.secondaryText,
                  ),
                ],
              ),
              if (_open)
                for (final t in widget.tools)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${(t['name'] ?? '').toString()}  ${t['ok'] == false ? '失败' : '完成'}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: t['ok'] == false ? p.danger : p.secondaryText,
                          ),
                        ),
                        if ((t['args'] ?? '').toString().isNotEmpty)
                          Text(
                            '参数：${t['args']}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.secondaryText),
                          ),
                        if ((t['result'] ?? '').toString().isNotEmpty)
                          Text(
                            '结果：${t['result']}',
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.secondaryText),
                          ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 时间 + 收藏/中断标记。
class _Meta extends StatelessWidget {
  const _Meta({
    required this.time,
    required this.color,
    required this.favorite,
    required this.interrupted,
    required this.accent,
  });

  final int time;
  final Color color;
  final bool favorite;
  final bool interrupted;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = DateTime.fromMillisecondsSinceEpoch(time);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (interrupted)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: Icon(Icons.error_outline, size: 11, color: color),
          ),
        if (favorite)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: Icon(Icons.bookmark, size: 11, color: accent),
          ),
        Text(
          TgTime.clock(t),
          style: TextStyle(fontSize: 11.5, color: color, height: 1.1),
        ),
      ],
    );
  }
}

/// 思考过程：默认折叠，点开看全文。
class _ReasoningBlock extends StatefulWidget {
  const _ReasoningBlock({required this.text, required this.pal});

  final String text;
  final TgPalette pal;

  @override
  State<_ReasoningBlock> createState() => _ReasoningBlockState();
}

class _ReasoningBlockState extends State<_ReasoningBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => setState(() => _open = !_open),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.psychology_outlined, size: 13, color: p.secondaryText),
                const SizedBox(width: 4),
                Text(
                  _open ? '收起思考过程' : '思考过程 · ${widget.text.length} 字',
                  style: TextStyle(fontSize: 12, color: p.secondaryText),
                ),
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 15,
                  color: p.secondaryText,
                ),
              ],
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                widget.text,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: p.secondaryText,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 底部输入栏：圆角输入框 + 发送/停止。
class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.focus,
    required this.streaming,
    required this.hasText,
    required this.onSend,
    required this.onAttach,
    required this.onEmoji,
    this.dragHover = false,
    this.quote = '',
    this.onClearQuote,
    this.webOn = false,
    this.onToggleWeb,
    this.attachPath,
    this.attachIsVideo = false,
    this.onRemoveAttach,
    this.showCharCount = false,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool streaming;
  final bool hasText;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final VoidCallback onEmoji;

  /// 这条消息发出前先联网搜索。
  final bool webOn;
  final VoidCallback? onToggleWeb;

  /// 待发送的图片 / 视频。
  final String? attachPath;
  final bool attachIsVideo;
  final VoidCallback? onRemoveAttach;

  /// 输入框上方显示字数。
  final bool showCharCount;

  /// 有消息正被拖到输入栏上方。
  final bool dragHover;

  /// 拖进来的引用内容。
  final String quote;
  final VoidCallback? onClearQuote;

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    return Container(
      color: p.appBar,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dragHover)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 7),
                color: p.accentSoft,
                child: Text(
                  '松手引用这条消息',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: p.accent),
                ),
              ),
            if (quote.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 0),
                child: Row(
                  children: [
                    Container(
                      width: 2,
                      height: 26,
                      color: p.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        quote.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: p.secondaryText),
                      ),
                    ),
                    GestureDetector(
                      onTap: onClearQuote,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded,
                            size: 16, color: p.secondaryText),
                      ),
                    ),
                  ],
                ),
              ),
            Container(height: 0.5, color: p.divider),
            if (showCharCount && controller.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 5, 16, 0),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${controller.text.characters.length} / 4096',
                    style: TextStyle(fontSize: 11.5, color: p.secondaryText),
                  ),
                ),
              ),
            if (attachPath != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 72,
                          height: 72,
                          child: attachIsVideo
                              ? Container(
                                  color: const Color(0xFF1C1F24),
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.play_circle_fill,
                                      size: 30, color: Colors.white),
                                )
                              : Image.file(
                                  File(attachPath!),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(
                                    color: p.searchField,
                                    child: const Icon(Icons.broken_image_outlined,
                                        size: 26),
                                  ),
                                ),
                        ),
                      ),
                      Positioned(
                        right: -6,
                        top: -6,
                        child: GestureDetector(
                          onTap: onRemoveAttach,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: p.isDark ? const Color(0xFF2B3036) : const Color(0xFF6B7178),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close,
                                size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 8, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    onPressed: onAttach,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    icon: Icon(Icons.attach_file, size: 24, color: p.secondaryText),
                  ),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 40),
                      padding: const EdgeInsets.only(left: 12, right: 6),
                      decoration: BoxDecoration(
                        color: p.searchField,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: controller,
                              focusNode: focus,
                              minLines: 1,
                              maxLines: 5,
                              textCapitalization: TextCapitalization.sentences,
                              keyboardType: TextInputType.multiline,
                              inputFormatters: [
                                LengthLimitingTextInputFormatter(4096),
                              ],
                              style: TextStyle(
                                fontSize: 16,
                                color: p.primaryText,
                                height: 1.3,
                              ),
                              cursorColor: p.accent,
                              decoration: InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                hintText: '发消息',
                                hintStyle: TextStyle(
                                  fontSize: 16,
                                  color: p.secondaryText,
                                ),
                                contentPadding:
                                    const EdgeInsets.symmetric(vertical: 10),
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: onEmoji,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 4, right: 4, top: 10, bottom: 10),
                              child: Icon(Icons.emoji_emotions_outlined,
                                  size: 22, color: p.secondaryText),
                            ),
                          ),
                          if (onToggleWeb != null)
                            GestureDetector(
                              onTap: onToggleWeb,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 2, right: 4, top: 11, bottom: 11),
                                child: Icon(
                                  Icons.travel_explore_rounded,
                                  size: 21,
                                  color: webOn ? p.accent : p.secondaryText,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: streaming || hasText ? onSend : null,
                    child: AnimatedContainer(
                      duration: TgMotion.fast,
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: streaming
                            ? p.danger
                            : (hasText ? p.accent : Colors.transparent),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        streaming
                            ? Icons.stop_rounded
                            : (hasText ? Icons.send_rounded : Icons.mic_none_rounded),
                        size: streaming ? 22 : (hasText ? 21 : 26),
                        color: streaming || hasText ? Colors.white : p.secondaryText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 把「（动作）（旁白）」这类括号内容拆成灰色 span。
/// dimColor 为 null 时原样返回一段，不做任何拆分。
List<InlineSpan> _contentSpans(String text, TextStyle style, Color? dimColor) {
  if (dimColor == null || text.isEmpty) {
    return [TextSpan(text: text, style: style)];
  }
  final pattern = RegExp(r'[（(【][^（()）【】\n]*[）)】]');
  final spans = <InlineSpan>[];
  var index = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > index) {
      spans.add(TextSpan(text: text.substring(index, m.start), style: style));
    }
    spans.add(TextSpan(
      text: text.substring(m.start, m.end),
      style: style.copyWith(color: dimColor),
    ));
    index = m.end;
  }
  if (index < text.length) {
    spans.add(TextSpan(text: text.substring(index), style: style));
  }
  return spans;
}

/// 全屏看图：点一下关闭。
class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child: Image.file(File(path)),
          ),
        ),
      ),
    );
  }
}