import 'dart:convert';

import 'package:http/http.dart' as http;

/// 扩展网络请求的统一出口：协议限制、域名白名单、重定向逐跳校验、体积上限。
///
/// 协议策略：公网强制 https；只有回环 / 私有网段（localhost、10/8、172.16/12、
/// 192.168/16、127/8、169.254/16）允许明文 http——那些地址没法签证书，
/// 而流量本来就不出局域网。
class PluginHttpException implements Exception {
  final String message;
  const PluginHttpException(this.message);
  @override
  String toString() => message;
}

const int kMaxRequestBody = 1024 * 1024;
const int kMaxResponseBody = 2 * 1024 * 1024;

/// 域名是否在白名单内。`*` 表示「已授予 net:http，任意域名」。
bool hostAllowed(String host, List<String> hosts) {
  final h = host.toLowerCase();
  for (final allowed in hosts) {
    if (allowed == '*') return true;
    if (h == allowed || h.endsWith('.$allowed')) return true;
  }
  return false;
}

/// 这个主机是不是「本机 / 局域网」。
///
/// 回环和私有网段没法申请证书，逼它们必须 https 等于禁止插件连本地服务。
/// 所以只对这些地址额外放行 http，公网地址仍然强制 https——降级范围
/// 严格限制在「流量根本不出局域网」的情况。
bool isLocalHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h == '::1' || h == '[::1]') return true;
  final parts = h.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255) return false;
    octets.add(n);
  }
  // 10.0.0.0/8
  if (octets[0] == 10) return true;
  // 172.16.0.0/12
  if (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) return true;
  // 192.168.0.0/16
  if (octets[0] == 192 && octets[1] == 168) return true;
  // 127.0.0.0/8
  if (octets[0] == 127) return true;
  // 169.254.0.0/16 链路本地
  if (octets[0] == 169 && octets[1] == 254) return true;
  return false;
}

/// 这个 scheme 能不能用：https 永远可以；http 只有目标是本地地址才行。
bool schemeAllowed(Uri uri) {
  if (uri.scheme == 'https') return true;
  if (uri.scheme == 'http') return isLocalHost(uri.host);
  return false;
}

Future<http.Response> pluginHttp({
  required String method,
  required Uri uri,
  required List<String> hosts,
  Map<String, String> headers = const {},
  String? body,
  String? contentType,
}) async {
  if (uri.scheme != 'https' && uri.scheme != 'http') {
    throw PluginHttpException('只支持 http / https：${uri.scheme}');
  }
  if (uri.scheme == 'http' && !isLocalHost(uri.host)) {
    throw PluginHttpException('明文 http 只允许连本机或局域网地址：${uri.host}');
  }
  if (hosts.isEmpty) {
    throw const PluginHttpException('plugin.json 没有声明 hosts，网络请求被拒绝');
  }
  final upper = method.toUpperCase();
  final payload = body ?? '';
  if (payload.length > kMaxRequestBody) {
    throw const PluginHttpException('请求体超过 1 MB 上限');
  }

  var current = uri;
  final client = http.Client();
  try {
    for (var hop = 0; hop <= 3; hop++) {
      if (!hostAllowed(current.host, hosts)) {
        throw PluginHttpException('域名不在声明白名单里：${current.host}');
      }
      final request = http.Request(upper, current)..followRedirects = false;
      request.headers.addAll(headers);
      if (upper != 'GET' && payload.isNotEmpty) {
        request.headers['Content-Type'] = contentType ?? 'application/json';
        request.body = payload;
      }
      final streamed = await client.send(request).timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamed);
      if (response.bodyBytes.length > kMaxResponseBody) {
        throw const PluginHttpException('响应体超过 2 MB 上限');
      }
      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = response.headers['location'];
        if (location == null) return response;
        current = current.resolve(location);
        if (!schemeAllowed(current)) {
          throw const PluginHttpException('重定向到了不允许的地址，已阻止');
        }
        continue;
      }
      return response;
    }
    throw const PluginHttpException('重定向次数过多');
  } finally {
    client.close();
  }
}

String decodeBody(http.Response response) =>
    utf8.decode(response.bodyBytes, allowMalformed: true);
