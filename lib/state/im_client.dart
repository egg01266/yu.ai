import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../core/net/file_transfer.dart';
import '../core/net/oct_client.dart';
import '../core/net/text_control.dart';
import '../core/platform/keep_alive.dart';
import '../core/platform/messenger_notify.dart';
import '../core/storage/app_database.dart';
import '../models/chat_group.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import 'chat_store.dart';

/// 连接状态。
enum ImStatus { offline, connecting, authenticating, online }

/// 与服务端 `-min-build` 对齐；不兼容升级时两个客户端一起加。
const int kClientBuild = 4;

/// OctChat 协议客户端：鉴权、在线名单、私聊 / 群聊、好友、离线水位与文件。
class ImClient extends ChangeNotifier {
  ImClient({
    required this.store,
    this.onTrustCertificate,
  });

  final ChatStore store;

  /// 首次连接自签 / 未知证书时询问用户是否信任。
  final Future<bool> Function(String fingerprint)? onTrustCertificate;

  /// 登录拿到 uid 后切本地账号分区（换库 + 重载消息/收藏/待发）。
  Future<void> Function(String uid)? onAccountActivated;

  OctClient? _client;
  FileTransfer? _files;
  StreamSubscription<Map<String, dynamic>>? _pushSub;
  Completer<Map<String, dynamic>>? _helloCompleter;

  OctAccount account = OctAccount();
  ImStatus status = ImStatus.offline;
  String? lastError;

  /// 当前打开的会话（在线时收到消息不累加未读）。
  String? activeConversationId;

  /// 待我处理的好友请求：uid → 昵称。
  final Map<String, String> friendRequests = {};

  /// 服务端只推头像版本号（内容哈希前缀），图按需拉一次后缓存在这里。
  final Map<String, String> avatarVersions = {};
  final Map<String, Uint8List> avatarBytes = {};
  final Set<String> _avatarAsked = {};

  /// 某人的头像；没设过或还没拉到返回 null，界面退回字母头像。
  Uint8List? avatarFor(String uid) {
    final key = uid.trim();
    if (key.isEmpty) return null;
    return avatarBytes[key];
  }

  /// 换头像：压好的 PNG 传服务端，成功后本地立即生效。
  Future<String> setAvatar(Uint8List png, {String mime = 'image/png'}) async {
    final client = _client;
    if (client == null || !online) throw OctProtocolException('还没连上服务器');
    final b64 = base64Encode(png);
    if (b64.length > 400 * 1024) {
      throw OctProtocolException('头像太大了，换一张小一点的图');
    }
    final resp = await client.request({
      't': 'avatar.set',
      'mime': mime,
      'bin': b64,
    });
    final version = (resp['avatar'] as String?)?.trim() ?? '';
    final me = account.uid;
    if (me.isNotEmpty) {
      avatarBytes[me] = png;
      avatarVersions[me] = version;
      await _saveAvatars();
      notifyListeners();
    }
    return version;
  }

  /// 按版本号拉整张头像；同版本不重复请求，失败可下次再试。
  void _requestAvatar(String uid, String version) {
    final key = uid.trim();
    if (key.isEmpty) return;
    if (avatarBytes.containsKey(key) &&
        (avatarVersions[key] ?? '') == version) {
      return;
    }
    final client = _client;
    if (client == null || !online) return;
    final tag = '$key@$version';
    if (!_avatarAsked.add(tag)) return;
    try {
      client.send({'t': 'avatar.get', 'uid': key});
    } catch (_) {
      _avatarAsked.remove(tag);
    }
  }

  Future<void> _saveAvatars() async {
    try {
      final box = AppDatabase.instance.meta;
      final payload = <String, String>{};
      avatarBytes.forEach((uid, data) {
        payload[uid] = base64Encode(data);
      });
      await box.put('avatars', payload);
      await box.put('avatar_versions', Map<String, String>.from(avatarVersions));
    } catch (_) {
      // 落盘失败只影响下次启动快显，不影响当前会话。
    }
  }

  Future<void> _loadAvatars() async {
    try {
      final box = AppDatabase.instance.meta;
      final raw = box.get('avatars');
      if (raw is Map) {
        raw.forEach((k, v) {
          if (k is String && v is String && v.isNotEmpty) {
            try {
              avatarBytes[k] = base64Decode(v);
            } catch (_) {}
          }
        });
      }
      final vers = box.get('avatar_versions');
      if (vers is Map) {
        vers.forEach((k, v) {
          if (k is String && v is String) avatarVersions[k] = v;
        });
      }
    } catch (_) {}
  }

  bool _guest = false;
  final List<int> _offlineIds = [];
  Timer? _offlineAckTimer;

  /// 用户还处于「已登录，希望保持在线」的状态；主动退出时置 false。
  bool _wantOnline = false;
  Timer? _retryTimer;
  int _retryAttempt = 0;
  AppLifecycleListener? _lifecycle;

  /// 回到前台时如果掉线了就顺手重连（切后台被系统掐断 socket 很常见）。
  void attachLifecycle() {
    _lifecycle ??= AppLifecycleListener(onResume: _onAppResume);
  }

  void _onAppResume() {
    if (!_wantOnline || online) return;
    unawaited(ensureOnline().catchError((Object e) {
      debugPrint('[net] 回前台重连失败：$e');
    }));
  }

  /// 保证在线：已在线直接返回，否则用 session 重连。失败会抛出。
  Future<void> ensureOnline() async {
    if (online) return;
    if (!account.canResume) throw OctProtocolException('登录已失效，请重新登录');
    await resume();
  }

