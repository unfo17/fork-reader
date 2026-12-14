import 'archive_feature_ui.dart' show BookSourceAction;
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'source_extension_page.dart' show SourceActionBar;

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
    required this.downloadInHeader,
    required this.reduceMotion,
    required this.onRead,
    this.onReviews,
  });

  final Novel novel;
  final AutoNovelRepository source;
  final LocalBookStore books;
  final bool downloadInHeader;
  final bool reduceMotion;
  final ValueChanged<Novel> onRead;
  final VoidCallback? onReviews;

  @override
  AutoNovelDownloadsState createState() => AutoNovelDownloadsState();
}

typedef _EpubSelection = ({AutoNovelDownload file, bool read});

class AutoNovelDownloadsState extends State<AutoNovelDownloads> {
  bool _busy = false;

  String? _failure;

  Future<void> openDownloads() async {
    final files = widget.source.downloads(widget.novel);
    if (_busy || files.isEmpty) return;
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
      final selection = await showJellySheet<_EpubSelection>(
        context: context,
        reduceMotion: widget.reduceMotion,
        maxHeight: MediaQuery.sizeOf(context).height * .75,
        builder: (_) => _EpubOptions(
          source: widget.source,
          file: selected,
          allowRead: widget.source.isWenku(widget.novel.id),
        ),
      );
      if (!mounted || selection == null) return;
      final file = selection.file;
      final cache = await getTemporaryDirectory();
      final work = await cache.createTemp('auto-novel-');
      try {
        final path = File('${work.path}/book.epub');
        await widget.source.download(file, path);
        final book = await widget.books.importFile(file.filename, path.path);
        if (!mounted) return;
        if (selection.read) {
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

  @override
  Widget build(BuildContext context) {
    final files = widget.source.downloads(widget.novel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ValueListenableBuilder<String?>(
          valueListenable: widget.source.session.account,
          builder: (context, name, _) => SourceActionBar(
            key: ValueKey((widget.novel.id, name)),
            community: widget.source.community(widget.novel.id),
            website: widget.source.sitePage(widget.novel.id),
            onReviews: widget.onReviews,
            reduceMotion: widget.reduceMotion,
            showDownload: !widget.downloadInHeader && files.isNotEmpty,
            onDownload: _busy ? null : openDownloads,
            busy: _busy,
          ),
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
  const _EpubOptions({
    required this.source,
    required this.file,
    required this.allowRead,
  });
  final AutoNovelRepository source;
  final AutoNovelDownload file;
  final bool allowRead;

  @override
  State<_EpubOptions> createState() => _EpubOptionsState();
}

class _EpubOptionsState extends State<_EpubOptions> {
  late final _enabled = {...widget.source.downloadPriority};
  late final _order = {
    ...widget.source.downloadPriority,
    ...AutoNovelTranslator.values,
  }.toList();
  late final _hasTranslations = widget.source.hasDownloadTranslations(
    widget.file,
  );
  late AutoNovelEpubLanguage _language = _hasTranslations
      ? AutoNovelEpubLanguage.chinese
      : AutoNovelEpubLanguage.japanese;
  bool _parallel = false;
  bool _saving = false;

  void _shift(int from, int to) => setState(() {
    final translator = _order.removeAt(from);
    _order.insert(to, translator);
  });

  Future<void> _confirm({required bool read}) async {
    final translators = _order.where(_enabled.contains).toList();
    setState(() => _saving = true);
    try {
      if (_language != AutoNovelEpubLanguage.japanese) {
        await widget.source.saveDownloadPriority(translators);
      }
      if (mounted) {
        Navigator.pop(context, (
          file: widget.source.configureDownload(
            widget.file,
            language: _language,
            translators: translators,
            parallel: _parallel,
          ),
          read: read,
        ));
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
                    widget.source.providesOriginalDownload(widget.file)) ||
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
      Wrap(
        spacing: 10,
        runSpacing: 4,
        children: [
          BookSourceAction(
            icon: CupertinoIcons.arrow_down_to_line,
            label: '开始下载',
            onPressed: _canConfirm ? () => _confirm(read: false) : null,
          ),
          if (widget.allowRead)
            BookSourceAction(
              icon: CupertinoIcons.play_fill,
              label: '下载并阅读',
              onPressed: _canConfirm ? () => _confirm(read: true) : null,
            ),
        ],
      ),
    ],
  );

  bool get _canConfirm =>
      !_saving &&
      (_language == AutoNovelEpubLanguage.japanese || _enabled.isNotEmpty);
}
