import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:webview_flutter/webview_flutter.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';

import 'local_books.dart';

import 'novalpie_session.dart';

class NovalPieChapterPage extends StatefulWidget {
  const NovalPieChapterPage({
    super.key,
    required this.session,
    required this.page,
  });

  final NovalPieSession session;
  final Uri page;

  @override
  State<NovalPieChapterPage> createState() => _NovalPieChapterPageState();
}

class _NovalPieChapterPageState extends State<NovalPieChapterPage> {
  final _owner = Object();
  late final _browser = widget.session.openReaderPage(widget.page, _owner);

  @override
  void dispose() {
    widget.session.closeReaderPage(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: 'NovalPie 官网阅读',
    code: 'SOURCE / READER',
    actions: [
      GlassTextButton(
        compact: true,
        onPressed: () {
          widget.session.closeReaderPage(_owner);
          Navigator.pop(context, true);
        },
        child: const AppText('返回重试'),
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
            return const Center(child: AppText('暂时无法打开 NovalPie 章节'));
          }
          return const Center(child: CircularProgressIndicator());
        },
      ),
    ),
  );
}

Future<void> downloadNovalPieEpub(
  BuildContext context, {
  required NovalPieSession session,
  required Uri page,
  required LocalBookStore books,
  required bool reduceMotion,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void feedback(String message) {
    if (context.mounted) {
      showNovelFeedback(context, message);
    } else if (messenger?.mounted == true) {
      messenger!.showSnackBar(SnackBar(content: AppText(message)));
    }
  }

  NovalPieEpubExport? export;
  Directory? work;
  bool submitted = false;
  try {
    final job = export = session.openEpubExport(page);
    NovalPieEpubQuote? updated;
    while (true) {
      if (!context.mounted) return;
      final approved = await showJellySheet<NovalPieEpubQuote>(
        context: context,
        reduceMotion: reduceMotion,
        builder: (_) => _NovalPieQuoteSheet(job: job, updated: updated),
      );
      if (approved == null) return;
      feedback('正在核对官网积分');
      updated = await job.confirm(approved);
      if (updated == null) {
        submitted = true;
        break;
      }
    }
    feedback('EPUB 正在后台下载，完成后自动导入书架');
    final file = await job.waitForFile();
    if (file == null) return;
    work = await (await getTemporaryDirectory()).createTemp('novalpie-');
    final path = File('${work.path}/book.epub');
    await job.writeFile(path, file.length);
    await books.importFile(file.name, path.path);
    feedback('EPUB 已导入本地书架');
  } catch (error) {
    final message = error is FormatException
        ? error.message.toString()
        : submitted
        ? 'EPUB 下载或导入失败'
        : '暂时无法获取 EPUB 下载信息，请重试';
    feedback(
      submitted && !message.contains('积分记录') ? '$message。请先核对官网积分记录。' : message,
    );
  } finally {
    await export?.close();
    try {
      await work?.delete(recursive: true);
    } on FileSystemException {
      // The cache can already have been cleared by the OS.
    }
  }
}

class _NovalPieQuoteSheet extends StatefulWidget {
  const _NovalPieQuoteSheet({required this.job, required this.updated});

  final NovalPieEpubExport job;
  final NovalPieEpubQuote? updated;

  @override
  State<_NovalPieQuoteSheet> createState() => _NovalPieQuoteSheetState();
}

class _NovalPieQuoteSheetState extends State<_NovalPieQuoteSheet> {
  bool _closing = false;
  late final Future<NovalPieEpubQuote> _quote = switch (widget.updated) {
    final updated? => Future.value(updated),
    null => widget.job.quote(),
  };

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
    child: FutureBuilder<NovalPieEpubQuote>(
      future: _quote,
      builder: (context, snapshot) {
        final quote = snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppText(
              '下载 EPUB',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            if (quote != null) ...[
              if (widget.updated != null) const AppText('请重新确认官网积分与下载费用。'),
              for (final (label, value) in [
                ('当前总积分', quote.balance.toString()),
                ('本次扣除', quote.cost.toString()),
                (
                  '扣除后剩余',
                  quote.balance >= quote.cost
                      ? (quote.balance - quote.cost).toString()
                      : '—',
                ),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(child: AppText(label)),
                      AppText(value),
                    ],
                  ),
                ),
              if (quote.balance < quote.minimum)
                AppText('官网要求至少 ${quote.minimum} 积分才可下载。')
              else if (quote.balance < quote.cost)
                const AppText('积分不足。')
              else if (!quote.available)
                const AppText('官网当前无法下载本书。'),
              const SizedBox(height: 12),
              GlassTextButton(
                key: const ValueKey('novalpie-confirm-download'),
                onPressed: quote.available && !_closing
                    ? () {
                        setState(() => _closing = true);
                        Navigator.pop(context, quote);
                      }
                    : null,
                child: const AppText('确认下载'),
              ),
            ] else if (snapshot.hasError)
              AppText(
                snapshot.error is FormatException
                    ? (snapshot.error as FormatException).message
                    : '暂时无法获取官网积分与下载费用',
              )
            else
              const Center(child: CupertinoActivityIndicator()),
            const SizedBox(height: 8),
            GlassTextButton(
              onPressed: _closing ? null : () => Navigator.pop(context),
              child: const AppText('取消'),
            ),
          ],
        );
      },
    ),
  );
}
