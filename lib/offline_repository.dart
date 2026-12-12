import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'auto_novel_repository.dart';
import 'catalog.dart';
import 'book_search.dart';
import 'offline_cache.dart';
import 'local_books.dart';
import 'network_status.dart';
import 'novalpie_repository.dart';
import 'legacy_transport.dart';
import 'reader_content.dart'
    show ReaderContent, readerHasMissingIllustrations, readerIllustrationUrl;
import 'reader_rich_content.dart';
import 'ui_notifiers.dart';
import 'tag_catalogue.dart';

enum DownloadPhase {
  queued,
  preparing,
  downloading,
  paused,
  completed,
  cancelled,
  failed,
}

class ChapterDownload {
  ChapterDownload(this.novel, this.chapterIds, this.epoch);
  Novel novel;
  final Set<int>? chapterIds;
  final CacheEpoch epoch;
  DownloadPhase phase = DownloadPhase.queued;
  final _completedChapters = <int>{};
  int get completed => _completedChapters.length;
  int total = 0;
  int illustrations = 0;
  bool cachingIllustrations = false;
  String? failedChapter;
  Object? error;
  double? get progress => total > 0 ? completed / total : null;

  bool get active => switch (phase) {
    DownloadPhase.queued ||
    DownloadPhase.preparing ||
    DownloadPhase.downloading ||
    DownloadPhase.paused => true,
    _ => false,
  };
  String get label => switch (phase) {
    DownloadPhase.queued => '等待缓存',
    DownloadPhase.preparing => '正在获取目录',
    DownloadPhase.paused => '等待恢复缓存',
    DownloadPhase.downloading =>
      cachingIllustrations
          ? '已缓存 $completed / $total 章 · 正在缓存插图'
          : '已缓存 $completed / $total 章',
    DownloadPhase.completed =>
      '缓存完成 · $completed 章${illustrations > 0 ? ' · $illustrations 张插图' : ''}',
    DownloadPhase.cancelled => '已取消 · 保留已缓存章节',
    DownloadPhase.failed =>
      failedChapter == null
          ? '获取目录失败，可重试'
          : cachingIllustrations
          ? '「$failedChapter」插图未缓存完成，可继续缓存'
          : '「$failedChapter」缓存失败，可重试',
  };

  Map<String, Object?> toSnapshot() => {
    'novel': novel.toSnapshot(),
    'chapters': chapterIds?.toList(),
    'completed': _completedChapters.toList(),
    'phase': phase.name,
    'total': total,
    'illustrations': illustrations,
    'chapter': failedChapter,
    if (error case final FormatException failure)
      'error': failure.message.toString(),
  };

  static ChapterDownload? restore(
    Map<String, dynamic> data,
    OfflineCacheStore cache,
  ) {
    final snapshot = data['novel'];
    if (snapshot is! Map<String, dynamic>) return null;
    try {
      final novel = Novel.fromSnapshot(snapshot);
      if (isLocalBook(novel.id)) return null;
      final selected = data['chapters'];
      final job = ChapterDownload(
        novel,
        selected is List
            ? selected.whereType<int>().where((id) => id > 0).toSet()
            : null,
        cache.epochFor(novel.id),
      );
      job.phase = switch (data['phase']) {
        'completed' => DownloadPhase.completed,
        'cancelled' => DownloadPhase.cancelled,
        'failed' => DownloadPhase.failed,
        _ => DownloadPhase.paused,
      };
      if (data['completed'] case final List ids) {
        job._completedChapters.addAll(ids.whereType<int>());
      }
      if (data['total'] case final int total when total >= job.completed) {
        job.total = total;
      }
      if (data['illustrations'] case final int count) job.illustrations = count;
      if (data['chapter'] case final String chapter) {
        job.failedChapter = chapter;
      }
      if (data['error'] case final String message) {
        job.error = FormatException(message);
      }
      return job;
    } on FormatException {
      return null;
    }
  }
}

class _ChapterRequest {
  _ChapterRequest(this.key);
  final (int, int, CacheEpoch) key;
  int readers = 0;
  Future<String>? response;
}

