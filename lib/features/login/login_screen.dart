import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/oct_client.dart';
import '../../core/platform/keep_alive.dart';
import '../../core/platform/messenger_notify.dart';
import '../../core/ui/tg_theme.dart';
import '../../state/im_client.dart';

/// 登录方式。只保留账号登录：游客模式已下线，服务端也会拒绝。
enum LoginMode { login, register }

/// 登录 / 注册。
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const _batteryTipKey = 'battery_tip_shown_v1';

  final _host = TextEditingController(text: '127.0.0.1');
  final _port = TextEditingController(text: '7777');
  final _invite = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();

  /// 传输层：裸 TLS 行帧（默认）或 WebSocket over TLS。
  /// WSS 走 443/反代穿透更顺，协议帧一模一样。
  bool _wss = false;
  static const _wssKey = 'transport.wss';

  LoginMode _mode = LoginMode.login;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowBatteryTip());
    _loadTransport();
  }

  Future<void> _loadTransport() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _wss = prefs.getBool(_wssKey) ?? false);
  }

  /// 首次启动在登录页提示一次：去系统设置里关掉电池优化，否则后台会被杀。
  /// 只提示，不改系统设置，也不反复打扰。
  Future<void> _maybeShowBatteryTip() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_batteryTipKey) == true || !mounted) return;
    await prefs.setBool(_batteryTipKey, true);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('让消息不断线'),
        content: const Text(
          '系统可能会在后台杀掉应用，导致收不到新消息。\n\n'
          '建议到「设置 → 电池 → 电池优化」里把 OctChat Plus 设为「不优化」。\n'
          '这一步需要你自己在系统里操作，应用内无法代劳。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('好的'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    for (final controller in [
      _host,
      _port,
      _invite,
      _username,
      _password,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    var host = _host.text.trim();
    // 直接手输 wss:// 也算选了 WebSocket，省得再点一次开关。
    var useWss = _wss;
    final lowerHost = host.toLowerCase();
    if (lowerHost.startsWith('wss://') || lowerHost.startsWith('https://')) {
      useWss = true;
      host = host.substring(host.indexOf('://') + 3);
    }
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (host.isEmpty || port <= 0 || port > 65535) {
      setState(() => _error = '服务器地址或端口不对');
      return;
    }
    final String endpoint = useWss ? 'wss://$host' : host;
    final username = _username.text.trim();
    final password = _password.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请填写账号和密码');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final im = context.read<ImClient>();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_wssKey, useWss);
    try {
      await im.loginWithPassword(
        host: endpoint,
        port: port,
        username: username,
        password: password,
        register: _mode == LoginMode.register,
        inviteToken: _invite.text.trim(),
      );
      // 登录成功就把常驻通知挂上，切后台不掉线。
      await AppKeepAlive.start();
      // Android 13+ 的通知权限：拿到才能在后台提醒新消息。
      await MessengerNotify.ensurePermission();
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
              'OctChat Plus',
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
            Row(
              children: [
                Text(
                  '传输',
                  style: TextStyle(color: p.secondaryText, fontSize: 13),
                ),
                const SizedBox(width: 10),
                _TransportChip(
                  label: 'TLS TCP',
                  selected: !_wss,
                  onTap: () {
                    setState(() => _wss = false);
                    SharedPreferences.getInstance()
                        .then((p) => p.setBool(_wssKey, false));
                  },
                ),
                const SizedBox(width: 8),
                _TransportChip(
                  label: 'WebSocket (WSS)',
                  selected: _wss,
                  onTap: () {
                    setState(() => _wss = true);
                    SharedPreferences.getInstance()
                        .then((p) => p.setBool(_wssKey, true));
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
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

class _TransportChip extends StatelessWidget {
  const _TransportChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft : p.searchField,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? p.accent : Colors.transparent,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? p.accent : p.secondaryText,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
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
          hintStyle: TextStyle(color: p.secondaryText, fontSize: 13),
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
