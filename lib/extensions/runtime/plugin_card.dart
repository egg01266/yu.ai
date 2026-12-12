/// 扩展弹出的结果卡片。
///
/// 与具体引擎无关：运行时（目前只有 JavaScript）把 `ui.card` 的载荷转成这个结构，
/// 运行页负责渲染。
class PluginCardData {
  final String title;
  final List<Map<String, String>> rows;
  const PluginCardData({required this.title, required this.rows});

  factory PluginCardData.fromJson(Map<String, dynamic> json) {
    final rows = <Map<String, String>>[];
    final raw = json['rows'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          rows.add({
            'label': '${item['label'] ?? ''}',
            'value': '${item['value'] ?? ''}',
          });
        }
      }
    }
    return PluginCardData(title: '${json['title'] ?? ''}', rows: rows);
  }
}
