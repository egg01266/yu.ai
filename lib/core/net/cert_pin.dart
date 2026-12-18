import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 服务器证书指纹（DER SHA-256，大写十六进制、冒号分隔）。
class CertPin {
  CertPin._();

  static String fingerprint(Uint8List der) {
    final digest = sha256.convert(der).bytes;
    return digest
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  static String _key(String host, int port) => 'cert_pin_$host:$port';

  /// 读取已固定的指纹；没固定过返回 null。
  static Future<String?> read(String host, int port) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key(host, port));
  }

  /// 固定指纹（首次信任后调用）。
  static Future<void> save(String host, int port, String fingerprint) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(host, port), fingerprint);
  }

  static Future<void> clear(String host, int port) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(host, port));
  }
}

/// 会话 / 连接参数，持久化在本地，方便下次直接重连。
class OctAccount {
  String host;
  int port;
  String inviteToken;

  /// 昵称（登录成功后服务端也会下发）。
  String name;

  /// 账号名，游客为空。
  String username;

  /// 会话 token，服务端登录/注册时轮换下发。
  String sessionToken;

  /// 自己的 uid。
  String uid;

  OctAccount({
    this.host = '',
    this.port = 7777,
    this.inviteToken = '',
    this.name = '',
    this.username = '',
    this.sessionToken = '',
    this.uid = '',
  });

  /// 有 session token 才能免密恢复登录。
  bool get canResume => sessionToken.isNotEmpty;

  Map<String, dynamic> toMap() => {
        'host': host,
        'port': port,
        'inviteToken': inviteToken,
        'name': name,
        'username': username,
        'sessionToken': sessionToken,
        'uid': uid,
      };

  factory OctAccount.fromMap(Map<String, dynamic> m) => OctAccount(
        host: (m['host'] as String?) ?? '',
        port: (m['port'] as num?)?.toInt() ?? 7777,
        inviteToken: (m['inviteToken'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        username: (m['username'] as String?) ?? '',
        sessionToken: (m['sessionToken'] as String?) ?? '',
        uid: (m['uid'] as String?) ?? '',
      );

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('oct_account', jsonEncode(toMap()));
  }

  static Future<OctAccount> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('oct_account');
    if (raw == null || raw.isEmpty) return OctAccount();
    try {
      final map = jsonDecode(raw);
      if (map is Map) return OctAccount.fromMap(map.cast<String, dynamic>());
    } catch (_) {
      // 记录坏了就当没登录过。
    }
    return OctAccount();
  }

  Future<void> clearSession() async {
    sessionToken = '';
    uid = '';
    await save();
  }
}