  /// 掉线后按 1s / 2s / 4s … 最多 30s 的间隔自动重连。
  void _scheduleReconnect() {
    if (!_wantOnline || !account.canResume) return;
    if (_retryTimer != null || status == ImStatus.connecting) return;
    final seconds = switch (_retryAttempt) {
      0 => 1,
      1 => 2,
      2 => 4,
      3 => 8,
      4 => 15,
      _ => 30,
    };
    _retryTimer = Timer(Duration(seconds: seconds), () async {
      _retryTimer = null;
      if (!_wantOnline || online) return;
      _retryAttempt++;
      try {
        await resume();
        _retryAttempt = 0;
      } catch (e) {
        debugPrint('[net] 自动重连失败：$e');
        _scheduleReconnect();
      }
    });
  }

  void _cancelReconnect() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  bool get isGuest => _guest;
  bool get online => status == ImStatus.online;

  /// 有没有可用的登录状态。界面守卫看这个而不是 online：
  /// 断线重连、切后台被系统掐断连接时，不应该把用户踢回登录页。
  bool get hasSession => account.canResume;
  String get selfUid => account.uid;
  String get selfName => account.name;
  String? get certificate => _client?.certificate;

  // ---------------------------------------------------------------- 启动

  Future<void> init() async {
    account = await OctAccount.load();
    _guest = account.sessionToken.isNotEmpty && account.username.isEmpty;
  }

  // ---------------------------------------------------------------- 登录

  /// 账号密码登录 / 注册。注册时 `name` 为昵称（1–24 字）。
  Future<void> loginWithPassword({
    required String host,
    required int port,
    required String username,
    required String password,
    String name = '',
    bool register = false,
    String inviteToken = '',
  }) async {
    await _connect(
      host: host,
      port: port,
      inviteToken: inviteToken,
      guest: false,
      hello: {
        't': 'hello',
        'client_build': kClientBuild,
        'v': 2,
        'auth_action': register ? 'register' : 'login',
        'username': username,
        'password': password,
        if (register && name.isNotEmpty) 'name': name,
      },
    );
  }

  /// 游客登录：必须携带服务端配置的官方客户端凭据。
  Future<void> loginAsGuest({
    required String host,
    required int port,
    required String appId,
    required String appKey,
    String uid = '',
    String inviteToken = '',
  }) async {
    await _connect(
      host: host,
      port: port,
      inviteToken: inviteToken,
      guest: true,
      hello: {
        't': 'hello',
        'client_build': kClientBuild,
        'v': 2,
        'auth_action': 'guest',
        'app_id': appId,
        'app_key': appKey,
        if (uid.isNotEmpty) 'uid': uid,
      },
    );
  }

