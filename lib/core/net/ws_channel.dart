import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// 在一条已经建好的 socket（通常是 TLS）上跑 WebSocket 握手和分帧。
///
/// 为什么要这层：手机系统网络栈、公司代理和未来的 Web 端都更愿意走
/// 443 + WSS，而我们的协议帧就是「一行一个 JSON」。这里把 WS 解成
/// 字节流交给上层的行解析器，写出去的每个完整行打成一个文本帧，
/// 协议层因此一行都不用改。
class WsChannel {
  WsChannel({
    required this.socket,
    required this.host,
    required this.port,
    this.path = '/ws',
  });

  final Socket socket;
  final String host;
  final int port;
  final String path;

  final StreamController<List<int>> _out =
      StreamController<List<int>>.broadcast();
  final Completer<void> _ready = Completer<void>();

  StreamSubscription<Uint8List>? _sub;
  final List<int> _buf = <int>[];
  final List<int> _msg = <int>[];
  bool _handshakeDone = false;
  bool _closed = false;
  String? _failure;

  /// 服务端回 101 之前不要写业务帧。
  Future<void> get ready => _ready.future;
  Stream<List<int>> get bytes => _out.stream;
  bool get isClosed => _closed;

  static final Random _rand = Random.secure();

  Future<void> start() async {
    final keyBytes = List<int>.generate(16, (_) => _rand.nextInt(256));
    final key = base64.encode(keyBytes);
    _requestKey = key;
    final req = StringBuffer()
      ..write('GET $path HTTP/1.1\r\n')
      ..write('Host: $host:$port\r\n')
      ..write('Upgrade: websocket\r\n')
      ..write('Connection: Upgrade\r\n')
      ..write('Sec-WebSocket-Key: $key\r\n')
      ..write('Sec-WebSocket-Version: 13\r\n')
      ..write('\r\n');
    socket.add(utf8.encode(req.toString()));
    await socket.flush();

    _sub = socket.listen(
      _onData,
      onError: (Object e) => _fail('网络错误：$e'),
      onDone: () => _fail('连接已断开'),
      cancelOnError: true,
    );

    try {
      await _ready.future.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      _fail('WebSocket 握手超时');
      throw const SocketException('WebSocket 握手超时');
    }
  }

  // ------------------------------------------------------------ 读：握手 + 解帧

  void _onData(Uint8List data) {
    if (_closed) return;
    _buf.addAll(data);
    if (!_handshakeDone) {
      if (!_parseHandshake()) return;
    }
    _parseFrames();
  }

  bool _parseHandshake() {
    final end = _indexOfHeaderEnd(_buf);
    if (end < 0) {
      if (_buf.length > 32 * 1024) _fail('WebSocket 握手响应过大');
      return false;
    }
    final head = latin1.decode(_buf.sublist(0, end));
    _buf.removeRange(0, end + 4);
    final lines = head.split('\r\n');
    if (lines.isEmpty || !lines.first.contains(' 101 ')) {
      _fail('服务端拒绝 WebSocket 升级：${lines.isEmpty ? '' : lines.first}');
      return false;
    }
    String? accept;
    for (final line in lines.skip(1)) {
      final i = line.indexOf(':');
      if (i <= 0) continue;
      final name = line.substring(0, i).trim().toLowerCase();
      if (name == 'sec-websocket-accept') {
        accept = line.substring(i + 1).trim();
      }
    }
    if (accept != null && accept != WsAccept.of(_requestKey!)) {
      _fail('WebSocket 握手校验失败（响应被篡改？）');
      return false;
    }
    _handshakeDone = true;
    if (!_ready.isCompleted) _ready.complete();
    return true;
  }

  String? _requestKey;

  static int _indexOfHeaderEnd(List<int> b) {
    for (var i = 3; i < b.length; i++) {
      if (b[i] == 10 && b[i - 1] == 13 && b[i - 2] == 10 && b[i - 3] == 13) {
        return i - 3;
      }
    }
    return -1;
  }

