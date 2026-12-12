import 'package:flutter/foundation.dart';

import '../core/persona_xml.dart';
import '../core/storage/app_database.dart';
import '../models/persona.dart';

/// 人设（角色）状态：通讯录与聊天页共用。
class PersonaController extends ChangeNotifier {
  final AppDatabase _db = AppDatabase.instance;

  final List<Persona> _personas = [];

  List<Persona> get personas {
    final list = List<Persona>.from(_personas);
    list.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return List.unmodifiable(list);
  }

  Future<void> load() async {
    _personas
      ..clear()
      ..addAll(_db.personas.values
          .whereType<Map>()
          .map((e) => Persona.fromMap(e.cast<String, dynamic>())));
    notifyListeners();
  }

  Persona? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final p in _personas) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<Persona> create({
    required String name,
    String tagline = '',
    String prompt = '',
    String greeting = '',
    int colorSeed = 0,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final p = Persona(
      id: 'p$now',
      name: name.trim().isEmpty ? '未命名' : name.trim(),
      tagline: tagline.trim(),
      prompt: prompt.trim(),
      greeting: greeting.trim(),
      colorSeed: colorSeed,
      createdAtMs: now,
      updatedAtMs: now,
    );
    _personas.add(p);
    await _persist(p);
    notifyListeners();
    return p;
  }

  Future<void> update(Persona p) async {
    p.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    await _persist(p);
    notifyListeners();
  }

  Future<void> delete(String id) async {
    _personas.removeWhere((e) => e.id == id);
    await _db.delete(_db.personas, id);
    notifyListeners();
  }

  Future<void> _persist(Persona p) => _db.put(_db.personas, p.id, p.toMap());

  /// 导出成 XML 文本（格式见 [PersonaXml]）。
  String exportXml() => PersonaXml.build(personas);

  /// 从 XML 导入。同 id 的更新、新 id 的新增，返回 (新增, 更新) 数量。
  Future<({int added, int updated})> importXml(String text) async {
    final incoming = PersonaXml.parse(text);
    var added = 0;
    var updated = 0;
    for (final p in incoming) {
      final idx = _personas.indexWhere((e) => e.id == p.id);
      if (idx >= 0) {
        _personas[idx] = p;
        updated++;
      } else {
        _personas.add(p);
        added++;
      }
      await _persist(p);
    }
    notifyListeners();
    return (added: added, updated: updated);
  }
}
