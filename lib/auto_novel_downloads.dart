import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_ui.dart';
import 'app_interactions.dart';
import 'auto_novel_repository.dart';
import 'catalog.dart';
import 'local_books.dart';

class AutoNovelDownloads extends StatefulWidget {
  const AutoNovelDownloads({
    super.key,
    required this.novel,
    required this.source,
    required this.books,
    required this.reduceMotion,
    required this.onRead,
  });

  final Novel novel;
  final AutoNovelRepository source;
  final LocalBookStore books;
  final bool reduceMotion;
  final ValueChanged<Novel> onRead;

  @override
  State<AutoNovelDownloads> createState() => _AutoNovelDownloadsState();
}

class _AutoNovelDownloadsState extends State<AutoNovelDownloads> {
  bool _busy = false;
  bool _updatingFavorite = false;
  String? _failure;

  Future<void> _download(
    List<AutoNovelDownload> files, {
    required bool read,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final selected = files.length == 1
          ? files.single
          : await showJellySheet<AutoNovelDownload>(
              context: context,
              reduceMotion: widget.reduceMotion,
              heightFactor: .75,
              builder: (sheet) => ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                children: [
                  const AppText('选择要下载的 EPUB 卷'),
                  for (final file in files)
                    ListTile(
                      title: AppText(file.label),
                      onTap: () => Navigator.pop(sheet, file),
                    ),
                ],
              ),
            );
      if (!mounted || selected == null) return;
      final file = await showJellySheet<AutoNovelDownload>(
        context: context,
        reduceMotion: widget.reduceMotion,
        maxHeight: MediaQuery.sizeOf(context).height * .75,
        builder: (_) => _EpubOptions(source: widget.source, file: selected),
      );
      if (!mounted || file == null) return;
      final cache = await getTemporaryDirectory();
      final work = await cache.createTemp('auto-novel-');
      try {
        final path = File('${work.path}/book.epub');
        await widget.source.download(file, path);
        final book = await widget.books.importFile(file.filename, path.path);
        if (!mounted) return;
        if (read) {
          widget.onRead(book);
        } else {
          showNovelFeedback(context, 'EPUB 已保存到本地书库');
        }
      } finally {
        await work.delete(recursive: true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _failure = error is FormatException
              ? error.message.toString()
              : 'EPUB 下载或导入失败，请检查网络后重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _favorite() async {
    final source = widget.source;
    final id = widget.novel.id;
    if (_updatingFavorite || source.session.account.value == null) return;
    setState(() => _updatingFavorite = true);
    try {
      final folders = await source.favoriteFolders(wenku: source.isWenku(id));
      if (!mounted) return;
      final selected = await showJellySheet<String>(
        context: context,
        reduceMotion: widget.reduceMotion,
        maxHeight: MediaQuery.sizeOf(context).height * .68,
        builder: (sheet) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const AppText('机翻机器人收藏夹'),
            for (final folder in folders)
              ListTile(
                title: AppText(folder.title),
                selected: source.favoriteFolder(id) == folder.id,
                onTap: () => Navigator.pop(sheet, folder.id),
              ),
            if (source.favoriteFolder(id) != null)
              ListTile(
                title: const AppText('取消官网收藏'),
                onTap: () => Navigator.pop(sheet, ''),
              ),
          ],
        ),
      );
      if (!mounted || selected == null) return;
      await source.setFavorite(id, selected.isEmpty ? null : selected);
    } catch (error) {
      if (mounted) {
        showNovelFeedback(
          context,
          error is FormatException ? error.message.toString() : '官网收藏更新失败，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _updatingFavorite = false);
    }
  }

  Future<void> _openWebsite() async {
    try {
      if (await launchUrl(
        widget.source.sitePage(widget.novel.id),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Show the same feedback when the system has no available browser.
    }
    if (mounted) showNovelFeedback(context, '无法打开浏览器');
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.source.downloads(widget.novel);
    final byVolume = widget.source.isWenku(widget.novel.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            ValueListenableBuilder<String?>(
              valueListenable: widget.source.session.account,
              builder: (context, account, _) => account == null
                  ? const SizedBox.shrink()
                  : GlassTextButton(
                      onPressed: _updatingFavorite ? null : _favorite,
                      child: AppText(
                        widget.source.favoriteFolder(widget.novel.id) == null
                            ? '官网收藏'
                            : '管理官网收藏',
                      ),
                    ),
            ),
            if (files.isNotEmpty)
              GlassTextButton(
                onPressed: _busy ? null : () => _download(files, read: false),
                child: AppText(_busy ? '正在下载并导入…' : '下载 EPUB'),
              ),
            if (byVolume && files.isNotEmpty)
              GlassTextButton(
                onPressed: _busy ? null : () => _download(files, read: true),
                child: const AppText('下载并阅读'),
              ),
            GlassIconButton(
              icon: CupertinoIcons.arrow_up_right,
              label: '在机翻机器人官网查看',
              onPressed: _openWebsite,
            ),
          ],
        ),
        if (_failure != null || files.isEmpty) ...[
          const SizedBox(height: 8),
          AppText(_failure ?? '官网暂未提供可下载的 EPUB 译本'),
        ],
      ],
    );
  }
}

class _EpubOptions extends StatefulWidget {
  const _EpubOptions({required this.source, required this.file});
  final AutoNovelRepository source;
  final AutoNovelDownload file;