  /// 用本地保存的 session token 免密恢复登录。没有 token 时抛错。
  Future<void> resume() async {
    if (!account.canResume) {
      throw OctProtocolException('登录已失效，请重新登录');
    }
    try {
      await _connect(
        host: account.host,
        port: account.port,
        inviteToken: account.inviteToken,
        guest: account.username.isEmpty,
        hello: {
          't': 'hello',
          'client_build': kClientBuild,
          'v': 2,
          'auth_action': 'session',
          'session': account.sessionToken,
        },
      );
    } on OctProtocolException catch (e) {
      // 服务端明确拒绝（会话过期 / 账号不存在）：清掉本地 token，
      // 让界面回到登录页重新登录，而不是停在连不上的主界面。
      if (e.code != null) {
        await account.clearSession();
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> _connect({
    required String host,
    required int port,
    required bool guest,
    required String inviteToken,
    required Map<String, dynamic> hello,
  }) async {
    await _teardown();
    _guest = guest;
    account
      ..host = host
      ..port = port
      ..inviteToken = inviteToken;

    status = ImStatus.connecting;
    lastError = null;
    notifyListeners();

    final client = OctClient(
      host: host,
      port: port,
      inviteToken: inviteToken,
      onTrustCertificate: onTrustCertificate,
    );
    _client = client;

    try {
      await client.connect();
      _files = FileTransfer(client);

      final helloCompleter = Completer<Map<String, dynamic>>();
      _helloCompleter = helloCompleter;

      _pushSub = client.pushes.listen((frame) {
        final type = frame['t'] as String? ?? '';
        if (type == 'welcome') {
          if (!helloCompleter.isCompleted) helloCompleter.complete(frame);
          return;
        }
        // 鉴权失败时服务端发带 code 的 error 后立即断开，直接让 hello 失败。
        if (type == 'error' && frame['code'] != null) {
          if (!helloCompleter.isCompleted) {
            helloCompleter.completeError(OctProtocolException(
              (frame['error'] as String?) ?? '登录失败',
              code: frame['code'] as String?,
              accountRequired: frame['account_required'] == true,
            ));
          }
          return;
        }
        _onPush(frame);
      });

      status = ImStatus.authenticating;
      notifyListeners();

      client.send({
        ...hello,
        'token': inviteToken.isEmpty ? null : inviteToken,
        'device': Platform.operatingSystem,
        'sync_since': store.maxSyncedMs,
        'caps': {
          'proto': [1],
          'aead': <String>[],
          'file_enc': false,
          'prekey': false,
          'privacy': false,
        },
      }..removeWhere((key, value) => value == null));

      final welcome = await helloCompleter.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () => throw OctProtocolException('登录超时，服务端没有回应'),
      );

      await _applyWelcome(welcome, guest: guest);
      _helloCompleter = null;
    } catch (e) {
      lastError = e is OctProtocolException ? e.message : '$e';
      status = ImStatus.offline;
      await _teardown();
      notifyListeners();
      rethrow;
    }
  }
  Future<void> _applyWelcome(
      Map<String, dynamic> welcome, {required bool guest}) async {
    final self = (welcome['self'] as Map?)?.cast<String, dynamic>() ?? {};
    final nextUid = (self['uid'] as String?) ?? '';
    // 换账号：先把本地库切到这个 uid 的分区，再往里写数据。
    if (nextUid.isNotEmpty && nextUid != AppDatabase.instance.accountKey) {
      await onAccountActivated?.call(nextUid);
    }
    account
      ..uid = (self['uid'] as String?) ?? ''
      ..name = (self['name'] as String?) ?? ''
      ..username = (welcome['username'] as String?) ?? ''
      ..sessionToken = (welcome['session_token'] as String?) ?? account.sessionToken;
    store.selfUid = account.uid;
    // 老版本把「自己改昵称」的广播当成了新会话，库里可能留着和自己的私聊。
    if (account.uid.isNotEmpty) {
      final selfChat = Conversation.dmId(account.uid);
      if (store.conversationOf(selfChat) != null) {
        store.deleteConversation(selfChat);
      }
    }
    if (guest) account.username = '';
    account.save();

    // 头像：先读本地缓存，再看服务端给的版本号决定要不要拉新图。
    // 换号时内存里是上一个人的头像，先清干净再读自己的那一份。
    avatarBytes.clear();
    avatarVersions.clear();
    _avatarAsked.clear();
    await _loadAvatars();
    final selfAvatar = (self['avatar'] as String?)?.trim() ?? '';
    if (account.uid.isNotEmpty && selfAvatar.isNotEmpty) {
      avatarVersions[account.uid] = selfAvatar;
      _requestAvatar(account.uid, selfAvatar);
    }

    final friends = <String>[];
    final rawFriends = welcome['friends'];
    if (rawFriends is List) {
      for (final item in rawFriends) {
        if (item is String && item.isNotEmpty) friends.add(item);
      }
    }
    store.applyFriends(friends);

    final users = welcome['users'];
    if (users is List) store.applyPresence(users);

    final groups = <ChatGroup>[];
    final rawGroups = welcome['groups'];
    if (rawGroups is List) {
      for (final item in rawGroups) {
        if (item is Map) {
          groups.add(ChatGroup.fromFrame(item.cast<String, dynamic>()));
        }
      }
    }
    store.applyGroups(groups);

    // 已读游标：我的用来压红点，对方的用来显示小勾。
    final rawReads = welcome['reads'];
    if (rawReads is List) {
      for (final item in rawReads) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final scope = (map['scope'] as String?) ?? 'dm';
        final by = (map['by'] as String?) ?? '';
        final upto = (map['upto_seq'] as num?)?.toInt() ?? 0;
        if (upto <= 0) continue;
        if (scope == 'group') {
          final gid = (map['group'] as String?) ?? '';
          if (gid.isEmpty) continue;
          store.applyReadCursor(
            Conversation.groupIdOf(gid),
            by: by,
            uptoSeq: upto,
          );
        } else {
          final peer = (map['peer'] as String?) ?? '';
          final other = (by.isNotEmpty && by != account.uid) ? by : peer;
          if (other.isEmpty) continue;
          store.applyReadCursor(
            Conversation.dmId(other),
            by: by,
            uptoSeq: upto,
          );
        }
      }
    }

    friendRequests.clear();
    final rawRequests = welcome['friend_requests'];
    if (rawRequests is List) {
      for (final item in rawRequests) {
        if (item is Map) {
          final map = item.cast<String, dynamic>();
          final uid = (map['uid'] as String?) ?? '';
          if (uid.isNotEmpty) {
            friendRequests[uid] = (map['name'] as String?) ?? uid;
          }
        }
      }
    }

    status = ImStatus.online;
    _wantOnline = true;
    _retryAttempt = 0;
    _cancelReconnect();
    // 在线后挂常驻通知，切后台不容易被系统回收。
    unawaited(AppKeepAlive.start());
    notifyListeners();
  }

  // ---------------------------------------------------------------- 推送

  void _onPush(Map<String, dynamic> frame) {
    final t = frame['t'] as String? ?? '';
    switch (t) {
      case 'presence':
        final users = frame['users'];
        if (users is List) {
          store.applyPresence(users);
          _pullAvatars(users);
        }
        break;

      case 'dm':
        _onIncomingDm(frame);
        break;

      case 'group':
        _onIncomingGroup(frame);
        break;

      case 'msg.deleted':
        _onMessageDeleted(frame);
        break;

      case 'msg.read':
        _onReadReceipt(frame);
        break;

      case 'friend.avatar':
        // 别人换了头像：只拿到版本号，图自己按需拉。
        final who = (frame['from'] as String?)?.trim() ?? '';
        final version = (frame['avatar'] as String?)?.trim() ?? '';
        if (who.isEmpty || who == account.uid) break;
        avatarVersions[who] = version;
        if (version.isEmpty) {
          avatarBytes.remove(who);
          unawaited(_saveAvatars());
          notifyListeners();
        } else {
          _requestAvatar(who, version);
          notifyListeners();
        }
        break;

      case 'avatar':
        // avatar.set / avatar.get 的回应：拿到整张图就落下来。
        final who = (frame['from'] as String?)?.trim() ?? '';
        final target = who.isEmpty ? account.uid : who;
        final version = (frame['avatar'] as String?)?.trim() ?? '';
        final bin = (frame['bin'] as String?) ?? '';
        if (target.isEmpty) break;
        if (version.isNotEmpty) avatarVersions[target] = version;
        if (bin.isEmpty) {
          avatarBytes.remove(target);
        } else {
          try {
            avatarBytes[target] = base64Decode(bin);
          } catch (_) {
            break;
          }
        }
        unawaited(_saveAvatars());
        notifyListeners();
        break;

      case 'friend.name':
        // 别人改了昵称：把我的通讯录和消息里的旧名字刷新掉。
        final who = (frame['from'] as String?)?.trim() ?? '';
        final next = (frame['name'] as String?)?.trim() ?? '';
        // 自己改昵称时服务端也会广播回来，别把它当成「新朋友」建会话。
        if (who.isEmpty || who == account.uid) break;
        if (who.isNotEmpty && next.isNotEmpty) {
          store.ensureContact(who, name: next);
          notifyListeners();
        }
        break;

      case 'groups':
        final raw = frame['groups'];
        if (raw is List) {
          final groups = <ChatGroup>[];
          for (final item in raw) {
            if (item is Map) {
              groups.add(ChatGroup.fromFrame(item.cast<String, dynamic>()));
            }
          }
          store.applyGroups(groups);
        }
        break;

      case 'group.created':
      case 'group_info':
        final info = (frame['group_info'] as Map?)?.cast<String, dynamic>();
        if (info != null) store.applyGroupInfo(ChatGroup.fromFrame(info));
        break;

      case 'friends':
        final raw = frame['friends'];
        if (raw is List) {
          store.applyFriends(
            raw.whereType<String>().toList(growable: false),
          );
        }
        final rawRequests = frame['friend_requests'];
        if (rawRequests is List) {
          friendRequests.clear();
          for (final item in rawRequests) {
            if (item is Map) {
              final map = item.cast<String, dynamic>();
              final uid = (map['uid'] as String?) ?? '';
              if (uid.isNotEmpty) {
                friendRequests[uid] = (map['name'] as String?) ?? uid;
              }
            }
          }
        }
        notifyListeners();
        break;

      case 'friend.request':
        final from = frame['from'] as String? ?? '';
        if (from.isNotEmpty) {
          friendRequests[from] = (frame['name'] as String?) ?? from;
          store.ensureContact(from, name: frame['name'] as String?);
          notifyListeners();
        }
        break;

      case 'friend.accepted':
        final from = frame['from'] as String? ?? '';
        if (from.isNotEmpty) {
          friendRequests.remove(from);
          store.ensureContact(from, name: frame['name'] as String?, isFriend: true);
          notifyListeners();
        }
        break;

      case 'file.notify':
        _onFileNotify(frame);
        break;

      case 'error':
        lastError = (frame['error'] as String?) ?? '操作失败';
        notifyListeners();
        break;

      case '_closed':
        lastError = (frame['error'] as String?) ?? '连接已断开';
        status = ImStatus.offline;
        notifyListeners();
        // 掉线不是用户操作：悄悄按退避间隔重连，界面上只显示断线横幅。
        _scheduleReconnect();
        break;

      default:
        break;
    }
  }

  /// presence 里带的是头像版本号：谁变了就顺手拉一张。
  void _pullAvatars(List<dynamic> users) {
    for (final raw in users) {
      if (raw is! Map) continue;
      final map = raw.cast<String, dynamic>();
      final uid = (map['uid'] as String?)?.trim() ?? '';
      final version = (map['avatar'] as String?)?.trim() ?? '';
      if (uid.isEmpty || uid == account.uid) continue;
      if (version.isEmpty) continue;
      if (avatarVersions[uid] == version && avatarBytes.containsKey(uid)) {
        continue;
      }
      avatarVersions[uid] = version;
      _requestAvatar(uid, version);
    }
  }

  void _onIncomingDm(Map<String, dynamic> frame) {
    final from = frame['from'] as String? ?? '';
    if (from.isEmpty) return;
    final synced = frame['sync'] == true;
    // 自己的消息被服务端回送回来：普通回声丢掉；带 sync 的是「我在别的设备上发的」，
    // 要落到本机对应会话里，这样手机发的电脑也能立刻看到。
    if (from == account.uid) {
      if (synced) _applySelfSync(frame);
      return;
    }
    final v = (frame['v'] as num?)?.toInt() ?? 1;
    if (v >= 2) {
      // v2 端到端加密信封尚未在客户端实现，收到时明确提示而不是当明文显示。
      lastError = '收到一条隐私对话消息，当前客户端还不支持解密';
      notifyListeners();
      return;
    }

    store.ensureContact(from, name: frame['name'] as String?);
    final conversation = store.ensureDm(from);

    final timestampMs =
        (frame['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    final text = (frame['text'] as String?) ?? '';
    final msgId = (frame['msg_id'] as String?) ?? '';

    // 撤回指令：0.26.5 起服务端推 msg.deleted；这里保留老客户端
    // 「【撤回】msg_id」文本约定的兼容解析。
    final recallId = TextControl.parseRecall(text);
    if (recallId != null) {
      store.recallMessage(conversation.id, recallId);
      _trackOfflineId(frame);
      notifyListeners();
      return;
    }

    // 引用回复：优先用原生的 reply_* 字段；老客户端仍可能发文本约定头。
    final quote = TextControl.parseQuote(text);
    final nativeReply = _nativeReplyOf(frame);
    final body = quote?.body ?? text;

    final added = store.addMessage(
      conversation.id,
      Message(
        id: msgId.isEmpty ? '${timestampMs}_$from' : msgId,
        msgId: msgId,
        outgoing: false,
        kind: MessageKind.text,
        content: body,
        timestampMs: timestampMs,
        queued: frame['queued'] == true,
        v: v,
        seq: (frame['seq'] as num?)?.toInt() ?? 0,
        replyName: nativeReply?.name ?? quote?.name,
        replyExcerpt: nativeReply?.excerpt ?? quote?.excerpt,
      ),
      preview: body,
      unread: activeConversationId != conversation.id &&
          ((frame['seq'] as num?)?.toInt() ?? 0) > conversation.readMine,
    );
    if (added && activeConversationId == conversation.id) {
      final upto = store.markRead(conversation.id);
      if (upto > 0) {
        unawaited(sendRead(conversationId: conversation.id, uptoSeq: upto));
      }
    }
    if (added) {
      _notifyIncoming(
        conversation,
        senderName: (frame['name'] as String?)?.trim() ?? '',
        text: body,
      );
    }
    _trackOfflineId(frame);
  }

  /// 别的设备上发出的私聊消息同步到本机：落到对应会话，标记成「我发的」，
  /// 不再当成新消息提醒。同一 msg_id 已经存在就跳过（本地回声优先）。
  void _applySelfSync(Map<String, dynamic> frame) {
    final to = (frame['to'] as String?)?.trim() ?? '';
    if (to.isEmpty) return;
    final msgId = (frame['msg_id'] as String?)?.trim() ?? '';
    if (msgId.isEmpty) return;
    final text = (frame['text'] as String?) ?? '';
    final at = (frame['at'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    final quote = TextControl.parseQuote(text);
    final nativeReply = _nativeReplyOf(frame);
    store.ensureContact(to, isFriend: true);
    final conversation = store.ensureDm(to);
    if (store.messageOf(conversation.id, msgId) != null) return;
    final body = quote?.body ?? text;
    store.addMessage(
      conversation.id,
      Message(
        id: msgId,
        msgId: msgId,
        outgoing: true,
        kind: MessageKind.text,
        content: body,
        timestampMs: at,
        state: DeliveryState.sent,
        v: (frame['v'] as num?)?.toInt() ?? 1,
        seq: (frame['seq'] as num?)?.toInt() ?? 0,
        replyName: nativeReply?.name ?? quote?.name,
        replyExcerpt: nativeReply?.excerpt ?? quote?.excerpt,
      ),
      preview: body,
      unread: false,
    );
    _trackOfflineId(frame);
    notifyListeners();
  }

  /// 来一条新消息：不在这个会话里、且 App 不在前台时发本地通知。
  /// 只带昵称和摘要，附件给个占位。
  void _notifyIncoming(
    Conversation conversation, {
    String senderName = '',
    required String text,
  }) {
    if (conversation.id == activeConversationId) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }

    final title = conversation.isGroup
        ? store.titleOf(conversation)
        : (senderName.isNotEmpty ? senderName : store.titleOf(conversation));
    var body = text.trim().replaceAll('\n', ' ');
    if (body.isEmpty) body = '[消息]';
    if (body.length > 80) body = '${body.substring(0, 80)}…';
    if (conversation.isGroup && senderName.isNotEmpty) {
      body = '$senderName：$body';
    }
    unawaited(MessengerNotify.showMessage(
      conversationId: conversation.id,
      title: title,
      body: body,
    ));
  }

  /// 原生引用字段（0.26.5）；三个字段都空时返回 null。
  ({String name, String excerpt})? _nativeReplyOf(Map<String, dynamic> frame) {
    final excerpt = (frame['reply_excerpt'] as String?)?.trim() ?? '';
    if (excerpt.isEmpty) return null;
    final name = (frame['reply_name'] as String?)?.trim() ?? '';
    return (name: name, excerpt: excerpt);
  }

  /// 服务端推 msg.deleted：按 msg_id 把本地那条改成撤回占位。
  void _onMessageDeleted(Map<String, dynamic> frame) {
    final msgId = (frame['msg_id'] as String?)?.trim() ?? '';
    if (msgId.isEmpty) {
      _trackOfflineId(frame);
      return;
    }
    final gid = (frame['group'] as String?)?.trim() ?? '';
    String conversationId;
    if (gid.isNotEmpty) {
      conversationId = Conversation.groupIdOf(gid);
    } else {
      final from = (frame['from'] as String?)?.trim() ?? '';
      // 自己其他设备撤回时，对端在 to 里；对端撤回时，对端是 from。
      final peer = from == store.selfUid
          ? ((frame['to'] as String?) ?? '').trim()
          : from;
      if (peer.isEmpty) {
        _trackOfflineId(frame);
        return;
      }
      conversationId = Conversation.dmId(peer);
    }
    if (store.recallMessage(conversationId, msgId)) {
      notifyListeners();
    }
    _trackOfflineId(frame);
  }

  void _onIncomingGroup(Map<String, dynamic> frame) {
    final info = (frame['group_info'] as Map?)?.cast<String, dynamic>();
    if (info != null) {
      store.applyGroupInfo(ChatGroup.fromFrame(info));
      return;
    }

    final gid = (frame['group'] as String?) ?? '';
    if (gid.isEmpty) return;

    final existing = store.groupOf(gid) ??
        ChatGroup(id: gid, name: gid);
    final conversation = store.ensureGroup(existing);

    final timestampMs =
        (frame['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    final text = (frame['text'] as String?) ?? '';
    final msgId = (frame['msg_id'] as String?) ?? '';
    final from = (frame['from'] as String?) ?? '';
    final name = (frame['name'] as String?) ?? '';
    if (from.isNotEmpty) {
      store.ensureContact(from, name: name);
    }

    final recallId = TextControl.parseRecall(text);
    if (recallId != null) {
      store.recallMessage(conversation.id, recallId);
      _trackOfflineId(frame);
      notifyListeners();
      return;
    }

    final quote = TextControl.parseQuote(text);
    final nativeReply = _nativeReplyOf(frame);
    final body = quote?.body ?? text;

    final added = store.addMessage(
      conversation.id,
      Message(
        id: msgId.isEmpty ? '${timestampMs}_$gid' : msgId,
        msgId: msgId,
        outgoing: false,
        kind: MessageKind.text,
        content: body,
        timestampMs: timestampMs,
        queued: frame['queued'] == true,
        seq: (frame['seq'] as num?)?.toInt() ?? 0,
        replyName: nativeReply?.name ?? quote?.name,
        replyExcerpt: nativeReply?.excerpt ?? quote?.excerpt,
        senderName: name.isEmpty ? null : name,
      ),
      preview: name.isEmpty ? body : '$name：$body',
      unread: activeConversationId != conversation.id &&
          ((frame['seq'] as num?)?.toInt() ?? 0) > conversation.readMine,
    );
    if (added && activeConversationId == conversation.id) {
      final upto = store.markRead(conversation.id);
      if (upto > 0) {
        unawaited(sendRead(conversationId: conversation.id, uptoSeq: upto));
      }
    }
    if (added) {
      _notifyIncoming(
        conversation,
        senderName: name,
        text: body,
      );
    }
    _trackOfflineId(frame);
  }

  void _onFileNotify(Map<String, dynamic> frame) {
    final file = (frame['file'] as Map?)?.cast<String, dynamic>();
    if (file == null) return;

    final fileId = (file['file_id'] as String?) ?? (file['id'] as String?) ?? '';
    if (fileId.isEmpty) return;
    final owner = (file['owner_uid'] as String?) ?? '';
    final gid = (file['group_id'] as String?) ?? '';
    final mime = (file['mime'] as String?) ?? '';
    final name = (file['display_name'] as String?) ??
        (file['file_name'] as String?) ??
        '文件';
    final size = (file['size'] as num?)?.toInt() ?? 0;
    final sha = (file['sha256'] as String?) ?? '';
    final durationMs = (file['duration_ms'] as num?)?.toInt() ?? 0;

    final Conversation conversation;
    if (gid.isNotEmpty) {
      conversation = store.ensureGroup(
        store.groupOf(gid) ?? ChatGroup(id: gid, name: gid),
      );
    } else if (owner.isNotEmpty) {
      conversation = store.ensureDm(owner);
    } else {
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final lower = mime.toLowerCase();
    final isImage = lower.startsWith('image/');
    final isVideo = lower.startsWith('video/');
    // 语音走的是普通附件通道，服务端只给 mime + 展示名；这里按 mime/扩展名认回语音，
    // 否则收端会把它当成文件（能播放，但图标是文件）。
    final nameLower = name.toLowerCase();
    final isAudio = lower.startsWith('audio/') ||
        lower.contains('ogg') ||
        lower.contains('m4a') ||
        lower.contains('mp4') ||
        nameLower.endsWith('.ogg') ||
        nameLower.endsWith('.oga') ||
        nameLower.endsWith('.wav') ||
        nameLower.endsWith('.m4a') ||
        nameLower.endsWith('.mp4') ||
        nameLower.endsWith('.aac');
    final kind = isImage
        ? MessageKind.image
        : isVideo
            ? MessageKind.video
            : isAudio
                ? MessageKind.audio
                : MessageKind.file;
    final added = store.addMessage(
      conversation.id,
      Message(
        id: fileId,
        msgId: 'file:$fileId',
        outgoing: owner == account.uid,
        kind: kind,
        content: '',
        timestampMs: now,
        fileId: fileId,
        fileName: name,
        fileSize: size,
        mime: mime,
        sha256: sha,
        durationMs: durationMs,
      ),
      preview: switch (kind) {
        MessageKind.image => '[图片]',
        MessageKind.video => '[视频]',
        MessageKind.audio => '[语音]',
        MessageKind.file => '[文件] $name',
        MessageKind.text => name,
      },
      unread: activeConversationId != conversation.id,
    );
    if (owner != account.uid && activeConversationId != conversation.id) {
      _notifyIncoming(
        conversation,
        senderName: '',
        text: switch (kind) {
          MessageKind.image => '[图片]',
          MessageKind.video => '[视频]',
          MessageKind.audio => '[语音]',
          _ => '[文件] $name',
        },
      );
    }
    // 图片和语音按默认策略自动拉下来；视频和普通文件只占位，点开才下载。
    if (added && owner != account.uid && (isImage || isAudio)) {
      unawaited(_autoFetch(conversation.id, fileId, isAudio: isAudio));
    }
  }

  /// 自动下载（图片 / 语音）：失败不打扰用户，点开时还能再拉一次。
  Future<void> _autoFetch(
    String conversationId,
    String fileId, {
    required bool isAudio,
  }) async {
    final message = store.messageOf(conversationId, 'file:$fileId');
    if (message == null) return;
    if (message.content.isNotEmpty && File(message.content).existsSync()) return;
    try {
      await downloadAttachment(
        conversationId,
        message,
        onProgress: (received, total) {
          if (total > 0) {
            store.setMessageProgress(
              conversationId,
              message.msgId,
              received / total,
            );
          }
        },
      );
      store.setMessageProgress(conversationId, message.msgId, 0);
    } catch (_) {
      store.setMessageProgress(conversationId, message.msgId, 0);
    }
    if (isAudio) notifyListeners();
  }

  /// 离线补发帧带 `offline_id`，处理完统一 ack 一次。
  void _trackOfflineId(Map<String, dynamic> frame) {
    final id = (frame['offline_id'] as num?)?.toInt();
    if (id == null || id <= 0) return;
    _offlineIds.add(id);
    _offlineAckTimer?.cancel();
    _offlineAckTimer = Timer(const Duration(milliseconds: 800), _flushOfflineAck);
  }

  Future<void> _flushOfflineAck() async {
    if (_offlineIds.isEmpty) return;
    final client = _client;
    if (client == null) return;
    final ids = List<int>.from(_offlineIds);
    _offlineIds.clear();
    try {
      await client.request({'t': 'offline.ack', 'offline_ids': ids});
    } catch (_) {
      // 失败下轮再 ack，服务端会重复补发，靠 msg_id 去重。
      _offlineIds.addAll(ids);
    }
  }

  // ---------------------------------------------------------------- 发消息

  /// 发送一条文本（由 [Outbox] 调用；本方法不插消息、只管网络）。
  ///
  /// 返回 true 表示服务端只把消息写进了离线队列，对方还没在线收到。
  /// 引用回复走原生 `reply_*` 字段（0.26.5）；老服务端会直接忽略。
  Future<bool> deliverText({
    required String conversationId,
    required String msgId,
    required String text,
    int? seq,
    String? replyTo,
    String? replyName,
    String? replyExcerpt,
  }) async {
    final client = _requireClient();
    final conversation = store.conversationOf(conversationId);
    if (conversation == null) throw OctProtocolException('会话不存在');

    final content = text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    // seq 用本地消息的时间戳，服务端原样回显，已读回执按它比较。
    final messageSeq = seq ?? now;

    final reply = <String, dynamic>{
      if ((replyTo ?? '').trim().isNotEmpty) 'reply_to': replyTo!.trim(),
      if ((replyName ?? '').trim().isNotEmpty) 'reply_name': replyName!.trim(),
      if ((replyExcerpt ?? '').trim().isNotEmpty)
        'reply_excerpt': replyExcerpt!.trim(),
    };

    final frame = conversation.isGroup
        ? await client.request({
            't': 'group.send',
            'group': conversation.groupId,
            'text': content,
            'msg_id': msgId,
            'seq': messageSeq,
            ...reply,
          })
        : await client.request({
            't': 'dm',
            'v': 1,
            'to': conversation.peerUid,
            'text': content,
            'msg_id': msgId,
            'seq': messageSeq,
            ...reply,
          });

    final queued = frame['queued'] == true;
    store.setMessageState(
      conversationId,
      msgId,
      queued ? DeliveryState.queued : DeliveryState.sent,
      queued: queued,
      timestampMs: (frame['at'] as num?)?.toInt(),
    );
    return queued;
  }

  /// 撤回自己的消息：走原生 `msg.delete`，由服务端校验窗口与归属。
  Future<void> deleteMessage({
    required String conversationId,
    required String msgId,
  }) async {
    final client = _requireClient();
    final conversation = store.conversationOf(conversationId);
    if (conversation == null) throw OctProtocolException('会话不存在');
    await client.request({
      't': 'msg.delete',
      'msg_id': msgId,
      if (conversation.isGroup) 'group': conversation.groupId,
      if (!conversation.isGroup) 'to': conversation.peerUid,
    });
  }

  /// 上报已读位置：服务端据此清掉离线红点，并给对方推 msg.read。
  Future<void> sendRead({
    required String conversationId,
    required int uptoSeq,
  }) async {
    if (uptoSeq <= 0) return;
    final client = _client;
    if (client == null || status != ImStatus.online) return;
    final conversation = store.conversationOf(conversationId);
    if (conversation == null) return;
    try {
      await client.request({
        't': 'msg.read',
        if (conversation.isGroup)
          'group': conversation.groupId
        else
          'to': conversation.peerUid,
        'upto_seq': uptoSeq,
      });
    } catch (_) {
      // 已读上报失败不打扰用户，下次进会话还会再报。
    }
  }

  /// 收到 msg.read：对方读到哪一条，用来给己方消息打小勾。
  void _onReadReceipt(Map<String, dynamic> frame) {
    final by = (frame['by'] as String?)?.trim() ?? '';
    final from = (frame['from'] as String?)?.trim() ?? '';
    final reader = by.isNotEmpty ? by : from;
    final upto = (frame['upto_seq'] as num?)?.toInt() ?? 0;
    if (upto <= 0) return;
    final gid = (frame['group'] as String?)?.trim() ?? '';
    String conversationId;
    if (gid.isNotEmpty) {
      conversationId = Conversation.groupIdOf(gid);
    } else {
      final peer = reader.isNotEmpty && reader != selfUid
          ? reader
          : ((frame['to'] as String?) ?? '').trim();
      if (peer.isEmpty) return;
      conversationId = Conversation.dmId(peer);
    }
    store.applyReadCursor(conversationId, by: reader, uptoSeq: upto);
  }

  /// 改自己的昵称（1–24 字），服务端会推给其他在线端。
  Future<void> setName(String name) async {
    final client = _requireClient();
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw OctProtocolException('昵称不能为空');
    final frame = await client.request({'t': 'name.set', 'name': trimmed});
    account.name = (frame['name'] as String?) ?? trimmed;
    account.save();
    notifyListeners();
  }

  // ---------------------------------------------------------------- 群

  Future<ChatGroup> createGroup(String name) async {
    final client = _requireClient();
    final resp = await client.request({'t': 'group.create', 'name': name.trim()});
    final info = (resp['group_info'] as Map?)?.cast<String, dynamic>();
    if (info == null) throw OctProtocolException('服务端没有返回群信息');
    final group = ChatGroup.fromFrame(info);
    store.applyGroupInfo(group);
    return group;
  }

  Future<ChatGroup> joinGroup(String groupId) async {
    final client = _requireClient();
    final resp = await client.request({
      't': 'group.join',
      'group': normalizeGroupId(groupId),
    });
    final info = (resp['group_info'] as Map?)?.cast<String, dynamic>();
    if (info == null) throw OctProtocolException('服务端没有返回群信息');
    final group = ChatGroup.fromFrame(info);
    store.applyGroupInfo(group);
    return group;
  }

  Future<void> leaveGroup(String gid) async {
    final client = _requireClient();
    await client.request({'t': 'group.leave', 'group': gid});
    store.deleteConversation(Conversation.groupIdOf(gid));
  }

  // ---------------------------------------------------------------- 好友

  /// 按账号或 UID 精确找人：服务端不再广播全站在线名单，只能搜。
  Future<List<Map<String, dynamic>>> searchAccounts(String query) async {
    final client = _requireClient();
    final frame =
        await client.request({'t': 'friend.search', 'q': query.trim()});
    final raw = frame['users'];
    final found = <Map<String, dynamic>>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) found.add(Map<String, dynamic>.from(item));
      }
    }
    return found;
  }

  Future<void> addFriend(String uid) async {
    final client = _requireClient();
    await client.request({'t': 'friend.add', 'to': uid});
  }

  Future<void> acceptFriend(String uid) async {
    final client = _requireClient();
    await client.request({'t': 'friend.accept', 'to': uid});
    friendRequests.remove(uid);
    store.ensureContact(uid, isFriend: true);
    notifyListeners();
  }

  Future<void> removeFriend(String uid) async {
    final client = _requireClient();
    await client.request({'t': 'friend.remove', 'to': uid});
    store.ensureContact(uid, isFriend: false);
    notifyListeners();
  }

  // ---------------------------------------------------------------- 文件

  /// 上传并发送一个附件（由 [Outbox] 调用；本方法不插消息、只管网络）。
  Future<UploadedFile> deliverFile({
    required String conversationId,
    required String msgId,
    required File file,
    required String fileName,
    required String mime,
    int durationMs = 0,
    void Function(int sent, int total)? onProgress,
  }) async {
    _requireClient();
    final files = _files;
    if (files == null) throw OctProtocolException('连接还没准备好');

    final conversation = store.conversationOf(conversationId);
    if (conversation == null) throw OctProtocolException('会话不存在');

    final uploaded = await files.upload(
      file: file,
      fileName: fileName,
      mime: mime,
      targetUid: conversation.isGroup ? null : conversation.peerUid,
      groupId: conversation.isGroup ? conversation.groupId : null,
      durationMs: durationMs,
      onProgress: onProgress,
    );
    store.attachUpload(
      conversationId,
      msgId,
      fileId: uploaded.fileId,
      sha256: uploaded.sha256,
      size: uploaded.size,
    );
    store.setMessageState(conversationId, msgId, DeliveryState.sent);
    return uploaded;
  }

  /// 下载附件到应用目录，校验 SHA-256 后回 `file.ack`。
  Future<String> downloadAttachment(
    String conversationId,
    Message message, {
    void Function(int received, int total)? onProgress,
  }) async {
    final files = _files;
    if (files == null) throw OctProtocolException('连接还没准备好');
    final fileId = message.fileId;
    if (fileId == null || fileId.isEmpty) {
      throw OctProtocolException('这条消息没有附件');
    }
    if (message.content.isNotEmpty && File(message.content).existsSync()) {
      return message.content;
    }

    final dir = await getApplicationSupportDirectory();
    final safeName = (message.fileName ?? fileId).replaceAll(
      RegExp(r'[^\w\u4e00-\u9fa5.\-]'),
      '_',
    );
    final path = '${dir.path}/media/${fileId}_$safeName';

    final local = await files.download(
      fileId: fileId,
      size: message.fileSize ?? 0,
      expectedSha256: message.sha256 ?? '',
      savePath: path,
      onProgress: onProgress,
    );
    store.setMessagePath(conversationId, message.msgId, local);
    return local;
  }

  // ---------------------------------------------------------------- 断开

  OctClient _requireClient() {
    final client = _client;
    if (client == null || !client.isOpen || status != ImStatus.online) {
      throw OctProtocolException('还没连上服务器');
    }
    return client;
  }

  Future<void> disconnect({bool keepAccount = true}) async {
    _wantOnline = false;
    _cancelReconnect();
    await _teardown();
    status = ImStatus.offline;
    if (!keepAccount) {
      store.selfUid = '';
    }
    notifyListeners();
  }

  Future<void> logout() async {
    _wantOnline = false;
    _cancelReconnect();
    await _teardown();
    await account.clearSession();
    status = ImStatus.offline;
    store.selfUid = '';
    await AppKeepAlive.stop();
    await MessengerNotify.clearAll();
    notifyListeners();
  }

  Future<void> _teardown() async {
    _offlineAckTimer?.cancel();
    _offlineAckTimer = null;
    await _pushSub?.cancel();
    _pushSub = null;
    await _client?.close();
    _client = null;
    _files = null;
    final helloCompleter = _helloCompleter;
    if (helloCompleter != null && !helloCompleter.isCompleted) {
      helloCompleter.completeError(OctProtocolException('连接已关闭'));
    }
    _helloCompleter = null;
  }

  @override
  void dispose() {
    _wantOnline = false;
    _cancelReconnect();
    _lifecycle?.dispose();
    _lifecycle = null;
    _teardown();
    super.dispose();
  }
}
