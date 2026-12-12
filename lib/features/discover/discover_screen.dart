import 'package:flutter/material.dart';

import '../../core/ui/app_colors.dart';
import '../../core/ui/system_toast.dart';

class DiscoverScreen extends StatelessWidget {
  const DiscoverScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('发现')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: pal.primarySoft,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(Icons.explore_outlined, size: 34, color: pal.primary),
            ),
            const SizedBox(height: 18),
            Text(
              '还没有内容',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: pal.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '点右下角添加，分享动态与玩法',
              style: TextStyle(fontSize: 13, color: pal.textTertiary),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => SystemToast.show(context, '发布暂未接入'),
        child: const Icon(Icons.add_rounded, size: 26),
      ),
    );
  }
}
