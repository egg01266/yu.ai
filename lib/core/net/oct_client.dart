import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'frames.dart';
import 'cert_pin.dart';
import 'ws_channel.dart';

// 协议常量与异常统一从这一层导出，调用方只 import 本文件即可。
export 'frames.dart' show OctLimits, OctProtocolException, OctFrames, normalizeGroupId;
export 'cert_pin.dart' show OctAccount;

/// 连接状态。
enum OctConnState { idle, connecting, hello, ready, closed }

/// OctChat 连接：TLS 建链、证书固定、行帧收发、`cid` 请求/响应关联。
///
/// 只负责传输层，鉴权、投递、落库在 ImClient 里做。
class OctClient {
  final String host;
  final int port;

  /// 服务端 `-token` 设置后必填。
  final String inviteToken;

  /// 首次连接自签/未知证书时询问用户是否信任；返回 false 直接断开。
  final Future<bool> Function(String fingerprint)? onTrustCertificate;

  OctClient({
    required String host,
    required this.port,
    this.inviteToken = '',
    this.onTrustCertificate,
  })  : host = _parseEndpoint(host).$1,
        _useWs = _parseEndpoint(host).$2,
        _wsPath = _parseEndpoint(host).$3;

  static (String, bool, String) _parseEndpoint(String raw) =>
      WsChannel.parseEndpoint(raw);

  /// 地址里带 `wss://` 就说明要走 WebSocket 传输，否则用原来的裸 TLS 行帧。
  final bool _useWs;
  final String _wsPath;

  SecureSocket? _socket;
  WsChannel? _ws;
  StreamSubscription<String>? _sub;
  Timer? _idleTimer;

  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final StreamController<Map<String, dynamic>> _pushes =
      StreamController<Map<String, dynamic>>.broadcast();

  OctConnState _state = OctConnState.idle;
  int _cidSeq = 0;
  String? _certificate;

  OctConnState get state => _state;
  bool get isOpen => _state == OctConnState.hello || _state == OctConnState.ready;

  /// 服务端证书指纹（DER SHA-256）。
  String? get certificate => _certificate;

  /// 异步推送帧（presence / dm / group / friend.* / file.notify / ping 之外的）。
  Stream<Map<String, dynamic>> get pushes => _pushes.stream;

  // ---------------------------------------------------------------- 建链

