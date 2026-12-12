import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/app_colors.dart';
import '../../models/favorite_item.dart';
import '../../state/session_controller.dart';

String _formatTime(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final favorites = context.watch<SessionController>().favorites;
    return Scaffold(
      appBar: AppBar(
        title: const Text('收藏'),
        actions: [
          if (favorites.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 20),
              child: Center(
                child: Text(
                  '${favorites.length} 条',
                  style: TextStyle(fontSize: 12.5, color: pal.textTertiary),
                ),
              ),
            ),
        ],
      ),
      body: favorites.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: pal.primarySoft,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Icon(Icons.bookmark_border_rounded,
                        size: 32, color: pal.primary),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '还没有收藏',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: pal.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '长按聊天中的任意消息即可收藏',
                    style: TextStyle(fontSize: 13, color: pal.textTertiary),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: favorites.length,
              itemBuilder: (_, i) => _FavoriteCard(item: favorites[i]),
            ),
    );
  }
}

class _FavoriteCard extends StatelessWidget {
  final FavoriteItem item;
  const _FavoriteCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: pal.primarySoft,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(Icons.format_quote_rounded,
                    size: 13, color: pal.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.personaName.isEmpty ? '角色' : item.personaName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: pal.textSecondary,
                  ),
                ),
              ),
              Text(
                _formatTime(item.favoriteTimeMs),
                style: TextStyle(fontSize: 11, color: pal.textTertiary),
              ),
              IconButton(
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, color: pal.textTertiary),
                onPressed: () =>
                    context.read<SessionController>().removeFavorite(item.id),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(
              item.messageContent,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.55,
                color: pal.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
