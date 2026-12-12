import 'package:xml/xml.dart';

import '../models/persona.dart';

/// 人设的 XML 导入导出。
///
/// 格式刻意用 XML 而不是 JSON：人设是「可读、可手改、可互相传」的资料，
/// 发给别人时用记事本也能看明白，也好和自己其它的 XML 资料放一起。
///
/// ```xml
/// <?xml version="1.0" encoding="utf-8"?>
/// <yuai-personas version="1" exportedAt="2026-12-12T14:00:00Z">
///   <persona id="p1700000000000" color="2" created="1700000000000" updated="1700000000000">
///     <name>小柚</name>
///     <tagline>温柔耐心的树洞</tagline>
///     <prompt>你是一个叫小柚的女生……</prompt>
///     <greeting>我在的，今天想聊点什么？</greeting>
///   </persona>
/// </yuai-personas>
/// ```
class PersonaXml {
  const PersonaXml._();

  static const rootTag = 'yuai-personas';
  static const version = '1';

  /// 把一组人设写成 XML 文本。
  static String build(List<Persona> personas) {
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="utf-8"');
    b.element(rootTag, nest: () {
      b.attribute('version', version);
      b.attribute('app', 'yu.ai');
      b.attribute('exportedAt', DateTime.now().toUtc().toIso8601String());
      b.attribute('count', '${personas.length}');
      for (final p in personas) {
        b.element('persona', nest: () {
          b.attribute('id', p.id);
          b.attribute('color', '${p.colorSeed}');
          b.attribute('created', '${p.createdAtMs}');
          b.attribute('updated', '${p.updatedAtMs}');
          b.element('name', nest: p.name);
          b.element('tagline', nest: p.tagline);
          b.element('prompt', nest: p.prompt);
          b.element('greeting', nest: p.greeting);
        });
      }
    });
    return b.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  /// 解析 XML 文本。支持的根标签：`yuai-personas` / `personas`。
  ///
  /// 宽松一点：字段既可以是子元素，也可以写成属性；缺字段按空值处理。
  /// 但一个 persona 都没有时直接抛 [FormatException]，让界面能提示「不像人设文件」。
  static List<Persona> parse(String text) {
    final cleaned = text.replaceFirst('\uFEFF', '').trim();
    if (cleaned.isEmpty) throw const FormatException('文件是空的');

    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(cleaned);
    } on XmlException catch (e) {
      throw FormatException('XML 格式不对：${e.message}');
    }

    final root = doc.rootElement;
    if (root.name.local != rootTag && root.name.local != 'personas') {
      throw FormatException('根节点是 <${root.name.local}>，不是人设文件');
    }

    final nodes = doc.findAllElements('persona').toList();
    if (nodes.isEmpty) throw const FormatException('文件里没有 <persona>');

    final now = DateTime.now().millisecondsSinceEpoch;
    final out = <Persona>[];
    for (var i = 0; i < nodes.length; i++) {
      final e = nodes[i];
      String pick(String key) {
        final child = e.getElement(key);
        if (child != null) return child.innerText.trim();
        return (e.getAttribute(key) ?? '').trim();
      }

      final name = pick('name');
      if (name.isEmpty) continue;
      final id = (e.getAttribute('id') ?? '').trim();
      final created = int.tryParse(e.getAttribute('created') ?? '') ?? now + i;
      out.add(Persona(
        id: id.isEmpty ? 'p${now + i}' : id,
        name: name,
        tagline: pick('tagline'),
        prompt: pick('prompt'),
        greeting: pick('greeting'),
        colorSeed: int.tryParse(e.getAttribute('color') ?? '') ?? 0,
        createdAtMs: created,
        updatedAtMs: int.tryParse(e.getAttribute('updated') ?? '') ?? created,
      ));
    }
    if (out.isEmpty) throw const FormatException('每个 <persona> 都缺 <name>');
    return out;
  }
}
