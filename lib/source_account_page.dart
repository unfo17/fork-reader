import 'package:webview_flutter/webview_flutter.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'auto_novel_repository.dart';
import 'novelia_account_page.dart';
import 'source_extensions.dart';
import 'source_web_account.dart';

Future<void> openSourceAccount(
  BuildContext context,
  AutoNovelRepository repository,
  InstalledSourceExtension source, {
  required bool reduceMotion,
}) async {
  final browser = repository.browserAccount(source);
  if (repository.accountFor(source) == null) return;
  await pushNovelPage<void>(
    context,
    ArchiveFeaturePage(
      title: source.name,
      code: source.base.host,
      child: browser == null
          ? NoveliaAccountPage(session: repository.session)
          : _BrowserAccountPage(
              session: browser,
              source: source,
              reduceMotion: reduceMotion,
            ),
    ),
    reduceMotion: reduceMotion,
    slot: ('source-account', source.id),
  );
}

class SourceAccountPage extends StatelessWidget {
  const SourceAccountPage({
    super.key,
    required this.repository,
    required this.reduceMotion,
    this.onOpenExtensions,
  });

  final AutoNovelRepository repository;
  final bool reduceMotion;
  final void Function(BuildContext)? onOpenExtensions;

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: '账户管理',
    code: 'SYSTEM / ACCOUNTS',
    child: ListenableBuilder(
      listenable: repository.extensions,
      builder: (context, _) {
        final sources = repository.extensions.installed.where(
          (s) => repository.accountFor(s) != null,
        );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: featurePadding(context),
              children: [
                if (sources.isEmpty && onOpenExtensions != null)
                  FeatureEntry(
                    title: '安装书源',
                    subtitle: '暂无账户。安装支持登录的书源后可在这里登录。',
                    icon: CupertinoIcons.square_stack_3d_up,
                    onTap: () => onOpenExtensions!(context),
                  )
                else if (sources.isEmpty)
                  const AppText('暂无可登录的书源。'),
                for (final source in sources) ...[
                  _entry(context, source),
                  const SizedBox(height: 14),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _entry(BuildContext context, InstalledSourceExtension source) {
    return ValueListenableBuilder<String?>(
      valueListenable: repository.accountFor(source)!,
      builder: (context, name, _) => _tile(context, source, name),
    );
  }

  Widget _tile(
    BuildContext context,
    InstalledSourceExtension source,
    Object? account,
  ) {
    return FeatureEntry(
      key: ValueKey('account-${source.id}'),
      title: source.name,
      subtitle: account == null ? '未登录' : '已登录 · $account',
      icon: CupertinoIcons.person_crop_circle,
      onTap: () => openSourceAccount(
        context,
        repository,
        source,
        reduceMotion: reduceMotion,
      ),
    );
  }
}

class _BrowserAccountPage extends StatelessWidget {
  const _BrowserAccountPage({
    required this.session,
    required this.source,
    required this.reduceMotion,
  });

  final BrowserAccount session;
  final InstalledSourceExtension source;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.account,
    builder: (context, account, _) => ListView(
      padding: featurePadding(context),
      children: [
        FeatureEntry(
          key: const ValueKey('source-login'),
          title: account == null ? '登录 ${source.name}' : '已登录 · $account',
          subtitle: account == null ? '在官网完成验证后返回确认登录' : '管理登录会话',
          icon: CupertinoIcons.person_crop_circle,
          onTap: () => pushNovelPage<void>(
            context,
            _BrowserLogin(session: session, source: source),
            reduceMotion: reduceMotion,
          ),
        ),
        if (account != null) ...[
          const SizedBox(height: 14),
          FeatureEntry(
            key: const ValueKey('source-logout'),
            title: '退出登录',
            icon: CupertinoIcons.square_arrow_right,
            onTap: () async {
              try {
                await session.logout();
              } catch (_) {
                if (context.mounted) {
                  showNovelFeedback(context, '退出失败，请重试');
                }
              }
            },
          ),
        ],
      ],
    ),
  );
}

class _BrowserLogin extends StatefulWidget {
  const _BrowserLogin({required this.session, required this.source});
  final BrowserAccount session;
  final InstalledSourceExtension source;

  @override
  State<_BrowserLogin> createState() => _BrowserLoginState();
}

class _BrowserLoginState extends State<_BrowserLogin> {
  late Future<WebViewController> _browser = widget.session.openLogin();
  bool _verifying = false;

  Future<void> _verify() async {
    if (_verifying) return;
    setState(() => _verifying = true);
    try {
      final verified = await widget.session.verifyLogin(await _browser);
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
          error is FormatException ? error.message.toString() : '暂时无法确认登录状态',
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
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: widget.source.base.host,
    code: 'SOURCE / LOGIN',
    actions: [
      GlassTextButton(
        compact: true,
        key: const ValueKey('source-verify-login'),
        onPressed: _verifying ? null : _verify,
        child: AppText(_verifying ? '正在确认' : '完成登录'),
      ),
    ],
    child: SafeArea(
      minimum: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + FrostedHeader.toolbarHeight,
      ),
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

/// The website owns the editor and submit button. Reading only scrolls to
/// the requested form or comment, without executing plugin scripts.
class SourceReviewForm extends StatefulWidget {
  const SourceReviewForm({
    super.key,
    required this.address,
    required this.reply,
    required this.session,
  });
  final Uri address;
  final bool reply;
  final SourceWebAccount session;
  @override
  State<SourceReviewForm> createState() => _SourceReviewFormState();
}

class _SourceReviewFormState extends State<SourceReviewForm> {
  late Future<WebViewController> browser = widget.session.openReviewForm(
    widget.address,
  );
  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: widget.address.host,
    code: 'SOURCE / COMMENT',
    actions: [
      GlassTextButton(
        compact: true,
        onPressed: () => Navigator.pop(context),
        child: const AppText('返回评论'),
      ),
    ],
    child: SafeArea(
      minimum: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + FrostedHeader.toolbarHeight,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: AppText(
              widget.reply ? '请在原评论下点回复，编辑后在官网确认发送' : '请在官网编辑评论并确认发送',
            ),
          ),
          Expanded(
            child: FutureBuilder<WebViewController>(
              future: browser,
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return Center(
                    child: GlassTextButton(
                      onPressed: () => setState(
                        () => browser = widget.session.openReviewForm(
                          widget.address,
                        ),
                      ),
                      child: const AppText('重新打开官网'),
                    ),
                  );
                if (snapshot.data case final controller?)
                  return WebViewWidget(controller: controller);
                return const Center(child: CircularProgressIndicator());
              },
            ),
          ),
        ],
      ),
    ),
  );
}
