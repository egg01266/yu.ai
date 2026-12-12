import 'package:dio/dio.dart';

/// 一条联网搜索结果。
class WebHit {
  final String title;
  final String url;
  final String content;

  const WebHit({
    required this.title,
    required this.url,
    required this.content,
  });

  Map<String, dynamic> toMap() =>
      {'title': title, 'url': url, 'content': content};

  factory WebHit.fromMap(Map<String, dynamic> m) => WebHit(
        title: (m['title'] ?? '').toString(),
        url: (m['url'] ?? '').toString(),
        content: (m['content'] ?? '').toString(),
      );
}

/// Tavily 联网搜索。
///
/// 按 Tavily 官方文档：`POST https://api.tavily.com/search`，请求头
/// `Authorization: Bearer <API Key>`，请求体带 `query`、`search_depth`、
/// `max_results`；结果在 `results[]`（title / url / content）。
/// https://docs.tavily.com/documentation/api-reference/endpoint/search
class TavilySearch {
  TavilySearch._();

  static const endpoint = 'https://api.tavily.com/search';

  static Future<List<WebHit>> search(
    String query,
    String apiKey, {
    int maxResults = 5,
  }) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
    ));
    final Response<Map<String, dynamic>> resp;
    try {
      resp = await dio.post<Map<String, dynamic>>(
        endpoint,
        options: Options(headers: {
          'Authorization': 'Bearer ${apiKey.trim()}',
          'Content-Type': 'application/json',
        }),
        data: {
          'query': query,
          'search_depth': 'basic',
          'max_results': maxResults,
          'include_answer': false,
        },
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode ?? 0;
      final detail = _detailOf(e.response?.data);
      if (code == 401 || code == 403) {
        throw Exception('Tavily API Key 无效');
      }
      if (code == 429 || code == 432 || code == 433 || code == 434) {
        throw Exception('Tavily 请求过于频繁或额度已用完');
      }
      throw Exception('联网搜索失败（${code > 0 ? 'HTTP $code' : '网络错误'}）$detail');
    }
    final results = resp.data?['results'];
    if (results is! List) {
      throw Exception('联网搜索没有返回结果${_detailOf(resp.data)}');
    }
    final out = <WebHit>[];
    for (final item in results.whereType<Map>()) {
      final hit = WebHit.fromMap(item.cast<String, dynamic>());
      if (hit.url.isNotEmpty || hit.content.isNotEmpty) out.add(hit);
    }
    return out;
  }

  static String _detailOf(dynamic data) {
    if (data is Map) {
      final detail = data['detail'];
      if (detail is Map && detail['error'] is String) {
        return '：${detail['error']}';
      }
      if (detail is String) return '：$detail';
    }
    return '';
  }

  /// 拼成放进系统提示词的参考资料。
  static String toPrompt(List<WebHit> hits, {int maxCharsPerHit = 600}) {
    final out = StringBuffer();
    for (var i = 0; i < hits.length; i++) {
      var content = hits[i].content.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (content.length > maxCharsPerHit) {
        content = '${content.substring(0, maxCharsPerHit)}…';
      }
      out.writeln('[${i + 1}] ${hits[i].title}');
      out.writeln('来源：${hits[i].url}');
      out.writeln(content);
      out.writeln();
    }
    return out.toString().trimRight();
  }
}