  Future<void> connect() async {
    if (_state != OctConnState.idle && _state != OctConnState.closed) return;
    _state = OctConnState.connecting;

    final SecureSocket socket;
    try {
      socket = await SecureSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 15),
        // 先接受任何证书，紧接着用固定指纹校验；校验不过立即断开。
        onBadCertificate: (_) => true,
      );
    } on SocketException catch (e) {
      _state = OctConnState.closed;
      throw OctProtocolException('连不上服务器：${e.osError?.message ?? e.message}');
    } on HandshakeException catch (e) {
      _state = OctConnState.closed;
      throw OctProtocolException('TLS 握手失败：${e.message}');
    } on TimeoutException {
      _state = OctConnState.closed;
      throw OctProtocolException('连接服务器超时');
    } catch (e) {
      _state = OctConnState.closed;
      throw OctProtocolException('连接服务器失败：$e');
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    _socket = socket;

    // 写端出错（切后台被系统掐掉、切网络）不会走读端的 onError，而是从
    // `done` 冒出来。这里必须接住，否则会变成未捕获异常弹崩溃框。
    unawaited(socket.done.then(
      (_) => _shutdown('连接已断开'),
      onError: (Object e) => _shutdown('网络错误：${_brief(e)}'),
    ));

    final cert = socket.peerCertificate;
    if (cert != null) {
      final fingerprint = CertPin.fingerprint(cert.der);
      _certificate = fingerprint;
      final saved = await CertPin.read(host, port);
      if (saved == null) {
        final trusted = await onTrustCertificate?.call(fingerprint) ?? false;
        if (!trusted) {
          await _hardClose();
          throw OctProtocolException('没有信任服务器证书，已取消连接');
        }
        await CertPin.save(host, port, fingerprint);
      } else if (saved != fingerprint) {
        await _hardClose();
        throw OctProtocolException(
          '服务器证书已变更（原 $saved，现 $fingerprint），已阻止连接',
        );
      }
    }

    _state = OctConnState.hello;
    _restartIdleTimer();

    Stream<List<int>> incoming;
    if (_useWs) {
      // WSS：在已经校验过证书的 TLS 连接上做 WebSocket 握手，
      // 之后读到的是解好的行帧正文，和裸 TLS 完全一样。
      final ws = WsChannel(
        socket: socket,
        host: host,
        port: port,
        path: _wsPath,
      );
      _ws = ws;
      try {
        await ws.start();
      } on Object catch (e) {
        await _hardClose();
        _state = OctConnState.closed;
        throw OctProtocolException('WebSocket 握手失败：${_brief(e)}');
      }
      incoming = ws.bytes;
    } else {
      incoming = socket.cast<List<int>>();
    }

    _sub = incoming
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onDone: () => _shutdown('连接已断开'),
          onError: (Object e) => _shutdown('网络错误：${_brief(e)}'),
          cancelOnError: true,
        );
  }

  // ---------------------------------------------------------------- 收发

  /// 发送一帧；`ping/pong` 不占服务端限速额度。
  void send(Map<String, dynamic> frame) {
    final socket = _socket;
    if (socket == null || _state == OctConnState.closed) {
      throw OctProtocolException('连接已断开');
    }
    // 未用字段直接不出现（协议字段都是 omitempty）。
    final clean = Map<String, dynamic>.from(frame)
      ..removeWhere((_, value) => value == null);
    try {
      final ws = _ws;
      if (ws != null) {
        ws.sendText(utf8.decode(OctFrames.encode(clean)));
      } else {
        socket.add(OctFrames.encode(clean));
      }
    } on SocketException catch (e) {
      // 对端已经没了：把连接标记为断开，让上层去重连，不向上抛原始异常。
      _shutdown('网络错误：${_brief(e)}');
      throw OctProtocolException('连接已断开，正在重连');
    } on TlsException catch (e) {
      _shutdown('网络错误：${_brief(e)}');
      throw OctProtocolException('连接已断开，正在重连');
    } on StateError catch (e) {
      _shutdown('网络错误：${_brief(e)}');
      throw OctProtocolException('连接已断开，正在重连');
    }
  }

  /// 发送带 `cid` 的请求并等待同 `cid` 的响应帧。
  Future<Map<String, dynamic>> request(
    Map<String, dynamic> frame, {
    Duration timeout = const Duration(seconds: 20),
  }) {
    final cid = 'c${DateTime.now().microsecondsSinceEpoch}${_cidSeq++}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[cid] = completer;
    try {
      send({...frame, 'cid': cid});
    } catch (e) {
      _pending.remove(cid);
      rethrow;
    }
    return completer.future.timeout(timeout, onTimeout: () {
      _pending.remove(cid);
      throw OctProtocolException('服务端没有响应，请检查网络');
    });
  }

  void _onLine(String line) {
    final frame = OctFrames.decode(line);
    if (frame == null) return;
    _restartIdleTimer();

    final t = frame['t'] as String? ?? '';
    if (t == 'ping') {
      // 心跳：立刻回 pong，不占额度。
      try {
        send({'t': 'pong'});
      } catch (_) {}
      return;
    }
    if (t == 'pong' || t.isEmpty) return;

    final cid = frame['cid'] as String?;
    if (cid != null) {
      final completer = _pending.remove(cid);
      if (completer != null && !completer.isCompleted) {
        if (t == 'error') {
          completer.completeError(OctProtocolException(
            (frame['error'] as String?) ?? '操作失败',
            code: frame['code'] as String?,
            accountRequired: frame['account_required'] == true,
          ));
        } else {
          completer.complete(frame);
        }
        return;
      }
    }

    if (t == 'error') {
      // 无 cid 的错误（如游客被顶下线）也走推送，由上层提示。
      if (!_pushes.isClosed) _pushes.add(frame);
      return;
    }

    if (!_pushes.isClosed) _pushes.add(frame);
  }

  void _restartIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(OctLimits.idleTimeout, () {
      _shutdown('连接空闲超时');
    });
  }

  void _shutdown(String reason) {
    if (_state == OctConnState.closed) return;
    _state = OctConnState.closed;
    _idleTimer?.cancel();
    _idleTimer = null;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    final ws = _ws;
    _ws = null;
    if (ws != null) unawaited(ws.close());
    _socket?.destroy();
    _socket = null;
    final error = OctProtocolException(reason);
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
    if (!_pushes.isClosed) _pushes.add({'t': '_closed', 'error': reason});
  }

  /// 系统错误信息很长（带 OS Error 号），日志和提示里只留一句能看懂的。
  static String _brief(Object error) {
    final text = error.toString();
    if (text.contains('Software caused connection abort')) return '连接被系统中断';
    if (text.contains('Connection reset')) return '连接被重置';
    if (text.contains('Broken pipe')) return '连接已关闭';
    if (text.contains('Connection closed')) return '连接已关闭';
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }

  Future<void> _hardClose() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    final sub = _sub;
    _sub = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {
        // 已经断开的流取消时报错无所谓。
      }
    }
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _socket?.destroy();
    _socket = null;
    _state = OctConnState.closed;
  }

  Future<void> close() async {
    if (_state == OctConnState.closed) return;
    try {
      await _hardClose();
    } finally {
      if (!_pushes.isClosed) await _pushes.close();
    }
  }
}