  @override
  State<_EpubOptions> createState() => _EpubOptionsState();
}

class _EpubOptionsState extends State<_EpubOptions> {
  late final _enabled = {...widget.source.downloadPriority};
  late final _order = {
    ...widget.source.downloadPriority,
    ...AutoNovelTranslator.values,
  }.toList();
  late final _hasTranslations = widget.file.uri.queryParameters['mode'] != 'jp';
  late AutoNovelEpubLanguage _language = _hasTranslations
      ? AutoNovelEpubLanguage.chinese
      : AutoNovelEpubLanguage.japanese;
  bool _parallel = false;
  bool _saving = false;

  void _shift(int from, int to) => setState(() {
    final translator = _order.removeAt(from);
    _order.insert(to, translator);
  });

  Future<void> _confirm() async {
    final translators = _order.where(_enabled.contains).toList();
    setState(() => _saving = true);
    try {
      if (_language != AutoNovelEpubLanguage.japanese) {
        await widget.source.saveDownloadPriority(translators);
      }
      if (mounted) {
        Navigator.pop(
          context,
          widget.source.configureDownload(
            widget.file,
            language: _language,
            translators: translators,
            parallel: _parallel,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showNovelFeedback(context, '下载选项保存失败，请重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.all(20),
    children: [
      const AppText('EPUB 下载选项'),
      const SizedBox(height: 10),
      DropdownButton<AutoNovelEpubLanguage>(
        value: _language,
        isExpanded: true,
        onChanged: (language) {
          if (language != null) setState(() => _language = language);
        },
        items: [
          for (final language in AutoNovelEpubLanguage.values)
            if ((language == AutoNovelEpubLanguage.japanese &&
                    widget.file.uri.queryParameters.containsKey('type')) ||
                (language != AutoNovelEpubLanguage.japanese &&
                    _hasTranslations))
              DropdownMenuItem(value: language, child: AppText(language.label)),
        ],
      ),
      if (_language != AutoNovelEpubLanguage.japanese) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const AppText('并列保留译文'),
          subtitle: const AppText('关闭时按下方优先级选取译文'),
          value: _parallel,
          onChanged: (value) => setState(() => _parallel = value),
        ),
        for (final (index, translator) in _order.indexed)
          Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: AppText(translator.label),
                  value: _enabled.contains(translator),
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      _enabled.add(translator);
                    } else {
                      _enabled.remove(translator);
                    }
                  }),
                ),
              ),
              IconButton(
                tooltip: '上移 ${translator.label}',
                onPressed: index == 0 ? null : () => _shift(index, index - 1),
                icon: const Icon(CupertinoIcons.arrow_up),
              ),
              IconButton(
                tooltip: '下移 ${translator.label}',
                onPressed: index == _order.length - 1
                    ? null
                    : () => _shift(index, index + 1),
                icon: const Icon(CupertinoIcons.arrow_down),
              ),
            ],
          ),
      ],
      const SizedBox(height: 12),
      GlassTextButton(
        onPressed:
            _saving ||
                (_language != AutoNovelEpubLanguage.japanese &&
                    _enabled.isEmpty)
            ? null
            : _confirm,
        child: const AppText('开始下载'),
      ),
    ],
  );
}
