import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../state/chat_store.dart';
import '../chat/chat_screen.dart';

/// 通讯录。
class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    final contacts = store.contacts;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
        title: Text(
          '通讯录',
          style: TextStyle(
            color: p.primaryText,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '添加联系人',
            icon: Icon(Icons.person_add_alt, color: p.secondaryText),
            onPressed: () => _addContact(context),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: contacts.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child:
                        Icon(Icons.people_outline, size: 34, color: p.accent),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '通讯录还是空的',
                    style: TextStyle(
                      color: p.primaryText,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '点右上角添加第一个联系人',
                    style: TextStyle(color: p.secondaryText, fontSize: 14),
                  ),
                ],
              ),
            )
          : ListView.separated(
              itemCount: contacts.length,
              separatorBuilder: (_, __) => Padding(
                padding: const EdgeInsets.only(left: 84),
                child: Container(height: 0.5, color: p.divider),
              ),
              itemBuilder: (context, i) {
                final contact = contacts[i];
                return InkWell(
                  onTap: () async {
                    final conversation = await store.openWith(contact);
                    if (!context.mounted) return;
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            ChatScreen(conversationId: conversation.id),
                      ),
                    );
                  },
                  child: SizedBox(
                    height: TgSize.rowHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          TgAvatar(
                            name: contact.name,
                            size: TgSize.avatar,
                            colorSeed: contact.seed,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  contact.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: p.primaryText,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                if (contact.note.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    contact.note,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: p.secondaryText,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            size: 20,
                            color: p.secondaryText,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _addContact(BuildContext context) async {
    final store = context.read<ChatStore>();
    final nameController = TextEditingController();
    final noteController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final p = dialogContext.tg;
        return AlertDialog(
          backgroundColor: p.surface,
          title: Text('添加联系人', style: TextStyle(color: p.primaryText)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                style: TextStyle(color: p.primaryText),
                decoration: const InputDecoration(labelText: '名称'),
              ),
              TextField(
                controller: noteController,
                style: TextStyle(color: p.primaryText),
                decoration: const InputDecoration(labelText: '备注（可选）'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                '取消',
                style: TextStyle(color: p.secondaryText),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('添加', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );

    final name = nameController.text.trim();
    final note = noteController.text.trim();
    nameController.dispose();
    noteController.dispose();

    if (created != true) return;
    if (name.isEmpty) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('名称不能为空')),
      );
      return;
    }
    await store.addContact(name, note: note);
  }
}
