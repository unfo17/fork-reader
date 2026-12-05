import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'novelia_session.dart';

class NoveliaAccountPage extends StatefulWidget {
  const NoveliaAccountPage({super.key, required this.session});
  final NoveliaSession session;

  @override
  State<NoveliaAccountPage> createState() => _NoveliaAccountPageState();
}

class _NoveliaAccountPageState extends State<NoveliaAccountPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
      if (mounted) _password.clear();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message.toString()
              : '访问机翻机器人账号服务失败，请检查网络后重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login() async {
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = '请输入机翻机器人账号和密码');
      return;
    }
    await _run(() => widget.session.login(_username.text, _password.text));
  }

  Future<void> _website() async {
    try {
      if (await launchUrl(
        Uri.https('n.novelia.cc'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Use the same feedback if the device has no browser.
    }
    if (mounted) showNovelFeedback(context, '无法打开机翻机器人官网');
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.session.account,
    builder: (context, _) {
      final username = widget.session.account.value;
      return ListView(
        padding: featurePadding(context),
        children: [
          ContentPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (username == null) ...[
                  const AppText('登录后显示「发现」，可访问机翻机器人书目和账号收藏。密码只发送给机翻机器人账号服务。'),
                  const SizedBox(height: 16),
                  AutofillGroup(
                    child: Column(
                      children: [
                        TextField(
                          controller: _username,
                          enabled: !_busy,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(labelText: '账号'),
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _password,
                          enabled: !_busy,
                          obscureText: true,
                          autofillHints: const [AutofillHints.password],
                          decoration: const InputDecoration(labelText: '密码'),
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _login(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  GlassTextButton(
                    key: const ValueKey('novelia-login'),
                    onPressed: _busy ? null : _login,
                    child: AppText(_busy ? '正在登录…' : '登录'),
                  ),
                ] else ...[
                  AppText('已登录 · $username'),
                  const SizedBox(height: 16),
                  GlassTextButton(
                    key: const ValueKey('novelia-logout'),
                    onPressed: _busy ? null : () => _run(widget.session.logout),
                    child: const AppText('退出登录'),
                  ),
                ],
                if (_error case final error?) ...[
                  const SizedBox(height: 12),
                  AppText(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                GlassTextButton(
                  onPressed: _website,
                  child: const AppText('打开机翻机器人官网'),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