/// Adds persistent offline reading without changing the remote request contract.
/// Download notifications are independent of appearance/reader state updates.
class OfflineNovelRepository extends FrameChangeNotifier
    implements NovelRepository, ProgressiveTagCatalogue {
  OfflineNovelRepository({
    required this.remote,
    required this.cache,
    this.local,
    this.network,
    this.backgroundCaching = false,
    Future<Uint8List> Function(String url)? illustrationRequest,
  }) : _illustrationRequest =
           illustrationRequest ??
           ((url) =>
               LegacyTransport.illustration(url, cacheForViewing: false)) {
    cache.addListener(_cacheChanged);
    local?.addListener(_cacheChanged);
    network?.addListener(_resumePausedJobs);
    if (backgroundCaching) {
      _background.setMethodCallHandler((call) async {
        if (call.method == 'expired') _pauseUntilForeground();
      });
    }
  }

  final NovelRepository remote;
  final OfflineCacheStore cache;
  final LocalBookStore? local;
  final NetworkStatus? network;
  final bool backgroundCaching;
  final Future<Uint8List> Function(String url) _illustrationRequest;
  bool get offline => network?.offline ?? false;
  bool availableOffline(int id) =>
      local?.book(id) != null || (cache.book(id)?.cachedCount ?? 0) > 0;
  final Map<int, Novel> _known = {};
  final Set<int> _offlineDirectories = {};
  final Map<(int, int, CacheEpoch), _ChapterRequest> _requests = {};
  final Set<(int, int, CacheEpoch)> _illustrationRepairs = {};
  final Map<int, ChapterDownload> _jobs = {};
  final Queue<ChapterDownload> _queue = Queue();
  final Map<int, FrameChangeNotifier> _bookChanges = {};
  final Map<int, Listenable> _bookObservers = {};
  bool _draining = false;
  bool _disposed = false;
  bool _foreground = true;
  bool _suspended = false;
  bool _resumeEnabled = true;
  ChapterDownload? _runningJob;
  Future<void>? _restoredJobs;
  static const _background = MethodChannel(
    'org.mewx.wenku8/offline_cache_tasks',
  );
  ({bool active, bool foreground, int count, int completed, int total})?
  _backgroundStatus;
  Object? cacheError;

  ChapterDownload? jobFor(int id) => _jobs[id];
  List<ChapterDownload> get jobs => List.unmodifiable(_jobs.values);

  Future<void> restoreCacheTasks({
    bool resume = true,
  }) => _restoredJobs ??= () async {
    _resumeEnabled = resume;
    try {
      final records = await cache.readDownloadTasks();
      if (_disposed) return;
      for (final record in records) {
        final job = ChapterDownload.restore(record, cache);
        if (job != null) _jobs.putIfAbsent(job.novel.id, () => job);
      }
      _changed();
      if (resume) _resumePausedJobs();
    } on Exception {
      // A task history file is independent of the cached books and their data.
    }
  }();

  void resumeRestoredCacheTasks() {
    _resumeEnabled = true;
    _resumePausedJobs();
  }

  void cacheLifecycleChanged(bool foreground) {
    _foreground = foreground;
    if (foreground) {
      _suspended = false;
      _resumePausedJobs();
    }
    _syncBackground();
  }

  void _pauseUntilForeground() {
    if (_foreground || _disposed) return;
    _suspended = true;
    final running = _runningJob;
    if (running != null && running.active) {
      running.phase = DownloadPhase.paused;
      _jobChanged(running.novel.id);
    } else {
      _syncBackground();
    }
  }

  void _resumePausedJobs() {
    if (_disposed || !_foreground || !_resumeEnabled || offline) return;
    for (final job in _jobs.values) {
      if (job.phase != DownloadPhase.paused || identical(job, _runningJob)) {
        continue;
      }
      job.phase = DownloadPhase.queued;
      _queue.add(job);
      _jobChanged(job.novel.id);
    }
    if (!_draining && _queue.isNotEmpty) unawaited(_drain());
  }

  void _jobChanged([int? id]) {
    if (_disposed) return;
    _changed(id);
    _syncBackground();
    final current = _jobs.values.where(
      (job) => cache.isCurrent(job.novel.id, job.epoch),
    );
    final recent = current
        .where((job) => !job.active)
        .toList()
        .reversed
        .take(60)
        .toSet();
    final records = current
        .where((job) => job.active || recent.contains(job))
        .map((job) => job.toSnapshot())
        .toList();
    unawaited(cache.saveDownloadTasks(records).catchError((Object _) {}));
  }

  void _syncBackground() {
    if (!backgroundCaching) return;
    final transfers = _suspended || _disposed
        ? const <ChapterDownload>[]
        : _jobs.values
              .where((job) => job.active && job.phase != DownloadPhase.paused)
              .toList();
    final job = transfers.contains(_runningJob)
        ? _runningJob
        : transfers.firstOrNull;
    final status = (
      active: job != null,
      foreground: _foreground,
      count: transfers.length,
      completed: job?.completed ?? 0,
      total: job?.total ?? 0,
    );
    if (_backgroundStatus == status) return;
    _backgroundStatus = status;
    unawaited(
      _background
          .invokeMethod<void>('update', {
            'active': status.active,
            'foreground': status.foreground,
            'count': status.count,
            'completed': status.completed,
            'total': status.total,
          })
          .catchError((Object _) {}),
    );
  }

  bool isDirectoryOffline(int id) => _offlineDirectories.contains(id);
  Listenable bookChanges(int id) => _bookObservers.putIfAbsent(
    id,
    () => Listenable.merge([
      _bookChanges.putIfAbsent(id, FrameChangeNotifier.new),
      cache.bookChanges(id),
    ]),
  );

  Future<void> loadCache() async {
    try {
      await cache.load();
      cacheError = null;
      _changed();
    } catch (error) {
      cacheError = error;
      _changed();
      rethrow;
    }
  }

  void _cacheChanged() {
    if (!_disposed) notifyListeners();
  }

  void _changed([int? id]) {
    if (_disposed) return;
    if (id == null) {
      for (final observer in _bookChanges.values) {
        observer.notifyListeners();
      }
    } else {
      _bookChanges[id]?.notifyListeners();
    }
    notifyListeners();
  }

  @override
  Future<List<Novel>> list() => remote.list();
  @override
  Future<List<Novel>> search(String query) => remote.search(query);
  @override
  Future<NovelPage> browse({
    NovelSort sort = NovelSort.lastUpdate,
    int page = 1,
    bool refresh = false,
  }) => remote.browse(sort: sort, page: page, refresh: refresh);
  @override
  Future<NovelPage> searchPage(
    String query, {
    int page = 1,
    bool refresh = false,
  }) => remote.searchPage(query, page: page, refresh: refresh);

  @override
  Future<NovelPage> searchFilteredPage(
    String query, {
    BookSearchField field = BookSearchField.all,
    int page = 1,
    bool refresh = false,
  }) async {
    if (!offline) {
      return remote.searchFilteredPage(
        query,
        field: field,
        page: page,
        refresh: refresh,
      );
    }
    await cache.load();
    final pattern = BookSearch(query, field: field);
    final books = <int, Novel>{
      for (final entry in cache.books)
        if (entry.cachedCount > 0) entry.novel.id: entry.novel,
      for (final book in local?.books ?? const <Novel>[]) book.id: book,
    };
    return NovelPage.fromItems(
      books.values
          .where(
            (book) => pattern.matches(
              title: book.title,
              author: book.author,
              tags: book.genre,
              summary: book.summary,
              id: '${book.id}',
            ),
          )
          .toList(),
      page,
    );
  }

  @override
  Future<NovelPage> tagPage(
    String tag, {
    int page = 1,
    bool refresh = false,
    bool Function()? current,
    void Function(TagSearchProgress)? onProgress,
  }) {
    if (!offline && remote is ProgressiveTagCatalogue) {
      return (remote as ProgressiveTagCatalogue).tagPage(
        tag,
        page: page,
        refresh: refresh,
        current: current,
        onProgress: onProgress,
      );
    }
    return searchFilteredPage(
      tag,
      field: BookSearchField.tags,
      page: page,
      refresh: refresh,
    );
  }

  @override
  Future<NovelPage> authorPage(
    String author, {
    int page = 1,
    bool refresh = false,
  }) async {
    if (!offline) {
      return remote.authorPage(author, page: page, refresh: refresh);
    }
    final books = <int, Novel>{
      for (final entry in cache.books)
        if (entry.cachedCount > 0) entry.novel.id: entry.novel,
      for (final book in local?.books ?? const <Novel>[]) book.id: book,
    };
    return NovelPage.fromItems(
      books.values
          .where((book) => sameNovelAuthor(book.author, author))
          .toList(),
      page,
    );
  }

  Future<Novel?> cachedBook(int id) async {
    if (isLocalBook(id)) return local?.book(id);
    final book = cache.book(id)?.novel ?? await cache.readBook(id);
    if (book != null) _known.putIfAbsent(id, () => book);
    return book;
  }

  /// Explicitly refresh old bodies that predate illustration support. A failed
  /// request keeps the previous offline body; no cache purge is necessary.
  Future<String> refreshChapterContent(int id, NovelChapter chapter) async {
    if (isLocalBook(id)) return _localContent(id, chapter);
    if (offline) throw const FormatException('当前无网络连接，请联网后刷新插图');
    final epoch = cache.epochFor(id);
    final request = _retainRequest(id, chapter.id, epoch);
    try {
      final previous = await cache.readChapter(id, chapter.id);
      final text = await _fetch(id, chapter, request, saved: previous);
      if (previous != null &&
          readerHasMissingIllustrations(previous) &&
          !_hasIllustration(text)) {
        throw const FormatException('暂未获取到本章插图地址，请稍后重试');
      }
      await _saveBody(id, chapter.id, text, epoch);
      return text;
    } finally {
      _releaseRequest(request);
    }
  }

  static bool _hasIllustration(String text) => text
      .split('\n\n')
      .any((paragraph) => readerIllustrationUrl(paragraph) != null);

  Future<void> _saveBody(int id, int cid, String text, CacheEpoch epoch) async {
    if (_disposed || !cache.isCurrent(id, epoch)) return;
    try {
      await cache.saveChapter(id, cid, text, epoch: epoch);
      cacheError = null;
    } catch (error) {
      cacheError = error;
      _changed(id);
    }
  }

  /// Called after the reader has displayed its cached paragraphs, so an offline
  /// image repair never holds readable text behind a network timeout.
  Future<String?> repairChapterIllustrations(
    int id,
    NovelChapter chapter,
  ) async {
    if (chapter.id <= 0 || offline) return null;
    final epoch = cache.epochFor(id);
    final request = _retainRequest(id, chapter.id, epoch);
    try {
      final saved = await cache.readChapter(id, chapter.id);
      if (saved == null || !readerHasMissingIllustrations(saved)) return null;
      if (!_illustrationRepairs.add(request.key) && request.response == null) {
        return null;
      }
      final repaired = await _fetch(id, chapter, request, saved: saved);
      if (!_hasIllustration(repaired)) return null;
      await _saveBody(id, chapter.id, repaired, epoch);
      return repaired;
    } catch (_) {
      // Continue reading the existing offline body. A user-initiated refresh
      // bypasses the attempted-repair set when connectivity returns.
      return null;
    } finally {
      _releaseRequest(request);
    }
  }

  @override
  Future<Novel?> find(int id) async {
    if (isLocalBook(id)) return local?.book(id);
    if (offline) return cachedBook(id);
    try {
      final book = await remote.find(id);
      if (book != null) {
        _known[id] = book;
        return book;
      }
    } catch (_) {
      final saved = await cachedBook(id);
      if (saved != null) return saved;
      rethrow;
    }
    return cachedBook(id);
  }

  @override
  Future<Novel> detail(Novel novel) async {
    if (isLocalBook(novel.id)) {
      if (local == null || !local!.contains(novel.id)) {
        throw const FormatException('本地原书不存在，请重新导入');
      }
      try {
        return await local!.ensureNavigation(novel.id);
      } catch (error) {
        // Failure to enrich an old TOC does not revoke access to its existing
        // readable chapters, especially when its original was moved/deleted.
        return local!.book(novel.id)!;
      }
    }
    if (offline) return await cachedBook(novel.id) ?? novel;
    try {
      final loaded = await remote.detail(novel);
      _known[novel.id] = loaded;
      return loaded;
    } catch (_) {
      final saved = await cachedBook(novel.id);
      if (saved != null) return saved;
      rethrow;
    }
  }

  @override
  Future<List<NovelChapter>> chapters(int id) async {
    if (isLocalBook(id)) {
      return local?.book(id)?.chapters ??
          (throw const FormatException('本地原书不存在，请重新导入'));
    }
    if (offline) {
      final saved = await cachedBook(id);
      if (saved == null || saved.chapters.isEmpty) {
        throw const FormatException('当前无网络连接，本书目录尚未缓存');
      }
      _offlineDirectories.add(id);
      return saved.chapters;
    }
    final epoch = cache.epochFor(id);
    try {
      final chapters = await remote.chapters(id);
      _offlineDirectories.remove(id);
      final meta = _known[id];
      if (meta != null) {
        final full = meta.withChapters(chapters);
        _known[id] = full;
        await _remember(full, epoch);
      }
      return chapters;
    } catch (_) {
      final saved = await cachedBook(id);
      if (saved != null && saved.chapters.isNotEmpty) {
        _offlineDirectories.add(id);
        return saved.chapters;
      }
      rethrow;
    }
  }

  Future<void> rememberDirectory(Novel novel) async {
    if (isLocalBook(novel.id)) return;
    _known[novel.id] = novel;
    final saved = cache.book(novel.id)?.novel;
    if (saved != null &&
        saved.title == novel.title &&
        saved.author == novel.author &&
        saved.summary == novel.summary &&
        saved.genre == novel.genre &&
        saved.coverUrl == novel.coverUrl &&
        saved.isComplete == novel.isComplete &&
        saved.lastUpdate == novel.lastUpdate &&
        _sameDirectory(saved.chapters, novel.chapters)) {
      return;
    }
    await _remember(novel, cache.epochFor(novel.id));
  }

  static bool _sameDirectory(List<NovelChapter> a, List<NovelChapter> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index].id != b[index].id ||
          a[index].title != b[index].title ||
          a[index].volumeId != b[index].volumeId ||
          a[index].volumeTitle != b[index].volumeTitle) {
        return false;
      }
    }
    return true;
  }

  Future<void> _remember(Novel novel, CacheEpoch epoch) async {
    if (novel.chapters.isEmpty || novel.chapters.any((c) => c.id <= 0)) return;
    try {
      await cache.saveBook(novel, epoch: epoch);
      cacheError = null;
    } catch (error) {
      // A disk failure must not turn a successful online read into an error.
      cacheError = error;
      _changed(novel.id);
    }
  }

  _ChapterRequest _retainRequest(int id, int cid, CacheEpoch epoch) {
    final key = (id, cid, epoch);
    final request = _requests.putIfAbsent(key, () => _ChapterRequest(key));
    request.readers++;
    return request;
  }

  void _releaseRequest(_ChapterRequest request) {
    request.readers--;
    if (request.readers == 0 && identical(_requests[request.key], request)) {
      _requests.remove(request.key);
    }
  }

  static String? _chapterRevision(int id) {
    if (AutoNovelRepository.isBookId(id)) {
      return AutoNovelRepository.chapterRevision;
    }
    if (NovalPieRepository.isBookId(id)) {
      return NovalPieRepository.chapterRevision;
    }
    return null;
  }

  static Future<String?> _upgradeChapter(int id, String? cached) async =>
      cached != null && AutoNovelRepository.isBookId(id)
      ? AutoNovelRepository.upgradeCachedChapter(cached)
      : cached;

  static bool _needsChapterRefresh(String text, String? revision) =>
      revision != null &&
      (!text.contains(ReaderRichBody.prefix) ||
          ReaderRichBody.decode(text).revision != revision);

  Future<String> _fetch(
    int id,
    NovelChapter chapter,
    _ChapterRequest request, {
    String? saved,
  }) => request.response ??= () async {
    if (offline) throw const FormatException('当前无网络连接，这一章尚未缓存');
    final text = await remote.chapterContent(id, chapter);
    if (text.trim().isEmpty) throw const FormatException('章节正文为空');
    if (saved != null && _chapterRevision(id) != null) {
      return ReaderRichBody.preserveCachedPositions(saved, text);
    }
    return text;
  }();

  @override
  Future<String> chapterContent(int novelId, NovelChapter chapter) async {
    if (isLocalBook(novelId)) return _localContent(novelId, chapter);
    // Inline/demo chapters have no remote stable ID and stay source-owned.
    if (chapter.id <= 0) return remote.chapterContent(novelId, chapter);
    final epoch = cache.epochFor(novelId);
    // Retain before the asynchronous disk lookup, through its eventual commit.
    // A concurrent cache miss must not re-fetch a just-completed response.
    final request = _retainRequest(novelId, chapter.id, epoch);
    try {
      final cached = await cache.readChapter(novelId, chapter.id);
      final saved = await _upgradeChapter(novelId, cached);
      if (saved != null && saved != cached) {
        await _saveBody(novelId, chapter.id, saved, epoch);
      }
      if (saved != null &&
          (offline ||
              !_needsChapterRefresh(saved, _chapterRevision(novelId)))) {
        return saved;
      }
      try {
        final text = await _fetch(novelId, chapter, request, saved: saved);
        if (saved != null && readerHasMissingIllustrations(text)) return saved;
        await _saveBody(novelId, chapter.id, text, epoch);
        return text;
      } catch (_) {
        if (saved != null) return saved;
        rethrow;
      }
    } finally {
      _releaseRequest(request);
    }
  }

  void download(Novel novel, {Set<int>? chapterIds}) {
    if (isLocalBook(novel.id)) return;
    if (_disposed || jobFor(novel.id)?.active == true) return;
    final job = ChapterDownload(
      novel,
      chapterIds == null ? null : Set.unmodifiable(chapterIds),
      cache.epochFor(novel.id),
    );
    if (offline || _suspended) job.phase = DownloadPhase.paused;
    _jobs.remove(novel.id);
    _jobs[novel.id] = job;
    if (job.phase == DownloadPhase.queued) _queue.add(job);
    _jobChanged(novel.id);
    if (!_draining && _queue.isNotEmpty) unawaited(_drain());
  }

  void cancel(int id) {
    final job = _jobs[id];
    if (job?.active != true) return;
    job!.phase = DownloadPhase.cancelled;
    _queue.remove(job);
    _jobChanged(id);
  }

  void retry(int id) {
    final previous = _jobs[id];
    if (previous == null || previous.active) return;
    download(previous.novel, chapterIds: previous.chapterIds);
  }

  bool _current(ChapterDownload job) {
    if (_disposed ||
        !job.active ||
        job.phase == DownloadPhase.paused ||
        !identical(_jobs[job.novel.id], job)) {
      return false;
    }
    if (!cache.isCurrent(job.novel.id, job.epoch)) {
      job.phase = DownloadPhase.cancelled;
      _jobChanged(job.novel.id);
      return false;
    }
    return true;
  }

  Future<void> _drain() async {
    _draining = true;
    try {
      while (_queue.isNotEmpty && !_disposed && !_suspended) {
        final job = _queue.removeFirst();
        if (!_current(job)) continue;
        _runningJob = job;
        try {
          await _run(job);
        } finally {
          _runningJob = null;
        }
      }
    } finally {
      _draining = false;
      _resumePausedJobs();
    }
  }

  Future<void> _run(ChapterDownload job) async {
    try {
      job.phase = DownloadPhase.preparing;
      _jobChanged(job.novel.id);
      if (offline) throw const FormatException('当前无网络连接，联网后可继续缓存');
      // Refresh through the same legacy calls before an explicit book download.
      final meta = await remote.detail(job.novel);
      if (!_current(job)) return;
      final chapters = await remote.chapters(meta.id);
      if (!_current(job)) return;
      final full = meta.withChapters(chapters);
      if (chapters.isEmpty) throw const FormatException('目录为空');
      final stored = await cache.saveBook(full, epoch: job.epoch);
      if (!_current(job)) return;
      if (!stored) throw StateError('目录缓存未完成');
      _known[meta.id] = full;
      job.novel = full;
      final selected = chapters
          .where((c) => job.chapterIds?.contains(c.id) ?? true)
          .toList();
      if (selected.isEmpty) throw const FormatException('选择的章节已不在目录中');
      final cached = cache.book(meta.id)?.chapterBytes ?? const <int, int>{};
      job._completedChapters.retainAll(selected.map((chapter) => chapter.id));
      job._completedChapters.removeWhere((id) => !cached.containsKey(id));
      job.total = selected.length;
      job.phase = DownloadPhase.downloading;
      _jobChanged(job.novel.id);
      final cachedIllustrations = <String>{};
      final revision = _chapterRevision(meta.id);
      for (final chapter in selected) {
        if (!_current(job)) return;
        if (job._completedChapters.contains(chapter.id)) continue;
        job.failedChapter = chapter.title;
        job.cachingIllustrations = false;
        _changed(job.novel.id);
        final request = _retainRequest(meta.id, chapter.id, job.epoch);
        try {
          final cached = await cache.readChapter(meta.id, chapter.id);
          final saved = await _upgradeChapter(meta.id, cached);
          if (!_current(job)) return;
          var text = saved;
          if (text == null ||
              readerHasMissingIllustrations(text) ||
              _needsChapterRefresh(text, revision)) {
            text = await _fetch(meta.id, chapter, request, saved: saved);
            if (saved != null && readerHasMissingIllustrations(text)) {
              job.cachingIllustrations = true;
              throw const FormatException('本章插图地址暂未完整返回，原有正文已保留，请稍后继续缓存');
            }
          }
          if (text != cached) {
            // Cancelling stops further calls and suppresses a late body commit.
            if (!_current(job)) return;
            final stored = await cache.saveChapter(
              meta.id,
              chapter.id,
              text,
              epoch: job.epoch,
            );
            if (!_current(job)) return;
            if (!stored) throw StateError('章节已不在本地目录中');
          }
          if (readerHasMissingIllustrations(text)) {
            job.cachingIllustrations = true;
            throw const FormatException('本章插图地址暂未完整返回，正文已保留，请稍后继续缓存');
          }
          final images = text.contains('<!--image-->')
              ? (await ReaderContent.parse(text)).illustrations.toSet()
              : const <String>{};
          for (final url in images) {
            if (!_current(job)) return;
            if (url.startsWith('wenku-local:') ||
                cachedIllustrations.contains(url)) {
              continue;
            }
            job.cachingIllustrations = true;
            _changed(job.novel.id);
            if (!await cache.hasIllustration(meta.id, url)) {
              if (!_current(job)) return;
              final retained = await cache.readIllustration(url);
              if (!_current(job)) return;
              if (retained == null && offline) {
                throw const FormatException('当前无网络连接，联网后可继续缓存插图');
              }
              final bytes = retained ?? await _illustrationRequest(url);
              if (!_current(job)) return;
              final stored = await cache.saveIllustration(
                meta.id,
                url,
                bytes,
                epoch: job.epoch,
              );
              if (!_current(job)) return;
              if (!stored) throw StateError('书籍缓存已移除');
            }
            cachedIllustrations.add(url);
            job.illustrations++;
          }
          if (!_current(job)) return;
          job.cachingIllustrations = false;
          job._completedChapters.add(chapter.id);
          _jobChanged(job.novel.id);
        } finally {
          _releaseRequest(request);
        }
      }
      job.failedChapter = null;
      job.phase = DownloadPhase.completed;
      cacheError = null;
      _jobChanged(job.novel.id);
    } catch (error) {
      if (!_current(job)) return;

      // Retry skips committed bodies and images, but still examines cached
      // bodies so older text-only downloads can fill their missing media.
      job.error = error;
      job.phase = offline || !_foreground
          ? DownloadPhase.paused
          : DownloadPhase.failed;
      _jobChanged(job.novel.id);
    }
  }

  Future<void> removeCachedBook(int id) async {
    final previousJob = _jobs[id];
    cancel(id);
    await cache.removeBook(id);
    // A newer download may already own the new cache generation. Deletion
    // completion must not remove that later user action's progress entry.
    if (identical(_jobs[id], previousJob)) _jobs.remove(id);
    _offlineDirectories.remove(id);
    _illustrationRepairs.removeWhere((key) => key.$1 == id);
    cacheError = null;
    _jobChanged(id);
  }

  Future<void> clearCache() async {
    for (final job in _jobs.values) {
      if (job.active) job.phase = DownloadPhase.cancelled;
    }
    _queue.clear();
    _jobChanged();
    await cache.clear();
    _jobs.removeWhere((_, job) => !cache.isCurrent(job.novel.id, job.epoch));
    _offlineDirectories.clear();
    _illustrationRepairs.clear();
    cacheError = null;
    _jobChanged();
  }

  @override
  void dispose() {
    _disposed = true;
    _syncBackground();
    if (backgroundCaching) _background.setMethodCallHandler(null);
    network?.removeListener(_resumePausedJobs);
    for (final job in _jobs.values) {
      if (job.active) job.phase = DownloadPhase.cancelled;
    }
    cache.removeListener(_cacheChanged);
    local?.removeListener(_cacheChanged);
    for (final observer in _bookChanges.values) {
      observer.dispose();
    }
    super.dispose();
  }

  Future<String> _localContent(int id, NovelChapter chapter) async {
    if (local == null) throw const FormatException('本地书库未就绪');
    return local!.chapterContent(id, chapter);
  }
}
