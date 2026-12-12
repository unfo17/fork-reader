import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'backup_page.dart';
import 'book_collection_mode.dart';
import 'dictionary_sheet.dart';
import 'font_settings_page.dart';
import 'frame_rate_settings.dart';
import 'haptic_settings_page.dart';
import 'legacy_import_page.dart';
import 'library_state.dart';
import 'listening/custom_tts_page.dart';
import 'listening/widgets.dart';
import 'local_platform.dart';
import 'lan_reading_page.dart';
import 'lan_reading_sync.dart';
import 'low_performance_page.dart';
import 'novalpie_page.dart';
import 'novalpie_session.dart';
import 'novelia_account_page.dart';
import 'novelia_session.dart';
import 'palette_settings_page.dart';
import 'reader_illustrations.dart';
import 'reading_moments_settings_page.dart';
import 'reading_widget_controller.dart' show ReadingWidgetBridge;
import 'reading_widget_settings_page.dart';
import 'setting_menu.dart';
import 'source_extensions.dart';
import 'ui_notifiers.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.state,
    this.onOpenReadingHistory,
    this.cachePageBuilder,
    this.cacheTasksPageBuilder,
    this.showHeader = true,
    this.noveliaSession,
    this.novalPieSession,
    this.onOpenSourceExtensions,
    this.extensions,
  });
  final LibraryState state;
  final void Function(BuildContext)? onOpenReadingHistory;
  final WidgetBuilder? cachePageBuilder;
  final WidgetBuilder? cacheTasksPageBuilder;
  final bool showHeader;
  final NoveliaSession? noveliaSession;
  final NovalPieSession? novalPieSession;
  final void Function(BuildContext)? onOpenSourceExtensions;
  final SourceExtensions? extensions;

  Widget buildHeader(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: const ArchiveMasthead(title: '设置', code: '04 / SYSTEM PROFILE'),
  );

  @override
  Widget build(BuildContext context) => ActiveListenableBuilder(
    listenable: Listenable.merge([
      state.settingsChanges, noveliaSession?.account, novalPieSession?.account, extensions,
    ]),
    builder: (context) {
      final entries = <Widget>[
        if (onOpenSourceExtensions case final open?)
          FeatureEntry(
            key: const ValueKey('settings-source-extensions'),
            title: '书源扩展',
            subtitle: '添加仓库、安装和管理书源',
            icon: CupertinoIcons.square_stack_3d_up,
            onTap: () => open(context),
          ),
        if (noveliaSession case final session?
            when extensions?.managed(ReadingSourceConnector.novelia) != null)
          FeatureEntry(
            key: const ValueKey('settings-novelia-account'),
            title: '机翻机器人账号',
            subtitle: session.account.value == null
                ? '登录后浏览书籍'
                : state.localReaderMode
                ? '已登录 · 本地阅读模式中隐藏「发现」'
                : '已登录 · ${session.account.value}',
            icon: CupertinoIcons.person_crop_circle,
            onTap: () => pushNovelPage<void>(
              context,
              ArchiveFeaturePage(
                title: '机翻机器人账号',
                code: 'NOVELIA / ACCOUNT',
                child: NoveliaAccountPage(session: session),
              ),
              reduceMotion: state.reduceMotion,
              slot: ('settings', 'novelia-account'),
            ),
          ),
        if (novalPieSession case final session?
            when extensions?.managed(ReadingSourceConnector.novalPie) != null)
          FeatureEntry(
            key: const ValueKey('settings-novalpie-account'),
            title: 'NovalPie 账号',
            subtitle: session.account.value == null
                ? '登录后在「发现」浏览 NovalPie'
                : '已登录 · ${session.account.value}',
            icon: CupertinoIcons.globe,
            onTap: () => pushNovelPage<void>(
              context,
              ArchiveFeaturePage(
                title: 'NovalPie 账号',
                code: 'NOVALPIE / ACCOUNT',
                child: NovalPieAccountPage(session: session, reduceMotion: state.reduceMotion),
              ),
              reduceMotion: state.reduceMotion,
              slot: ('settings', 'novalpie-account'),
            ),
          ),
        _sectionEntry(
          context,
          id: 'usage',
          title: '使用方式',
          subtitle: '启动与续读、书架及阅读器模式',
          code: 'SYSTEM / USAGE',
          icon: CupertinoIcons.square_grid_2x2,
          options: _usageOptions,
        ),
        _sectionEntry(
          context,
          id: 'reading',
          title: '阅读与外观',
          subtitle: '外观模式、主题配色、字体与听书',
          code: 'SYSTEM / READING',
          icon: CupertinoIcons.textformat,
          options: _readingOptions,
        ),
        _sectionEntry(
          context,
          id: 'effects',
          title: '性能与动效',
          subtitle: '振动反馈、帧率偏好与动态效果',
          code: 'SYSTEM / EFFECTS',
          icon: CupertinoIcons.speedometer,
          options: _effectsOptions,
        ),
        if (LanSyncScope.maybeOf(context) case final sync?) ...[
          FeatureEntry(
            key: const ValueKey('settings-lan-sync'),
            title: '局域网续读',
            subtitle: '连接自己的设备，接着上次的位置阅读',
            icon: CupertinoIcons.wifi,
            onTap: () => pushNovelPage<void>(
              context,
              LanReadingPage(sync: sync, reduceMotion: state.reduceMotion),
              reduceMotion: state.reduceMotion,
              slot: ('settings', 'lan-reading'),
            ),
          ),
        ],
        if (ReadingWidgetBridge.supported) ...[
          FeatureEntry(
            key: const ValueKey('settings-reading-widgets'),
            title: '小组件',
            subtitle: '配置桌面上的阅读主题与隐私',
            icon: CupertinoIcons.square_grid_2x2,
            onTap: () => pushNovelPage<void>(
              context,
              ReadingWidgetSettingsPage(state: state),
              reduceMotion: state.reduceMotion,
              slot: ('settings', 'reading-widgets'),
            ),
          ),
        ],
        _sectionEntry(
          context,
          id: 'data',
          title: '数据与存储',
          subtitle: '阅读历史、缓存管理与备份恢复',
          code: 'SYSTEM / STORAGE',
          icon: CupertinoIcons.folder,
          options: _dataOptions,
        ),
      ];
      final safe = MediaQuery.paddingOf(context);
      return GlassHeaderLayout(
        showHeader: showHeader,
        header: buildHeader(context),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.separated(
              key: const PageStorageKey('settings'),
              padding: featurePadding(context).copyWith(
                left: 24 + safe.left,
                right: 24 + safe.right,
                bottom: safe.bottom + 120,
              ),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 14),
              itemBuilder: (_, index) => entries[index],
            ),
          ),
        ),
      );
    },
  );

  Widget _sectionEntry(
    BuildContext context, {
    required String id,
    required String title,
    required String subtitle,
    required String code,
    required IconData icon,
    required List<Widget> Function(BuildContext) options,
  }) => FeatureEntry(
    key: ValueKey('settings-$id-entry'),
    title: title,
    subtitle: subtitle,
    icon: icon,
    onTap: () => pushNovelPage<void>(
      context,
      ArchiveFeaturePage(
        key: ValueKey('settings-$id-page'),
        title: title,
        code: code,
        child: ActiveListenableBuilder(
          listenable: state.settingsChanges,
          builder: (context) => Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                key: PageStorageKey('settings-$id'),
                padding: featurePadding(context).add(
                  EdgeInsets.only(
                    left: MediaQuery.paddingOf(context).left,
                    right: MediaQuery.paddingOf(context).right,
                  ),
                ),
                children: options(context),
              ),
            ),
          ),
        ),
      ),
      reduceMotion: state.reduceMotion,
      slot: ('settings', id),
    ),
  );

  List<Widget> _usageOptions(BuildContext context) {
    final online = extensions?.installed.isNotEmpty == true && !state.localReaderMode;
    final scopes = {
      if (online) ReadingEntry.discovery,
      ReadingEntry.shelf,
      ReadingEntry.local,
    };
    final direct = scopes.any(state.directReadingOn);
    final startup = state.localReaderMode
        ? (state.combinedShelf ? AppStartPage.shelf : AppStartPage.local)
        : (state.combinedShelf && state.startPage == AppStartPage.local) ||
              (!online && state.startPage == AppStartPage.discovery)
        ? AppStartPage.shelf
        : state.startPage;
    return [
      ContentPanel(
        child: Column(
          children: [
            if (LocalPlatform.readerAppearance) ...[
              _toggleSetting(
                context,
                keyName: 'settings-force-portrait',
                icon: CupertinoIcons.lock_rotation,
                title: '强制竖屏',
                description: '仅本 App 固定竖屏，关闭后跟随系统',
                value: state.forcePortrait,
                onChanged: state.setForcePortrait,
              ),
              const Divider(height: 22),
            ],
            _toggleSetting(
              context,
              keyName: 'settings-direct-reading',
              icon: CupertinoIcons.book_fill,
              title: '点书直接阅读',
              description: '选择适用页面（可多选），从上次位置继续',
              value: direct,
              onChanged: (enabled) {
                if (!enabled) return state.setDirectReading(false);
                final saved = state.directReadingPages.intersection(scopes);
                return state.setDirectReadingPages(
                  saved.isEmpty ? scopes : saved,
                );
              },
            ),
            if (direct)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 36),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final page in scopes)
                      GlassTextButton(
                        key: ValueKey('settings-direct-reading-${page.name}'),
                        selected: state.directReadingOn(page),
                        onPressed: () => _savePreference(
                          context,
                          () => state.setDirectReadingPages({
                            ...state.directReadingPages.where(
                              (p) => p != page && scopes.contains(p),
                            ),
                            if (!state.directReadingOn(page)) page,
                          }),
                        ),
                        child: AppText(page.label),
                      ),
                  ],
                ),
              ),
            const Divider(height: 22),
            GlassSettingMenu<AppStartPage>(
              key: const ValueKey('settings-start-page'),
              icon: CupertinoIcons.house,
              label: '启动页面',
              value: startup,
              options: {
                if (online) AppStartPage.discovery: '发现',
                if (!state.localReaderMode || state.combinedShelf)
                  AppStartPage.shelf: '书架',
                if (!state.combinedShelf) AppStartPage.local: '本地',
              },
              reduceMotion: state.reduceMotion,
              onChanged: (page) =>
                  _savePreference(context, () => state.setStartPage(page)),
            ),
            const Divider(height: 22),
            _toggleSetting(
              context,
              keyName: 'settings-open-recent-on-launch',
              icon: CupertinoIcons.clock,
              title: '启动时继续阅读',
              description: '打开应用后进入最近读过的书',
              value: state.openRecentOnLaunch,
              onChanged: state.setOpenRecentOnLaunch,
            ),
            const Divider(height: 22),
            _toggleSetting(
              context,
              keyName: 'settings-combined-shelf',
              icon: CupertinoIcons.square_stack,
              title: '合并书架',
              description: '已缓存的收藏与本地书统一显示在书架',
              value: state.combinedShelf,
              onChanged: (value) =>
                  state.setNavigationMode(combinedShelf: value),
            ),
            const Divider(height: 22),
            _toggleSetting(
              context,
              keyName: 'settings-local-reader-mode',
              icon: CupertinoIcons.book,
              title: '阅读器模式',
              description: state.combinedShelf ? '只显示合并书架和我的' : '只显示本地和我的',
              value: state.localReaderMode,
              onChanged: (value) =>
                  state.setNavigationMode(localReaderMode: value),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _readingOptions(BuildContext context) => [
    FeatureEntry(
      key: const ValueKey('settings-reading-moments'),
      title: '阅读纪念',
      subtitle: '纪念风格、阅读里程碑与书页终点',
      icon: CupertinoIcons.sparkles,
      onTap: () => pushNovelPage<void>(
        context,
        ReadingMomentsSettingsPage(state: state),
        reduceMotion: state.reduceMotion,
        slot: ('settings', 'reading-moments'),
      ),
    ),
    const SizedBox(height: 14),
    ContentPanel(
      child: Column(
        children: [
          _appearanceSetting(context),
          const Divider(height: 22),
          JellyTapSurface(
            key: const ValueKey('settings-palette'),
            onTap: () => pushNovelPage<void>(
              context,
              PaletteSettingsPage(state: state),
              reduceMotion: state.effectiveReduceMotion,
            ),
            child: const _SettingsRow(
              icon: CupertinoIcons.paintbrush,
              title: '主题配色',
            ),
          ),
          const Divider(height: 22),
          LanguageSettingMenu(
            key: const ValueKey('settings-language'),
            state: state,
          ),
          const Divider(height: 22),
          JellyTapSurface(
            key: const ValueKey('settings-fonts'),
            onTap: () => pushNovelPage<void>(
              context,
              FontSettingsPage(state: state),
              reduceMotion: state.reduceMotion,
            ),
            child: const _SettingsRow(
              icon: CupertinoIcons.textformat,
              title: '字体',
            ),
          ),
          const Divider(height: 22),
          JellyTapSurface(
            key: const ValueKey('settings-dictionaries'),
            onTap: () => showDictionaryManagementSheet(
              context: context,
              reduceMotion: state.reduceMotion,
            ),
            child: const _SettingsRow(icon: CupertinoIcons.book, title: '离线词典'),
          ),
        ],
      ),
    ),
    if (LocalPlatform.listening) ...[
      if (ListeningScope.maybeOf(context) case final listening?)
        if (listening.customSpeech case final settings?) ...[
          const SizedBox(height: 14),
          FeatureEntry(
            title: '自定义语音接口',
            subtitle: 'Microsoft SSML 兼容服务',
            icon: CupertinoIcons.waveform,
            onTap: () => pushNovelPage<void>(
              context,
              CustomSpeechPage(settings: settings, controller: listening),
              reduceMotion: state.reduceMotion,
            ),
          ),
        ],
    ],
  ];

  List<Widget> _effectsOptions(BuildContext context) => [
    sectionHeader(context, '显示流畅度', ''),
    const SizedBox(height: 14),
    const FrameRateOptions(),
    const SizedBox(height: 14),
    ContentPanel(
      key: const ValueKey('settings-performance'),
      onTap: () => pushNovelPage<void>(
        context,
        LowPerformancePage(state: state),
        reduceMotion: state.reduceMotion,
      ),
      child: const Row(
        children: [
          ArchiveIcon(CupertinoIcons.speedometer, size: 21),
          SizedBox(width: 12),
          Expanded(
            child: AppText(
              '低性能设备模式',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          ArchiveIcon(CupertinoIcons.chevron_right, size: 14),
        ],
      ),
    ),
    const SizedBox(height: 24),
    sectionHeader(context, '视觉效果', '玻璃外观 · 实时预览'),
    const SizedBox(height: 14),
    ContentPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _glassSettingLabel(context, '模糊度', '${state.glassBlur.round()}'),
          AppControls.slider(
            context,
            key: const ValueKey('glass-blur-slider'),
            value: state.glassBlur,
            min: 0,
            max: 24,
            divisions: 24,
            onChanged: (value) => state.setGlassBlur(value, persist: false),
            onChangeEnd: state.setGlassBlur,
          ),
          const Divider(height: 22),
          _glassSettingLabel(
            context,
            '不透明度',
            '${(state.glassOpacity * 100).round()}%',
          ),
          AppControls.slider(
            context,
            key: const ValueKey('glass-opacity-slider'),
            value: state.glassOpacity,
            min: 0,
            max: 1,
            divisions: 100,
            onChanged: (value) => state.setGlassOpacity(value, persist: false),
            onChangeEnd: state.setGlassOpacity,
          ),
          GlassTextButton(
            onPressed: () async {
              await state.setGlassBlur(8);
              await state.setGlassOpacity(.87);
            },
            child: const AppText('恢复默认'),
          ),
        ],
      ),
    ),
    const SizedBox(height: 24),
    sectionHeader(context, '交互动效', ''),
    const SizedBox(height: 14),
    ContentPanel(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                ArchiveIcon(
                  CupertinoIcons.circle_grid_3x3,
                  color: Theme.of(context).colorScheme.primary,
                  size: 21,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: AppText(
                    '减少动态效果',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                AppControls.toggle(
                  context,
                  value: state.reduceMotion,
                  onChanged: (value) => _savePreference(
                    context,
                    () => state.setReduceMotion(value),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: 24),
    sectionHeader(context, '触感反馈', ''),
    const SizedBox(height: 14),
    ContentPanel(
      key: const ValueKey('settings-haptics'),
      onTap: () => pushNovelPage<void>(
        context,
        HapticSettingsPage(state: state),
        reduceMotion: state.reduceMotion,
      ),
      child: Row(
        children: [
          const ArchiveIcon(CupertinoIcons.waveform, size: 21),
          const SizedBox(width: 12),
          const Expanded(
            child: AppText(
              '振动反馈',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          AppText(state.haptics.enabled ? '已开启' : '已关闭'),
          const SizedBox(width: 10),
          const ArchiveIcon(CupertinoIcons.chevron_right, size: 14),
        ],
      ),
    ),
  ];

  List<Widget> _dataOptions(BuildContext context) => [
    if (onOpenReadingHistory case final open?) ...[
      sectionHeader(context, '阅读记录', ''),
      const SizedBox(height: 14),
      ContentPanel(
        onTap: () => open(context),
        child: const Row(
          children: [
            ArchiveIcon(CupertinoIcons.clock, size: 21),
            SizedBox(width: 12),
            Expanded(
              child: AppText(
                '阅读历史',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            ArchiveIcon(CupertinoIcons.chevron_right, size: 14),
          ],
        ),
      ),
      const SizedBox(height: 24),
    ],
    if (cachePageBuilder case final buildCachePage?) ...[
      sectionHeader(context, '离线阅读', ''),
      const SizedBox(height: 14),
      ContentPanel(
        onTap: () => pushNovelPage<void>(
          context,
          buildCachePage(context),
          reduceMotion: state.reduceMotion,
        ),
        child: const Row(
          children: [
            ArchiveIcon(CupertinoIcons.cloud_download, size: 21),
            SizedBox(width: 12),
            Expanded(
              child: AppText(
                '缓存管理',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            ArchiveIcon(CupertinoIcons.chevron_right, size: 14),
          ],
        ),
      ),
      if (cacheTasksPageBuilder case final buildTasks?) ...[
        const SizedBox(height: 14),
        ContentPanel(
          key: const ValueKey('settings-cache-tasks'),
          onTap: () => pushNovelPage<void>(
            context,
            buildTasks(context),
            reduceMotion: state.reduceMotion,
          ),
          child: const Row(
            children: [
              ArchiveIcon(CupertinoIcons.list_bullet, size: 21),
              SizedBox(width: 12),
              Expanded(
                child: AppText('缓存任务', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              ArchiveIcon(CupertinoIcons.chevron_right, size: 14),
            ],
          ),
        ),
      ],
      const SizedBox(height: 24),
    ],
    sectionHeader(context, '备份与清理', ''),
    const SizedBox(height: 14),
    ContentPanel(
      key: const ValueKey('settings-backup'),
      onTap: () => pushNovelPage<void>(
        context,
        LibraryBackupPage(state: state),
        reduceMotion: state.reduceMotion,
      ),
      child: const Row(
        children: [
          ArchiveIcon(CupertinoIcons.folder, size: 21),
          SizedBox(width: 12),
          Expanded(
            child: AppText(
              '备份与恢复',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          ArchiveIcon(CupertinoIcons.chevron_right, size: 14),
        ],
      ),
    ),
    if (LocalPlatform.android) ...[
      const SizedBox(height: 14),
      FeatureEntry(
        key: const ValueKey('settings-legacy-import'),
        title: '导入旧版文库记录',
        icon: CupertinoIcons.folder_badge_plus,
        subtitle: '预览后合并，保留较新的阅读进度',
        onTap: () => pushNovelPage<void>(
          context,
          LegacyImportPage(state: state),
          reduceMotion: state.reduceMotion,
        ),
      ),
      const SizedBox(height: 14),
      FeatureEntry(
        title: '清理插图缓存',
        icon: CupertinoIcons.photo,
        subtitle: '释放临时插图内存，保留图书和阅读记录',
        onTap: () async {
          if (!await confirmNovelAction(
            context,
            title: '清理临时插图内存？',
            message: '下次打开插图时会重新读取文件，原书和阅读记录会保留。',
            confirmLabel: '清理内存',
            reduceMotion: state.reduceMotion,
          )) {
            return;
          }
          try {
            ReaderIllustrationCache.shared.clearMemory();
            if (context.mounted) showNovelFeedback(context, '插图内存已清理');
          } catch (_) {
            if (context.mounted) showNovelFeedback(context, '缓存清理失败，请重试');
          }
        },
      ),
    ],
  ];

  Widget _appearanceSetting(BuildContext context) =>
      GlassSettingMenu<ThemeMode>(
        key: const ValueKey('settings-appearance'),
        icon: CupertinoIcons.moon_stars,
        label: '外观模式',
        value: state.theme,
        options: const {
          ThemeMode.system: '跟随系统',
          ThemeMode.light: '浅色',
          ThemeMode.dark: '深色',
        },
        reduceMotion: state.reduceMotion,
        onChanged: (value) =>
            _savePreference(context, () => state.setTheme(value)),
      );

  Widget _glassSettingLabel(BuildContext context, String title, String value) =>
      Row(
        children: [
          Expanded(
            child: AppText(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          AppText(
            value,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );

  Widget _toggleSetting(
    BuildContext context, {
    required String keyName,
    required IconData icon,
    required String title,
    required String description,
    required bool value,
    required Future<void> Function(bool) onChanged,
  }) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ArchiveIcon(icon, size: 21),
            const SizedBox(width: 12),
            Expanded(
              child: AppText(
                title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            AppControls.toggle(
              context,
              key: ValueKey(keyName),
              value: value,
              onChanged: (value) =>
                  _savePreference(context, () => onChanged(value)),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 33, top: 4),
          child: AppText(
            description,
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _savePreference(
    BuildContext context,
    Future<void> Function() save,
  ) async {
    try {
      await save();
    } catch (_) {
      if (context.mounted) showNovelFeedback(context, '设置保存失败，请重试');
    }
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Row(
      children: [
        ArchiveIcon(icon, size: 21),
        const SizedBox(width: 12),
        Expanded(
          child: AppText(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 12),
        const ArchiveIcon(CupertinoIcons.chevron_forward, size: 14),
      ],
    ),
  );
}
