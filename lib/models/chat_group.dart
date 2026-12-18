/// 我加入的一个群（服务端 `group_info` / `groups[]` 的视图）。
class ChatGroup {
  final String id;

  String name;

  int members;

  String owner;

  ChatGroup({
    required this.id,
    required this.name,
    this.members = 0,
    this.owner = '',
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'members': members,
        'owner': owner,
      };

  factory ChatGroup.fromMap(Map<String, dynamic> m) => ChatGroup(
        id: (m['id'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        members: (m['members'] as num?)?.toInt() ?? 0,
        owner: (m['owner'] as String?) ?? '',
      );

  /// 解析服务端下发的 `group_info`。
  factory ChatGroup.fromFrame(Map<String, dynamic> m) => ChatGroup(
        id: (m['id'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        members: (m['members'] as num?)?.toInt() ?? 0,
        owner: (m['owner'] as String?) ?? '',
      );
}
