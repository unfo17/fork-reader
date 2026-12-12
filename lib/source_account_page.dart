import 'package:webview_flutter/webview_flutter.dart';
import 'source_web_account.dart';
import 'package:flutter/cupertino.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'auto_novel_repository.dart';
import 'novalpie_page.dart';
import 'novelia_account_page.dart';
import 'source_extensions.dart';

Future<void> openSourceAccount(
  BuildContext context,
  AutoNovelRepository repository,
  InstalledSourceExtension source, {
  required bool reduceMotion,
}) async {
  final connector = source.connector;
  if (connector == null) {
    final session = repository.extensions.webAccountFor(source.id);
    if (session == null) return;
    await pushNovelPage<void>(
      context,
      _WebsiteAccountPage(session: session, name: source.name),
      reduceMotion: reduceMotion,
      slot: ('source-account', source.id),
    );
    return;
  }
  if (!repository.connectorInstalled(connector)) return;
  await pushNovelPage<void>(
    context,
    ArchiveFeaturePage(
      title: source.name,
      code: source.base.host,
      child: switch (connector) {
        ReadingSourceConnector.novelia => NoveliaAccountPage(
          session: repository.session,
        ),
        ReadingSourceConnector.novalPie => NovalPieAccountPage(
          session: repository.novalPieSession!,
          reduceMotion: reduceMotion,
        ),
      },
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
      listenable: Listenable.merge([
        repository.extensions,
        repository.session.account,
        repository.novalPieSession?.account,
      ]),
      builder: (context, _) {
        final sources = [
          for (final connector in ReadingSourceConnector.values)
            if (repository.connectorInstalled(connector))
              repository.extensions.managed(connector)!,
          for (final source in repository.standaloneSources)
            if (repository.extensions.webAccountFor(source.id) != null) source,
        ];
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
    final web = repository.extensions.webAccountFor(source.id);
    if (web != null)
      return ValueListenableBuilder<String?>(
        valueListenable: web.account,
        builder: (context, name, _) => _tile(context, source, name),
      );
    final account = source.connector == ReadingSourceConnector.novelia
        ? repository.session.account.value
        : repository.novalPieSession?.account.value;
    return _tile(context, source, account);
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

class _WebsiteAccountPage extends StatefulWidget {
  const _WebsiteAccountPage({required this.session, required this.name});
  final SourceWebAccount session;
  final String name;
  @override
  State<_WebsiteAccountPage> createState() => _WebsiteAccountState();
}

class _WebsiteAccountState extends State<_WebsiteAccountPage> {
  late final _browser = widget.session.openLogin();
  bool _busy = false;

  Future<void> _submit(bool signedIn) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (signedIn) {
        await widget.session.logout();
      } else if (!await widget.session.verify(await _browser)) {
        if (mounted) showNovelFeedback(context, '请先在官网完成登录');
        return;
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted)
        showNovelFeedback(context, signedIn ? '退出失败，请重试' : '无法验证登录状态，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.session.account.value;
    return ArchiveFeaturePage(
      title: widget.name,
      code: widget.session.spec.base.host,
      child: Padding(
        padding: featurePadding(context),
        child: Column(
          children: [
            FeatureEntry(
              title: _busy
                  ? '正在确认…'
                  : name == null
                  ? '已完成官网登录'
                  : '退出登录',
              subtitle: name ?? widget.session.spec.login.host,
              icon: CupertinoIcons.person_crop_circle,
              onTap: () => _submit(name != null),
            ),
            if (name == null)
              Expanded(
                child: FutureBuilder<WebViewController>(
                  future: _browser,
                  builder: (context, snapshot) {
                    if (snapshot.hasError)
                      return const Center(child: AppText('官网加载失败，请重新打开'));
                    if (!snapshot.hasData)
                      return const Center(child: CupertinoActivityIndicator());
                    return WebViewWidget(controller: snapshot.requireData);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
