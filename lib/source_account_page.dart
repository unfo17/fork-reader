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
  if (connector == null || !repository.connectorInstalled(connector)) return;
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
    final account = source.connector == ReadingSourceConnector.novelia
        ? repository.session.account.value
        : repository.novalPieSession?.account.value;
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
