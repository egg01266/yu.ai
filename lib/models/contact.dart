/// 通讯录里的一个人。
///
/// 服务端用 `uid` 标识账号，昵称 `name` 可改；本地额外记备注与头像配色。
class Contact {
  final String uid;

  String name;

  /// 备注，优先展示在标题上。
  String note;

  /// 头像配色种子。
  int seed;

  /// 是否为好友（陌生人也存在于通讯录里，只是发文件受限）。
  bool isFriend;

  /// 对端声明支持端到端加密。
  bool privacy;

  /// 当前是否在线（presence 维护，不落库）。
  bool online;

  Contact({
    required this.uid,
    required this.name,
    this.note = '',
    this.seed = 0,
    this.isFriend = false,
    this.privacy = false,
    this.online = false,
  });

  String get displayName => note.isNotEmpty ? note : name;

  String get initial {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return '?';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }

  Map<String, dynamic> toMap() => {
        'uid': uid,
        'name': name,
        'note': note,
        'seed': seed,
        'isFriend': isFriend,
        'privacy': privacy,
      };

  factory Contact.fromMap(Map<String, dynamic> m) => Contact(
        uid: (m['uid'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        note: (m['note'] as String?) ?? '',
        seed: (m['seed'] as num?)?.toInt() ?? 0,
        isFriend: (m['isFriend'] as bool?) ?? false,
        privacy: (m['privacy'] as bool?) ?? false,
      );
}