  void _parseFrames() {
    while (!_closed) {
      if (_buf.length < 2) return;
      final b0 = _buf[0];
      final b1 = _buf[1];
      final fin = (b0 & 0x80) != 0;
      final op = b0 & 0x0F;
      final masked = (b1 & 0x80) != 0;
      var len = b1 & 0x7F;
      var offset = 2;

      if (len == 126) {
        if (_buf.length < offset + 2) return;
        len = (_buf[offset] << 8) | _buf[offset + 1];
        offset += 2;
      } else if (len == 127) {
        if (_buf.length < offset + 8) return;
        var v = 0;
        for (var i = 0; i < 8; i++) {
          v = (v << 8) | _buf[offset + i];
        }
        if (v > 4 * 1024 * 1024) {
          _fail('服务端发来超大帧');
          return;
        }
        len = v;
        offset += 8;
      }

      var maskKey = const <int>[];
      if (masked) {
        if (_buf.length < offset + 4) return;
        maskKey = _buf.sublist(offset, offset + 4);
        offset += 4;
      }
      if (_buf.length < offset + len) return;

      final payload = _buf.sublist(offset, offset + len);
      if (masked) {
        for (var i = 0; i < payload.length; i++) {
          payload[i] ^= maskKey[i & 3];
        }
      }
      _buf.removeRange(0, offset + len);

      switch (op) {
        case 0x0: // continuation
          _msg.addAll(payload);
          if (fin) _flushMessage();
          break;
        case 0x1:
        case 0x2:
          _msg
            ..clear()
            ..addAll(payload);
          if (fin) _flushMessage();
          break;
        case 0x8: // close
          _sendFrame(0x8, const []);
          _fail('服务端关闭了连接');
          return;
        case 0x9: // ping
          _sendFrame(0xA, payload);
          break;
        case 0xA: // pong
          break;
        default:
          _fail('不认识的控制帧：$op');
          return;
      }
    }
  }

  void _flushMessage() {
    if (_msg.isEmpty) return;
    final line = List<int>.from(_msg);
    _msg.clear();
    if (line.last != 0x0A) line.add(0x0A);
    if (!_out.isClosed) _out.add(line);
  }

  // ------------------------------------------------------------ 写：文本帧

  /// 传入的字符串可以带也可以不带结尾换行；内部按行切分逐条发送。
  void sendText(String text) {
    if (_closed) throw const SocketException('连接已断开');
    for (final line in text.split('\n')) {
      if (line.isEmpty) continue;
      _sendFrame(0x1, utf8.encode(line));
    }
  }

  void _sendFrame(int op, List<int> payload) {
    if (_closed && op != 0x8) return;
    final head = <int>[];
    head.add(0x80 | op);
    final n = payload.length;
    if (n < 126) {
      head.add(0x80 | n);
    } else if (n <= 0xFFFF) {
      head.add(0x80 | 126);
      head.add(n >> 8);
      head.add(n & 0xFF);
    } else {
      head.add(0x80 | 127);
      for (var shift = 56; shift >= 0; shift -= 8) {
        head.add((n >> shift) & 0xFF);
      }
    }
    final key = List<int>.generate(4, (_) => _rand.nextInt(256));
    head.addAll(key);
    final masked = List<int>.generate(n, (i) => payload[i] ^ key[i & 3]);
    try {
      socket.add(head);
      socket.add(masked);
    } catch (_) {
      _fail('连接已断开');
    }
  }

  // ------------------------------------------------------------ 关闭

  void _fail(String reason) {
    if (_closed) return;
    _closed = true;
    _failure = reason;
    if (!_ready.isCompleted) _ready.completeError(SocketException(reason));
    if (!_out.isClosed) {
      _out.addError(SocketException(reason));
      unawaited(_out.close());
    }
    unawaited(_sub?.cancel());
    try {
      socket.destroy();
    } catch (_) {}
  }

  String? get failure => _failure;

