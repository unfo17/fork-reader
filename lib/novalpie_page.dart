import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
import 'local_books.dart';
import 'novalpie_repository.dart';
import 'novalpie_session.dart';

class NovalPieAccountPage extends StatelessWidget {
  const NovalPieAccountPage({
    super.key,
    required this.session,
    required this.reduceMotion,
  });

  final NovalPieSession session;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.account,
    builder: (context, account, _) => ListView(
      padding: featurePadding(context),
      children: [
        FeatureEntry(
          key: const ValueKey('novalpie-login'),
          title: account == null ? '登录 NovalPie' : '已登录 · $account',
          subtitle: account == null ? '完成官网验证后，书目和收藏会显示在「发现」' : '管理登录会话',
          icon: CupertinoIcons.person_crop_circle,
          onTap: () => pushNovelPage<void>(
            context,
            _NovalPieLogin(session: session),
            reduceMotion: reduceMotion,
          ),
        ),
        if (account != null) ...[
          const SizedBox(height: 14),
          FeatureEntry(
            key: const ValueKey('novalpie-logout'),
            title: '退出登录',
            icon: CupertinoIcons.square_arrow_right,
            onTap: () async {
              try {
                await session.logout();
              } catch (_) {
                if (context.mounted) {
                  showNovelFeedback(context, 'NovalPie 退出失败，请重试');
                }
              }
            },
          ),
        ],
      ],
    ),
  );
}

class _NovalPieLogin extends StatefulWidget {
  const _NovalPieLogin({required this.session});
  final NovalPieSession session;

  @override
  State<_NovalPieLogin> createState() => _NovalPieLoginState();
}

class _NovalPieLoginState extends State<_NovalPieLogin> {
  late Future<WebViewController> _browser = widget.session.openLogin();
  bool _verifying = false;

  Future<void> _verify() async {
    if (_verifying) return;
    setState(() => _verifying = true);
    try {
      final verified = await widget.session.verify();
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
          error is FormatException
              ? error.message.toString()
              : '暂时无法确认 NovalPie 登录状态',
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const AppText('NovalPie 登录'),
      actions: [
        TextButton(
          key: const ValueKey('novalpie-verify-login'),
          onPressed: _verifying ? null : _verify,
          child: AppText(_verifying ? '正在确认' : '完成登录'),
        ),
      ],
    ),
    body: SafeArea(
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const AppText('NovalPie 官网阅读'),
      actions: [
        TextButton(
          onPressed: () {
            widget.session.closeReaderPage(_owner);
            Navigator.pop(context, true);
          },
          child: const AppText('返回重试'),
        ),
      ],
    ),
    body: SafeArea(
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

class NovalPieBookActions extends StatefulWidget {
  const NovalPieBookActions({
    super.key,
    required this.source,
    required this.bookId,
    required this.onDownload,
    this.onReviews,
  });
  final NovalPieRepository source;
  final int bookId;
  final VoidCallback onDownload;
  final VoidCallback? onReviews;

  @override
  State<NovalPieBookActions> createState() => _NovalPieBookActionsState();
}

class _NovalPieBookActionsState extends State<NovalPieBookActions> {
  bool? _favorite;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final selected = await widget.source.favoriteStatus(widget.bookId);
      if (mounted) setState(() => _favorite = selected);
    } catch (_) {
      // The details and chapter list stay readable if favorites are unavailable.
    }
  }

  Future<void> _toggle() async {
    final selected = _favorite;
    if (_busy || selected == null) return;
    setState(() => _busy = true);
    try {
      await widget.source.setFavorite(widget.bookId, !selected);
      if (mounted) setState(() => _favorite = !selected);
    } catch (_) {
      if (mounted) showNovelFeedback(context, 'NovalPie 收藏操作失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _site() async {
    final uri = widget.source.sitePage(widget.bookId);
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) showNovelFeedback(context, '无法打开 NovalPie 官网');
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      BookSourceAction(
        icon: _favorite == true
            ? CupertinoIcons.bookmark_fill
            : CupertinoIcons.bookmark,
        label: _favorite == true ? '取消官网收藏' : '官网收藏',
        onPressed: _busy || _favorite == null ? null : _toggle,
      ),
      BookSourceAction(
        key: const ValueKey('novalpie-download-epub'),
        icon: CupertinoIcons.arrow_down_to_line,
        label: '下载 EPUB',
        onPressed: widget.source.canExport(widget.bookId)
            ? widget.onDownload
            : null,
      ),
      BookSourceAction(
        icon: CupertinoIcons.globe,
        label: '查看官网',
        onPressed: _site,
      ),
      if (widget.onReviews != null)
        BookSourceAction(
          key: const ValueKey('novalpie-reviews'),
          icon: CupertinoIcons.text_bubble,
          label: '评论',
          onPressed: widget.onReviews,
        ),
    ],
  );
}
