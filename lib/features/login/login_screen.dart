import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/net/frames.dart';
import '../../core/net/oct_client.dart';
import '../../core/ui/tg_theme.dart';
import '../../state/im_client.dart';

/// 登录方式。
enum LoginMode { login, register, guest }

/// 登录 / 注册 / 游客登录。
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _host = TextEditingController(text: '127.0.0.1');
  final _port = TextEditingController(text: '7777');
  final _invite = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _nickname = TextEditingController();
  final _appId = TextEditingController(text: 'octchat-test-client');
  final _appKey = TextEditingController(text: 'octchat-test-guest-key-v1');

  LoginMode _mode = LoginMode.login;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _host,
      _port,
      _invite,
      _username,
      _password,
      _nickname,
      _appId,
      _appKey,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (host.isEmpty || port <= 0 || port > 65535) {
      setState(() => _error = '服务器地址或端口不对');
      return;
    }
    final username = _username.text.trim();
    final password = _password.text;
    if (_mode != LoginMode.guest && (username.isEmpty || password.isEmpty)) {
      setState(() => _error = '请填写账号和密码');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final im = context.read<ImClient>();
    try {
      if (_mode == LoginMode.guest) {
        await im.loginAsGuest(
          host: host,
          port: port,
          appId: _appId.text.trim(),
          appKey: _appKey.text.trim(),
          inviteToken: _invite.text.trim(),
        );
      } else {
        await im.loginWithPassword(
          host: host,
          port: port,
          username: username,
          password: password,
          name: _nickname.text.trim(),
          register: _mode == LoginMode.register,
          inviteToken: _invite.text.trim(),
        );
      }
    } on OctProtocolException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          children: [
            Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(Icons.forum, color: p.accent, size: 30),
            ),
            const SizedBox(height: 20),
            Text(
              'yu.ai',
              style: TextStyle(
                color: p.primaryText,
                fontSize: 26,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '连接 OctChat 服务端开始聊天',
              style: TextStyle(color: p.secondaryText, fontSize: 14),
            ),
            const SizedBox(height: 28),
            Container(
              decoration: BoxDecoration(
                color: p.searchField,
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.all(3),
              child: Row(
                children: [
                  for (final mode in LoginMode.values)
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _mode = mode;
                          _error = null;
                        }),
                        child: Container(
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color:
                                _mode == mode ? p.surface : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            switch (mode) {
                              LoginMode.login => '登录',
                              LoginMode.register => '注册',
                              LoginMode.guest => '游客',
                            },
                            style: TextStyle(
                              color:
                                  _mode == mode ? p.accent : p.secondaryText,
                              fontSize: 13,
                              fontWeight: _mode == mode
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _Field(
              controller: _host,
              label: '服务器地址',
              hint: '例如 192.168.1.10',
            ),
            _Field(
              controller: _port,
              label: '端口',
              hint: '7777',
              keyboardType: TextInputType.number,
            ),
            _Field(
              controller: _invite,
              label: '连接令牌（服务端设置 -token 时必填）',
              hint: '可留空',
            ),
            if (_mode == LoginMode.guest) ...[
              _Field(controller: _appId, label: 'app_id', hint: '官方客户端 id'),
              _Field(
                controller: _appKey,
                label: 'app_key',
                hint: '官方客户端 key',
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text(
                  '游客凭据需与服务端一致；仓库内置测试凭据仅用于自测服务端。',
                  style: TextStyle(color: p.secondaryText, fontSize: 12),
                ),
              ),
            ] else ...[
              _Field(
                controller: _username,
                label: '账号',
                hint: '3–32 位字母 / 数字 / _ / -',
              ),
              _Field(
                controller: _password,
                label: '密码',
                hint: '6–64 位',
                obscure: true,
              ),
              if (_mode == LoginMode.register)
                _Field(
                  controller: _nickname,
                  label: '昵称（1–24 字）',
                  hint: '留空则用账号名',
                ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: p.danger, fontSize: 13),
                ),
              ),
            const SizedBox(height: 20),
            SizedBox(
              height: 46,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        switch (_mode) {
                          LoginMode.login => '登录',
                          LoginMode.register => '注册并登录',
                          LoginMode.guest => '游客登录',
                        },
                        style: const TextStyle(fontSize: 15),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '服务端默认强制 TLS，明文连接会被回 403；首次连接需确认证书指纹。',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.secondaryText, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    this.hint,
    this.obscure = false,
    this.keyboardType,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool obscure;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboardType,
        style: TextStyle(color: p.primaryText, fontSize: 15),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: TextStyle(color: p.secondaryText, fontSize: 13),
          hintStyle: TextStyle(color: p.secondaryText.withValues(alpha: 0.6)),
          filled: true,
          fillColor: p.searchField,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}
