import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/system_toast.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/persona.dart';
import '../../state/persona_controller.dart';
import '../../state/session_controller.dart';
import '../chat/chat_screen.dart';
import 'persona_editor.dart';

/// 通讯录：人设列表。点一个角色 → 进入与它的会话（首次自动新建）。
class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  Future<void> _createPersona(BuildContext context) async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const PersonaEditorPage()),
    );
    if (ok == true && context.mounted) {
      await SystemToast.show(context, '角色已保存');
    }
  }

  /// 导出全部人设为 XML 文件。
  Future<void> _exportXml(BuildContext context) async {
    final ctrl = context.read<PersonaController>();
    if (ctrl.personas.isEmpty) {
      await SystemToast.show(context, '还没有角色可导出');
      return;
    }
    final xml = ctrl.exportXml();
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出人设（XML）',
        fileName: 'yuai-personas.xml',
        type: FileType.custom,
        allowedExtensions: const ['xml'],
        bytes: Uint8List.fromList(utf8.encode(xml)),
      );
      if (path == null) return; // 用户取消
      if (!context.mounted) return;
      await SystemToast.show(context, '已导出 ${ctrl.personas.length} 个角色');
    } catch (e) {
      if (!context.mounted) return;
      await SystemToast.show(context, '导出失败：$e');
    }
  }

  /// 从 XML 文件导入人设（同 id 覆盖，新 id 追加）。
  Future<void> _importXml(BuildContext context) async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: '选择人设 XML',
        type: FileType.custom,
        allowedExtensions: const ['xml'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      var bytes = file.bytes;
      if (bytes == null && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null) {
        if (!context.mounted) return;
        await SystemToast.show(context, '读不到这个文件');
        return;
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!context.mounted) return;
      final result = await context.read<PersonaController>().importXml(text);
      if (!context.mounted) return;
      final parts = <String>[
        if (result.added > 0) '新增 ${result.added} 个',
        if (result.updated > 0) '更新 ${result.updated} 个',
      ];
      await SystemToast.show(
          context, parts.isEmpty ? '没有可导入的角色' : '导入完成：${parts.join('，')}');
    } on FormatException catch (e) {
      if (!context.mounted) return;
      await SystemToast.show(context, '导入失败：${e.message}');
    } catch (e) {
      if (!context.mounted) return;
      await SystemToast.show(context, '导入失败：$e');
    }
  }

  Future<void> _openChat(BuildContext context, Persona persona) async {    final sessions = context.read<SessionController>();
    final existing = sessions.sessionOfPersona(persona.id);
    final session = existing ??
        await sessions.createSession(
          title: persona.name,
          personaId: persona.id,
          personaName: persona.name,
          greeting: persona.greeting,
        );
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatScreen(sessionId: session.id)),
    );
  }

  Future<void> _restart(BuildContext context, Persona persona) async {
    final sessions = context.read<SessionController>();
    final old = sessions.sessionOfPersona(persona.id);
    if (old != null) await sessions.deleteSession(old.id);
    if (!context.mounted) return;
    await _openChat(context, persona);
  }

  Future<void> _showActions(BuildContext context, Persona persona) async {
    final p = context.tg;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  TgAvatar(
                      name: persona.name, size: 40, colorSeed: persona.colorSeed),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      persona.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.primaryText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: Icon(Icons.chat_bubble_outline, color: p.secondaryText),
              title: const Text('继续聊天'),
              onTap: () {
                Navigator.pop(ctx);
                _openChat(context, persona);
              },
            ),
            ListTile(
              leading: Icon(Icons.restart_alt, color: p.secondaryText),
              title: const Text('重新开始（清空聊天记录）'),
              onTap: () {
                Navigator.pop(ctx);
                _restart(context, persona);
              },
            ),
            ListTile(
              leading: Icon(Icons.edit_outlined, color: p.secondaryText),
              title: const Text('编辑角色'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                      builder: (_) => PersonaEditorPage(persona: persona)),
                );
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: p.danger),
              title: Text('删除角色', style: TextStyle(color: p.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c2) => AlertDialog(
                    title: const Text('删除角色'),
                    content: Text('「${persona.name}」的人设会被删除，聊天记录会保留。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(c2, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(c2, true),
                        style: FilledButton.styleFrom(backgroundColor: p.danger),
                        child: const Text('删除'),
                      ),
                    ],
                  ),
                );
                if (ok == true && context.mounted) {
                  await context.read<PersonaController>().delete(persona.id);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final personas = context.watch<PersonaController>().personas;
    final sessions = context.watch<SessionController>();

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: const Text('通讯录'),
        actions: [
          PopupMenuButton<String>(
            tooltip: '导入 / 导出',
            icon: Icon(Icons.more_vert, color: p.primaryText),
            onSelected: (v) {
              if (v == 'import') {
                _importXml(context);
              } else {
                _exportXml(context);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'import',
                child: Text('从 XML 导入'),
              ),
              PopupMenuItem(
                value: 'export',
                child: Text('导出为 XML'),
              ),
            ],
          ),
          IconButton(
            onPressed: () => _createPersona(context),
            icon: Icon(Icons.person_add_alt_1_outlined, color: p.primaryText),
            tooltip: '新建角色',
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: personas.isEmpty
          ? _Empty(
              onCreate: () => _createPersona(context),
              onImport: () => _importXml(context),
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 100),
              itemCount: personas.length,
              separatorBuilder: (_, __) => Padding(
                padding: const EdgeInsets.only(left: 78, right: 16),
                child: Container(height: 0.5, color: p.divider),
              ),
              itemBuilder: (_, i) {
                final persona = personas[i];
                final session = sessions.sessionOfPersona(persona.id);
                final hasChat = session != null &&
                    (session.messages.isNotEmpty || session.lastPreview.isNotEmpty);
                final preview = hasChat
                    ? (session.messages.isNotEmpty
                        ? session.messages.last.content.replaceAll('\n', ' ')
                        : session.lastPreview)
                    : (persona.tagline.isEmpty ? '还没有聊过' : persona.tagline);
                return _PersonaRow(
                  persona: persona,
                  preview: preview,
                  time: hasChat
                      ? TgTime.listTime(
                          DateTime.fromMillisecondsSinceEpoch(session.updatedAtMs))
                      : '',
                  onTap: () => _openChat(context, persona),
                  onLongPress: () => _showActions(context, persona),
                );
              },
            ),
      floatingActionButton: personas.isEmpty
          ? null
          : FloatingActionButton(
              onPressed: () => _createPersona(context),
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              elevation: 2,
              child: const Icon(Icons.add),
            ),
    );
  }
}

class _PersonaRow extends StatelessWidget {
  const _PersonaRow({
    required this.persona,
    required this.preview,
    required this.time,
    required this.onTap,
    required this.onLongPress,
  });

  final Persona persona;
  final String preview;
  final String time;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            TgAvatar(name: persona.name, size: 48, colorSeed: persona.colorSeed),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          persona.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: p.primaryText,
                          ),
                        ),
                      ),
                      if (time.isNotEmpty)
                        Text(
                          time,
                          style: TextStyle(fontSize: 12, color: p.secondaryText),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: p.secondaryText),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onCreate, required this.onImport});

  final VoidCallback onCreate;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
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
              child: Icon(Icons.people_outline_rounded,
                  size: 34, color: p.accent),
            ),
            const SizedBox(height: 18),
            Text(
              '还没有角色',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: p.primaryText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '角色由你自己建立，或从 XML 文件导入',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: p.secondaryText),
            ),
            const SizedBox(height: 18),
            FilledButton(onPressed: onCreate, child: const Text('新建角色')),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: const Text('从 XML 导入'),
            ),
          ],
        ),
      ),
    );
  }
}