  Future<void> close() async {
    if (_closed) return;
    _sendFrame(0x8, const []);
    _closed = true;
    await _sub?.cancel();
    if (!_out.isClosed) await _out.close();
    try {
      socket.destroy();
    } catch (_) {}
  }

  /// 从 host 里剥掉 wss:// 之类的前缀，返回 (干净主机, 是否 WSS)。
  static (String, bool, String) parseEndpoint(String raw) {
    var s = raw.trim();
    var ws = false;
    var path = '/ws';
    final lower = s.toLowerCase();
    for (final scheme in const ['wss://', 'https://', 'ws://', 'http://']) {
      if (lower.startsWith(scheme)) {
        ws = scheme == 'wss://' || scheme == 'https://';
        s = s.substring(scheme.length);
        final slash = s.indexOf('/');
        if (slash >= 0) {
          path = s.substring(slash);
          s = s.substring(0, slash);
        }
        break;
      }
    }
    // 去掉可能写进来的端口：IPv6 用 [::1]:443，普通主机用 host:443。
    if (s.startsWith('[')) {
      final close = s.indexOf(']');
      if (close > 0) s = s.substring(1, close);
    } else {
      final colon = s.lastIndexOf(':');
      if (colon > 0 && int.tryParse(s.substring(colon + 1)) != null) {
        s = s.substring(0, colon);
      }
    }
    return (s, ws, path);
  }
}

/// 只需要 Sec-WebSocket-Accept 的 SHA-1，单独实现，避免为一个哈希加依赖。
class WsAccept {
  static String of(String key) {
    final bytes = utf8.encode('$key${'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'}');
    return base64.encode(sha1(bytes));
  }

  static List<int> sha1(List<int> input) {
    final ml = input.length * 8;
    final withPad = <int>[...input, 0x80];
    while (withPad.length % 64 != 56) {
      withPad.add(0);
    }
    for (var i = 7; i >= 0; i--) {
      withPad.add((ml >> (i * 8)) & 0xFF);
    }

    var h0 = 0x67452301, h1 = 0xEFCDAB89, h2 = 0x98BADCFE;
    var h3 = 0x10325476, h4 = 0xC3D2E1F0;

    for (var chunk = 0; chunk < withPad.length; chunk += 64) {
      final w = List<int>.filled(80, 0);
      for (var i = 0; i < 16; i++) {
        w[i] = (withPad[chunk + i * 4] << 24) |
            (withPad[chunk + i * 4 + 1] << 16) |
            (withPad[chunk + i * 4 + 2] << 8) |
            withPad[chunk + i * 4 + 3];
      }
      for (var i = 16; i < 80; i++) {
        final x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16];
        w[i] = ((x << 1) | ((x >> 31) & 1)) & 0xFFFFFFFF;
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4;
      for (var i = 0; i < 80; i++) {
        int f, k;
        if (i < 20) {
          f = (b & c) | ((~b & 0xFFFFFFFF) & d);
          k = 0x5A827999;
        } else if (i < 40) {
          f = b ^ c ^ d;
          k = 0x6ED9EBA1;
        } else if (i < 60) {
          f = (b & c) | (b & d) | (c & d);
          k = 0x8F1BBCDC;
        } else {
          f = b ^ c ^ d;
          k = 0xCA62C1D6;
        }
        final temp = (((a << 5) | ((a >> 27) & 0x1F)) & 0xFFFFFFFF) +
            (f & 0xFFFFFFFF) +
            e +
            k +
            w[i];
        e = d;
        d = c;
        c = ((b << 30) | ((b >> 2) & 0x3FFFFFFF)) & 0xFFFFFFFF;
        b = a;
        a = temp & 0xFFFFFFFF;
      }
      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
    }

    final out = <int>[];
    for (final h in [h0, h1, h2, h3, h4]) {
      out
        ..add((h >> 24) & 0xFF)
        ..add((h >> 16) & 0xFF)
        ..add((h >> 8) & 0xFF)
        ..add(h & 0xFF);
    }
    return out;
  }
}
