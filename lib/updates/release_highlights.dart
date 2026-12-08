import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_ui.dart';
import '../app_interactions.dart';
import 'app_updates.dart';
import 'release_markdown.dart';

class CurrentReleaseCard extends StatelessWidget {
  const CurrentReleaseCard({super.key, this.updates});
  final AppUpdates? updates;
  @override
  Widget build(BuildContext context) {
    final service = updates;
    Widget card() => ContentPanel(
      key: const ValueKey('current-release-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ArchiveSection(
            title: '本版更新',
            code:
                'RELEASE / ${service?.installed?.version ?? currentAppVersion}',
          ),
          const SizedBox(height: 12),
          GlassTextButton(
            key: const ValueKey('view-current-release-details'),
            onPressed: () =>
                showInstalledReleaseNotes(context, updates: service),
            child: const AppText('查看详细更新说明'),
          ),
        ],
      ),
    );
    return service == null
        ? card()
        : AnimatedBuilder(animation: service, builder: (_, _) => card());
  }
}

Future<bool> showInstalledReleaseNotes(
  BuildContext context, {
  AppUpdates? updates,
  bool automatic = false,
}) async {
  if (updates != null && updates.installed == null) {
    try {
      await updates.loadInstalled();
    } catch (_) {
      // Manual viewing remains available when platform metadata is unavailable.
    }
    if (!context.mounted) return false;
  }
  final installed = updates?.installed;
  final appearance = GlassAppearance.of(context);
  final reduced = MediaQuery.disableAnimationsOf(context);
  final completed =
      await Navigator.of(context, rootNavigator: true).push<bool>(
        _ReleaseDetailsRoute(
          barrierDismissible: !automatic,
          barrierLabel: '关闭更新说明',
          barrierColor: Colors.black.withValues(alpha: .16),
          transitionDuration: reduced ? Duration.zero : NovelMotion.enter,
          transitionBuilder: (context, animation, secondary, child) =>
              GlassOverlayTransition(
                animation: animation,
                kind: GlassOverlayKind.sheet,
                reduceMotion: reduced,
                child: child,
              ),
          pageBuilder: (context, _, _) => GlassAppearance(
            blur: appearance.blur,
            opacity: appearance.opacity,
            child: PopScope(
              canPop: !automatic,
              child: _ReleaseDetails(
                version: installed?.version ?? currentAppVersion,
                build: installed?.build ?? currentAppBuild,
                onlineNotes: installed == null
                    ? null
                    : () => updates!.installedNotes(installed),
              ),
            ),
          ),
        ),
      ) ==
      true;
  if (completed && installed != null && updates != null) {
    try {
      await updates.rememberReleaseNotes(installed);
    } catch (_) {
      if (context.mounted) showNovelFeedback(context, '阅读状态未保存，下次打开可能再次显示');
    }
  }
  return completed;
}

class _ReleaseDetailsRoute extends RawDialogRoute<bool>
    with AppHapticModalBarrier<bool> {
  _ReleaseDetailsRoute({
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.barrierColor,
    required super.transitionDuration,
    required super.transitionBuilder,
  });
}

class _ReleaseDetails extends StatefulWidget {
  const _ReleaseDetails({
    required this.version,
    required this.build,
    this.onlineNotes,
  });

  final String version;
  final int build;
  final Future<String?> Function()? onlineNotes;

  @override
  State<_ReleaseDetails> createState() => _ReleaseDetailsState();
}

class _ReleaseDetailsState extends State<_ReleaseDetails> {
  late final _bundledNotes = _loadBundledNotes();
  late final _onlineNotes = widget.onlineNotes?.call();

  Future<String?> _loadBundledNotes() async {
    try {
      final changelog = await rootBundle.loadString('CHANGELOG.md');
      final heading = RegExp(
        '^## ${RegExp.escape(widget.version)}(?:[ \t][^\n]*)?\n',
        multiLine: true,
      ).firstMatch(changelog);
      if (heading == null) return null;
      final rest = changelog.substring(heading.end);
      final next = RegExp(r'^## ', multiLine: true).firstMatch(rest);
      return rest.substring(0, next?.start).trim();
    } on FlutterError {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
            child: GlassOverlaySurface(
              key: const ValueKey('installed-release-details'),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ArchiveCode(
                      'RELEASE / ${widget.version} · ${widget.build}',
                    ),
                    const SizedBox(height: 10),
                    const AppText(
                      '本版更新',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: FutureBuilder<String?>(
                          future: _bundledNotes,
                          builder: (_, bundled) => FutureBuilder<String?>(
                            future: _onlineNotes,
                            builder: (_, online) {
                              final notes = online.data ?? bundled.data;
                              if (notes != null && notes.isNotEmpty) {
                                return ReleaseNotes(notes);
                              }
                              final loading =
                                  bundled.connectionState ==
                                      ConnectionState.waiting ||
                                  online.connectionState ==
                                      ConnectionState.waiting;
                              return AppText(
                                loading ? '正在读取更新说明…' : '暂无本版更新说明',
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    GlassPillButton(
                      key: const ValueKey('release-details-next'),
                      label: '完成',
                      icon: CupertinoIcons.checkmark,
                      onPressed: () => Navigator.pop(context, true),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
