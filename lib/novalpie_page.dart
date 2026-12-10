import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'novalpie_repository.dart';
import 'novalpie_session.dart';

class NovalPieAccountPage extends StatelessWidget {
  const NovalPieAccountPage({
    super.key,
    required this.session,
    required this.reduceMotion,
  });

  final NovalPieSession session;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.account,
    builder: (context, account, _) => ListView(
      padding: featurePadding(context),
      children: [
        FeatureEntry(
          key: const ValueKey('novalpie-login'),
          title: account == null ? '登录 NovalPie' : '已登录 · $account',
          subtitle: account == null ? '完成官网验证后，书目和收藏会显示在「发现」' : '管理登录会话',
          icon: CupertinoIcons.person_crop_circle,
          onTap: () => pushNovelPage<void>(
            context,
            _NovalPieLogin(session: session),
            reduceMotion: reduceMotion,
          ),
        ),
        if (account != null) ...[
          const SizedBox(height: 14),
          FeatureEntry(
            key: const ValueKey('novalpie-logout'),
            title: '退出登录',
            icon: CupertinoIcons.square_arrow_right,
            onTap: () async {
              try {
                await session.logout();
              } catch (_) {
                if (context.mounted)
                  showNovelFeedback(context, 'NovalPie 退出失败，请重试');
              }
            },
          ),
        ],
      ],
    ),
  );
}

class _NovalPieLogin extends StatefulWidget {
  const _NovalPieLogin({required this.session});
  final NovalPieSession session;

  @override
  State<_NovalPieLogin> createState() => _NovalPieLoginState();
}

class _NovalPieLoginState extends State<_NovalPieLogin> {
  late Future<WebViewController> _browser = widget.session.openLogin();
  bool _verifying = false;

  Future<void> _verify() async {
    if (_verifying) return;
    setState(() => _verifying = true);
    try {
      final verified = await widget.session.verify();
      if (!mounted) return;
      if (verified) {
        Navigator.pop(context);
      } else {
        showNovelFeedback(context, '请先在官网完成登录和验证');
      }
    } catch (error) {
      if (mounted) {
        showNovelFeedback(
          context,
          error is FormatException
              ? error.message.toString()
              : '暂时无法确认 NovalPie 登录状态',
        );
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  void dispose() {
    widget.session.closeLogin();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const AppText('NovalPie 登录'),
      actions: [
        TextButton(
          key: const ValueKey('novalpie-verify-login'),
          onPressed: _verifying ? null : _verify,
          child: AppText(_verifying ? '正在确认' : '完成登录'),
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<WebViewController>(
        future: _browser,
        builder: (context, snapshot) {
          if (snapshot.data case final controller?) {
            return WebViewWidget(controller: controller);
          }
          if (snapshot.hasError) {
            return Center(
              child: GlassTextButton(
                onPressed: () =>
                    setState(() => _browser = widget.session.openLogin()),
                child: const AppText('重试打开登录页'),
              ),
            );
          }
          return const Center(child: CircularProgressIndicator());
        },
      ),
    ),
  );
}

class NovalPieBookActions extends StatefulWidget {
  const NovalPieBookActions({
    super.key,
    required this.source,
    required this.bookId,
  });
  final NovalPieRepository source;
  final int bookId;

  @override
  State<NovalPieBookActions> createState() => _NovalPieBookActionsState();
}

class _NovalPieBookActionsState extends State<NovalPieBookActions> {
  bool? _favorite;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final selected = await widget.source.favoriteStatus(widget.bookId);
      if (mounted) setState(() => _favorite = selected);
    } catch (_) {
      // The details and chapter list stay readable if favorites are unavailable.
    }
  }

  Future<void> _toggle() async {
    final selected = _favorite;
    if (_busy || selected == null) return;
    setState(() => _busy = true);
    try {
      await widget.source.setFavorite(widget.bookId, !selected);
      if (mounted) setState(() => _favorite = !selected);
    } catch (_) {
      if (mounted) showNovelFeedback(context, 'NovalPie 收藏操作失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _site() async {
    final uri = widget.source.sitePage(widget.bookId);
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) showNovelFeedback(context, '无法打开 NovalPie 官网');
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      GlassTextButton(
        onPressed: _busy || _favorite == null ? null : _toggle,
        child: AppText(_favorite == true ? '取消官网收藏' : '加入官网收藏'),
      ),
      GlassTextButton(
        onPressed: _site,
        child: AppText(
          widget.source.canExport(widget.bookId) ? '官网详情与导出' : '官网详情',
        ),
      ),
    ],
  );
}
