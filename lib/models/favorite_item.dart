/// 收藏条目（对应原工程 FavoriteItem）。
class FavoriteItem {
  final String id;
  String messageContent;
  final int messageTimeMs;
  final int favoriteTimeMs;
  String personaName;
  String? forwardedContent;
  final String? imagePath;
  final String? imageDesc;
  final String? videoPath;
  final String? videoDesc;
  final String? audioPath;

  FavoriteItem({
    required this.id,
    required this.messageContent,
    required this.messageTimeMs,
    required this.favoriteTimeMs,
    this.personaName = '',
    this.forwardedContent,
    this.imagePath,
    this.imageDesc,
    this.videoPath,
    this.videoDesc,
    this.audioPath,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'messageContent': messageContent,
        'messageTimeMs': messageTimeMs,
        'favoriteTimeMs': favoriteTimeMs,
        'personaName': personaName,
        'forwardedContent': forwardedContent,
        'imagePath': imagePath,
        'imageDesc': imageDesc,
        'videoPath': videoPath,
        'videoDesc': videoDesc,
        'audioPath': audioPath,
      };

  factory FavoriteItem.fromMap(Map<String, dynamic> m) => FavoriteItem(
        id: m['id'] as String,
        messageContent: m['messageContent'] as String? ?? '',
        messageTimeMs: (m['messageTimeMs'] as num? ?? 0).toInt(),
        favoriteTimeMs: (m['favoriteTimeMs'] as num? ?? 0).toInt(),
        personaName: m['personaName'] as String? ?? '',
        forwardedContent: m['forwardedContent'] as String?,
        imagePath: m['imagePath'] as String?,
        imageDesc: m['imageDesc'] as String?,
        videoPath: m['videoPath'] as String?,
        videoDesc: m['videoDesc'] as String?,
        audioPath: m['audioPath'] as String?,
      );
}
