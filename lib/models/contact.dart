/// 通讯录里的一个联系人。
class Contact {
  final String id;
  String name;

  /// 备注 / 签名，聊天页副标题会用到。
  String note;

  /// 头像配色种子，决定渐变头像的颜色。
  int seed;

  Contact({
    required this.id,
    required this.name,
    this.note = '',
    this.seed = 0,
  });

  /// 头像上显示的首字（按 rune 取，避免拆坏 emoji）。
  String get initial {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'note': note,
        'seed': seed,
      };

  factory Contact.fromMap(Map<String, dynamic> m) => Contact(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? '',
        note: (m['note'] as String?) ?? '',
        seed: (m['seed'] as num?)?.toInt() ?? 0,
      );
}
