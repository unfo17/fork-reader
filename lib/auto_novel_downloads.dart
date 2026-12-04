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
      final file = files.length == 1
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
