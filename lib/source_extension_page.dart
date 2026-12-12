import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'local_books.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'catalog.dart';
import 'feature_pages.dart' show confirmNovelAction;
import 'loading_ui.dart';
import 'source_extensions.dart';

typedef OpenExtensionBook = void Function(BuildContext context, Novel book);
typedef OpenConnector =
    void Function(BuildContext context, InstalledSourceExtension source);

void openSourceExtensions(
  BuildContext context,
  SourceExtensions extensions, {
  required OpenExtensionBook onOpen,
  required OpenConnector onOpenConnector,
  required bool reduceMotion,
}) => pushNovelPage<void>(
  context,
  SourceExtensionsPage(
    extensions: extensions,
    onOpen: onOpen,
    onOpenConnector: onOpenConnector,
    reduceMotion: reduceMotion,
  ),
  reduceMotion: reduceMotion,
  slot: 'source-extensions',
);

String _error(Object error) => switch (error) {
  FormatException() => error.message,
  _ => '无法访问书源，请检查网络或稍后重试',
};

class SourceExtensionsPage extends StatefulWidget {
  const SourceExtensionsPage({
    super.key,
    required this.extensions,
    required this.onOpen,
    required this.onOpenConnector,
    required this.reduceMotion,
  });

  final SourceExtensions extensions;
  final OpenExtensionBook onOpen;
  final OpenConnector onOpenConnector;
  final bool reduceMotion;

  @override
  State<SourceExtensionsPage> createState() => _SourceExtensionsPageState();
}

class _SourceExtensionsPageState extends State<SourceExtensionsPage> {
  bool _busy = false;

