import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ui/app_exit.dart';
import '../../core/ui/tg_theme.dart';
import '../../state/reply_hub.dart';
import '../contacts/contacts_screen.dart';
import '../discover/discover_screen.dart';
import '../extensions/extensions_screen.dart';
import '../home/home_screen.dart';
import '../mine/mine_screen.dart';

/// 五页主框架。底栏是聊天类应用的常规形态：白底 + 顶部发丝线 + 选中变主题色。
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  static const _items = <_NavItem>[
    _NavItem(icon: Icons.chat_bubble_outline, active: Icons.chat_bubble, label: '聊天'),
    _NavItem(icon: Icons.people_outline, active: Icons.people, label: '通讯录'),
    _NavItem(icon: Icons.explore_outlined, active: Icons.explore, label: '发现'),
    _NavItem(icon: Icons.widgets_outlined, active: Icons.widgets, label: '扩展'),
    _NavItem(icon: Icons.person_outline, active: Icons.person, label: '我的'),
  ];

  static const _pages = <Widget>[
    HomeScreen(),
    ContactsScreen(),
    DiscoverScreen(),
    ExtensionsScreen(),
    MineScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    return PopScope(
      // 返回键由这里决定：回复还没写完就先退到桌面，等它写完再让用户真正退出。
      canPop: ReplyHub.instance.hasActive,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (ReplyHub.instance.hasActive) {
          final ok = await AppExit.moveToBack();
          if (!ok) SystemNavigator.pop();
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        body: IndexedStack(index: _index, children: _pages),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: p.appBar,
            border: Border(top: BorderSide(color: p.divider, width: 0.5)),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 56,
              child: Row(
                children: List.generate(_items.length, (i) {
                  return Expanded(
                    child: _NavButton(
                      item: _items[i],
                      selected: i == _index,
                      onTap: () => setState(() => _index = i),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final IconData active;
  final String label;
  const _NavItem({required this.icon, required this.active, required this.label});
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    final color = selected ? p.accent : p.secondaryText;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: selected ? 1 : 0),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            builder: (_, v, child) => Transform.scale(
              scale: 1 + 0.10 * v,
              child: child,
            ),
            child: Icon(selected ? item.active : item.icon, size: 24, color: color),
          ),
          const SizedBox(height: 3),
          AnimatedDefaultTextStyle(
            duration: TgMotion.fast,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.1,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: color,
            ),
            child: Text(item.label),
          ),
        ],
      ),
    );
  }
}
