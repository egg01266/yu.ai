import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/core/net/ws_channel.dart';

/// WSS 冒烟测试：真连一次服务端，注册 / 登录，收到 welcome 就算通。
/// 用法：dart run tools/ws_smoke.dart <host> <port> [user] [pass]
Future<void> main(List<String> args) async {
  final host = args.isNotEmpty ? args[0] : '127.0.0.1';
  final port = args.length > 1 ? int.parse(args[1]) : 17777;
  final user = args.length > 2 ? args[2] : 'wstest${DateTime.now().second}';
  final pass = args.length > 3 ? args[3] : 'passw0rd';

  final socket = await SecureSocket.connect(
    host,
    port,
    onBadCertificate: (_) => true,
    timeout: const Duration(seconds: 10),
  );
  final ws = WsChannel(socket: socket, host: host, port: port);
  await ws.start();
  print('WS 握手完成');

  final lines = ws.bytes
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .asBroadcastStream();

  final welcome = Completer<Map<String, dynamic>>();
  final sub = lines.listen((line) {
    final frame = jsonDecode(line) as Map<String, dynamic>;
    print('<- $frame');
    if (frame['t'] == 'welcome' && !welcome.isCompleted) welcome.complete(frame);
    if (frame['t'] == 'ping') ws.sendText('{"t":"pong"}\n');
  });

  ws.sendText(jsonEncode({
    't': 'hello',
    'v': 2,
    'auth_action': 'register',
    'username': user,
    'password': pass,
  }));

  final result = await welcome.future.timeout(const Duration(seconds: 10));
  print('welcome ok: uid=${result['uid']} name=${result['name']}');

  ws.sendText('{"t":"name.set","name":"WS 改名测试"}\n');
  await Future<void>.delayed(const Duration(seconds: 1));

  await sub.cancel();
  await ws.close();
  print('DONE');
}