  Future<void> _add({String? indexUrl}) async {
    if (_busy) return;
    final address =
        indexUrl ??
        await showDialog<String>(
          context: context,
          builder: (context) {
            var value = '';
            return AlertDialog(
              title: const AppText('添加书源仓库'),
              content: TextField(
                autofocus: true,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                decoration: const InputDecoration(
                  labelText: '仓库索引网址',
                  hintText: 'https://…/index.json',
                ),
                onChanged: (text) => value = text,
                onSubmitted: (text) => Navigator.pop(context, text),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const AppText('取消'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, value),
                  child: const AppText('添加'),
                ),
              ],
            );
          },
        );
    if (!mounted || address == null || address.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final index = await widget.extensions.addIndex(address);
      if (mounted) _openIndex(index.url, initial: index);
    } catch (error) {
      if (mounted) showNovelFeedback(context, _error(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openIndex(Uri url, {SourceExtensionIndex? initial}) =>
      pushNovelPage<void>(
        context,
        _SourceIndexPage(
          extensions: widget.extensions,
          url: url,
          initial: initial ?? widget.extensions.cachedIndex(url),
        ),
        reduceMotion: widget.reduceMotion,
      );

  Future<void> _remove(Uri url) async {
    final confirmed = await confirmNovelAction(
      context,
      title: '移除书源仓库？',
      confirmLabel: '移除',
      message: '已安装的书源仍可使用。',
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.extensions.removeIndex(url);
    } catch (error) {
      if (mounted) showNovelFeedback(context, _error(error));
    }
  }

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: '书源扩展',
    code: 'READING / SOURCES',
    actions: [
      GlassIconButton(
        icon: CupertinoIcons.add,
        label: '添加书源仓库',
        onPressed: _busy ? null : _add,
      ),
    ],
    child: ListenableBuilder(
      listenable: widget.extensions,
      builder: (context, _) => ListView(
        padding: featurePadding(context),
        children: [
          if (_busy) const RefreshProgress(label: '正在读取仓库'),
          if (widget.extensions.checkingForUpdates)
            const RefreshProgress(label: '正在检查书源更新'),
          const AppText('已安装'),
          const SizedBox(height: 8),
          InstalledSourceList(
            extensions: widget.extensions,
            reduceMotion: widget.reduceMotion,
            onOpen: widget.onOpen,
            onOpenConnector: widget.onOpenConnector,
            allowUninstall: true,
          ),
          const SizedBox(height: 24),
          const AppText('书源仓库'),
          const SizedBox(height: 8),
          if (!widget.extensions.indexes.contains(
            Uri.parse(readingSourcesIndex),
          ))
            GlassTextButton(
              onPressed: _busy
                  ? null
                  : () => _add(indexUrl: readingSourcesIndex),
              child: const AppText('添加 Reading 书源仓库'),
            ),
          if (widget.extensions.indexes.isEmpty)
            const AppText('暂无仓库。点击右上角添加索引网址。'),
          for (final url in widget.extensions.indexes)
            ContentPanel(
              child: ListTile(
                title: AppText(_repositoryTitle(url)),
                subtitle: AppText(
                  url.toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _openIndex(url),
                trailing: GlassIconButton(
                  icon: CupertinoIcons.trash,
                  label: '移除仓库',
                  onPressed: () => _remove(url),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  String _repositoryTitle(Uri url) {
    final name = widget.extensions.cachedIndex(url)?.name ?? url.host;
    final updates = widget.extensions.updatesFor(url);
    return updates == 0 ? name : '$name · $updates 个书源可更新';
  }
}

class InstalledSourceList extends StatelessWidget {
  const InstalledSourceList({
    super.key,
    required this.extensions,
    required this.reduceMotion,
    required this.onOpen,
    required this.onOpenConnector,
    this.allowUninstall = false,
  });

  final SourceExtensions extensions;
  final bool reduceMotion, allowUninstall;
  final OpenExtensionBook onOpen;
  final OpenConnector onOpenConnector;

  Future<void> _uninstall(
    BuildContext context,
    InstalledSourceExtension source,
  ) async {
    if (!await confirmNovelAction(
          context,
          title: '卸载${source.name}？',
          confirmLabel: '卸载',
          message: '书签、阅读记录和已下载章节会保留。',
        ) ||
        !context.mounted)
      return;
    try {
      await extensions.uninstall(source.id);
    } catch (error) {
      if (context.mounted) showNovelFeedback(context, _error(error));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: extensions,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (extensions.installed.isEmpty) const AppText('暂无已安装的书源。'),
        for (final source in extensions.installed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ContentPanel(
              child: ListTile(
                title: AppText(source.name),
                subtitle: AppText(
                  source.connector != null && source.driver == null
                      ? '请在仓库中更新此书源'
                      : '${source.base.host} · v${source.version}',
                ),
                leading: const ArchiveIcon(CupertinoIcons.book),
                onTap: () {
                  if (source.requiresLogin &&
                      extensions.webAccountFor(source.id)?.account.value ==
                          null) {
                    onOpenConnector(context, source);
                  } else if (source.connector != null) {
                    if (source.driver == null) {
                      showNovelFeedback(context, '请打开书源仓库并更新此扩展');
                    } else {
                      onOpenConnector(context, source);
                    }
                  } else {
                    pushNovelPage<void>(
                      context,
                      _ExtensionBooksPage(
                        repository: extensions.source(source.id),
                        name: source.name,
                        onOpen: onOpen,
                      ),
                      reduceMotion: reduceMotion,
                    );
                  }
                },
                trailing: allowUninstall
                    ? GlassIconButton(
                        icon: CupertinoIcons.trash,
                        label: '卸载${source.name}',
                        onPressed: () => _uninstall(context, source),
                      )
                    : const ArchiveIcon(CupertinoIcons.chevron_forward),
              ),
            ),
          ),
      ],
    ),
  );
}

class _SourceIndexPage extends StatefulWidget {
  const _SourceIndexPage({
    required this.extensions,
    required this.url,
    required this.initial,
  });

  final SourceExtensions extensions;
  final Uri url;
  final SourceExtensionIndex? initial;

  @override
  State<_SourceIndexPage> createState() => _SourceIndexPageState();
}

class _SourceIndexPageState extends State<_SourceIndexPage> {
  late Future<SourceExtensionIndex> _index = widget.initial == null
      ? widget.extensions.loadIndex(widget.url)
      : Future.value(widget.initial!);
  bool _busy = false;

  Future<void> _install(
    SourceExtensionIndex index,
    SourceExtensionEntry entry,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final source = await widget.extensions.inspect(index, entry);
      if (!mounted) return;
      final installed = widget.extensions.installedById(source.id);
      if (!await confirmNovelAction(
            context,
            title: installed == null
                ? '安装${source.name}？'
                : '更新${source.name}？',
            message: [
              '此书源将访问 ${source.base.host}。',
              if (source.webAccount != null) '支持官网登录，登录后会使用该站点的浏览器会话。请核对域名。',
              if (source.sections.isNotEmpty)
                '栏目：${source.sections.keys.join('、')}',
              if (source.actions.isNotEmpty)
                '书籍操作：${source.actions.keys.join('、')}',
            ].join('\n'),
            confirmLabel: installed == null ? '安装' : '更新',
          ) ||
          !mounted)
        return;
      await widget.extensions.install(source);
      if (mounted) {
        showNovelFeedback(context, installed == null ? '书源已安装' : '书源已更新');
      }
    } catch (error) {
      if (mounted) showNovelFeedback(context, _error(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: '仓库扩展',
    code: widget.url.host,
    actions: [
      GlassIconButton(
        icon: CupertinoIcons.arrow_clockwise,
        label: '刷新仓库',
        onPressed: _busy
            ? null
            : () => setState(() {
                _index = widget.extensions.loadIndex(widget.url);
              }),
      ),
    ],
    child: FutureBuilder<SourceExtensionIndex>(
      future: _index,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ListView(
            padding: featurePadding(context),
            children: [AppText(_error(snapshot.error!))],
          );
        }
        if (snapshot.data == null ||
            snapshot.connectionState == ConnectionState.waiting) {
          return const ReaderLoadingIndicator();
        }
        return ListenableBuilder(
          listenable: widget.extensions,
          builder: (context, _) {
            final index =
                widget.extensions.cachedIndex(widget.url) ?? snapshot.data!;
            return ListView(
              padding: featurePadding(context),
              children: [
                AppText(
                  index.name,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                if (_busy) const RefreshProgress(label: '正在校验书源'),
                if (index.entries.isEmpty) const AppText('这个仓库暂无扩展。'),
                for (final entry in index.entries) _entry(index, entry),
              ],
            );
          },
        );
      },
    ),
  );

  Widget _entry(SourceExtensionIndex index, SourceExtensionEntry entry) {
    final current = widget.extensions.installedById(entry.id);
    final conflict = current != null && current.index != index.url;
    final available =
        current == null || !conflict && entry.version > current.version;
    final label = conflict
        ? '来自其他仓库'
        : !available
        ? '已安装'
        : current == null
        ? '安装'
        : '更新';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ContentPanel(
        child: ListTile(
          title: AppText(entry.name),
          subtitle: AppText('版本 ${entry.version}'),
          trailing: GlassTextButton(
            compact: true,
            onPressed: !_busy && available
                ? () => _install(index, entry)
                : null,
            child: AppText(label),
          ),
        ),
      ),
    );
  }
}

class _ExtensionBooksPage extends StatefulWidget {
  const _ExtensionBooksPage({
    required this.repository,
    required this.name,
    required this.onOpen,
  });
  final ExtensionNovelRepository repository;
  final String name;
  final OpenExtensionBook onOpen;

  @override
  State<_ExtensionBooksPage> createState() => _ExtensionBooksPageState();
}

class _ExtensionBooksPageState extends State<_ExtensionBooksPage> {
  late Future<List<Novel>> _items = widget.repository.list();
  String _query = '';

  void _search(String query) => setState(() {
    _query = query.trim();
    _items = _query.isEmpty
        ? widget.repository.list()
        : widget.repository.search(_query);
  });

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: widget.name,
    code: 'READING / SOURCE',
    actions: [
      GlassIconButton(
        icon: CupertinoIcons.arrow_clockwise,
        label: '刷新书籍',
        onPressed: () => _search(_query),
      ),
    ],
    child: FutureBuilder<List<Novel>>(
      future: _items,
      builder: (context, snapshot) {
        final books = snapshot.data ?? const <Novel>[];
        return ListView.builder(
          padding: featurePadding(context),
          itemCount: books.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: TextField(
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(CupertinoIcons.search),
                    hintText: '搜索本书源',
                  ),
                  onSubmitted: _search,
                ),
              );
            }
            if (index == 1) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const RefreshProgress(label: '正在取回书籍');
              }
              if (snapshot.hasError) return AppText(_error(snapshot.error!));
              if (books.isEmpty) return const AppText('没有找到书籍。');
              return const SizedBox.shrink();
            }
            final book = books[index - 2];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ContentPanel(
                child: ListTile(
                  leading: NovelCover(book, width: 36, height: 50),
                  title: AppText(book.title),
                  subtitle: book.author.isEmpty ? null : AppText(book.author),
                  onTap: () => widget.onOpen(context, book),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class SourceDetailActions extends StatefulWidget {
  const SourceDetailActions({
    super.key,
    required this.source,
    required this.book,
    required this.local,
    required this.reduceMotion,
  });
  final ExtensionNovelRepository source;
  final Novel book;
  final LocalBookStore local;
  final bool reduceMotion;
  @override
  State<SourceDetailActions> createState() => _SourceDetailActionsState();
}

class _SourceDetailActionsState extends State<SourceDetailActions> {
  SourceBookAction? pending;
  Future<void> _open(SourceBookAction action) async {
    if (pending != null) return;
    setState(() => pending = action);
    Directory? temp;
    try {
      if (!action.epub) {
        if (!await launchUrl(action.url, mode: LaunchMode.externalApplication))
          throw const FormatException('无法打开链接');
        return;
      }
      if (!await confirmNovelAction(
            context,
            title: '下载 EPUB？',
            message: '从 ${action.url.host} 下载《${widget.book.title}》并导入本地书架。',
            confirmLabel: '下载',
            reduceMotion: widget.reduceMotion,
          ) ||
          !mounted)
        return;
      final local = widget.local;
      final title = widget.book.title.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
      final bytes = await widget.source.download(action);
      temp = await (await getTemporaryDirectory()).createTemp('source-');
      final file = await File('${temp.path}/book.epub').writeAsBytes(bytes);
      await local.importFile('$title.epub', file.path);
      if (mounted) showNovelFeedback(context, 'EPUB 已导入本地书架');
    } catch (error) {
      if (mounted)
        showNovelFeedback(
          context,
          error is FormatException ? error.message : '书源操作失败，请稍后重试',
        );
    } finally {
      if (mounted) setState(() => pending = null);
      try {
        await temp?.delete(recursive: true);
      } on FileSystemException {
        /* temporary cache already removed */
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.source.actionsFor(widget.book.id);
    if (actions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final action in actions)
            GlassTextButton(
              onPressed: pending == null ? () => _open(action) : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    action.epub
                        ? CupertinoIcons.cloud_download
                        : CupertinoIcons.link,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  AppText(pending == action ? '处理中…' : action.label),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
