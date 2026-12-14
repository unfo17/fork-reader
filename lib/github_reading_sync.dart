import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'auto_novel_repository.dart';
import 'catalog.dart';
import 'github_sync_store.dart';
import 'github_cover_sync.dart';
import 'lan_reading_sync.dart';
import 'library_state.dart';
import 'local_books.dart';
import 'reading_activity.dart';
import 'reading_moments.dart';

/// Local membership, website favorites and reading position are independent.
/// Website state is a display hint only; synchronization never writes to a site.
class GithubReadingSync extends ChangeNotifier {
  GithubReadingSync(this.lan, this.online);
  static final instances = Expando<GithubReadingSync>();
  static const _vault = MethodChannel('org.mewx.wenku8/github_sync');
  final LanReadingSync lan;
  final AutoNovelRepository online;
  LibraryState get state => lan.state;
  LocalBookStore get local => lan.books!;
  String? login, message;
  GithubSetupRequired? setupRequired;
  bool busy = false, automatic = false, closed = false;
  int last = 0;
  Timer? _pending, _deadline;
  bool _background = false;

  void _cancelPending() {
    _pending?.cancel();
    _pending = null;
    _deadline?.cancel();
    _deadline = null;
  }

  void _flush() {
    _cancelPending();
    if (automatic && !closed) unawaited(sync());
  }

  void background() {
    _background = true;
    // Let the reader persist its final position in this lifecycle pass.
    if (_pending != null) _changed();
  }

  bool _changedDuringSync = false;
  void _changed() {
    if (!automatic || closed || Zone.current[this] == true) return;
    if (busy) {
      _changedDuringSync = true;
      return;
    }
    _pending?.cancel();
    _pending = Timer(
      _background ? Duration.zero : const Duration(seconds: 10),
      _flush,
    );
    // Continuous progress writes must not postpone an actual edit forever.
    _deadline ??= Timer(const Duration(seconds: 90), _flush);
  }

  List<Listenable> get _changes => [
    state,
    state.historyChanges,
    state.readingActivity,
    state.readingMoments,
    state.bookmarkChanges,
    state.organization,
    local,
  ];
  GithubCoverSync? _covers;
  Map? _credentials;
  bool get longLived => _credentials?['longLived'] == true;
  String get _scope => 'githubReading.v3.${_credentials!['uid']}';
  void _update() {
    if (!closed) notifyListeners();
  }

  Future<void> initialize() async {
    instances[state] = this;
    try {
      final raw = await _vault.invokeMethod<String>('read');
      if (raw != null && !closed) {
        final saved = jsonDecode(raw) as Map;
        try {
          GithubSession.fromVault(saved);
          // Require an explicit login before uploading readable data for
          // anyone who previously enabled password-encrypted sync.
          if (saved.containsKey('key')) {
            throw const FormatException('同步已取消额外加密，请重新登录 GitHub 启用新版同步');
          }
          _credentials = saved;
        } on FormatException catch (error) {
          await _vault.invokeMethod<void>('write', null);
          message = error.message;
        }
        if (_credentials != null) _restore();
      }
    } catch (_) {
      message = '无法恢复 GitHub 连接，请重新授权';
    }
    if (closed) return;
    for (final source in _changes) {
      source.addListener(_changed);
    }
    local.addListener(_matchImports);
    _matchImports();
    _update();
    autoSync();
  }

  void _restore() {
    login = _credentials!['login'];
    _covers = GithubCoverSync(_credentials!['uid'], local);
    automatic = lan.preferences.getBool('$_scope.auto') ?? true;
    last = lan.preferences.getInt('$_scope.last') ?? 0;
    final cached =
        jsonDecode(lan.preferences.getString('$_scope.books') ?? '{}') as Map;
    final history =
        jsonDecode(lan.preferences.getString('$_scope.history') ?? '{}') as Map;
    state.publishCloudBooks(
      {for (final e in cached.entries) int.parse(e.key): e.value},
      history: {
        for (final e in history.entries) int.parse(e.key): e.value as Map,
      },
    );
    unawaited(_covers!.display(state.cloudCoverRecords));
  }

  Future<void> setAutomatic(bool value) async {
    await lan.preferences.setBool('$_scope.auto', value);
    automatic = value;
    if (!value) _cancelPending();
    _update();
    if (value) unawaited(sync());
  }

  Future<void> disconnect() async {
    if (busy) return;
    busy = true;
    _update();
    try {
      await _vault.invokeMethod<void>('write', null);
      _cancelPending();
      login = null;
      automatic = false;
      _covers?.close();
      _covers = null;
      _credentials = null;
      message = null;
      last = 0;
      state.publishCloudBooks({});
    } catch (_) {
      message = '无法清除本机授权，请重试';
    } finally {
      busy = false;
      _update();
    }
  }

  Future<void> connect(GithubSession session, {bool Function()? active}) async {
    if (busy || login != null) return;
    busy = true;
    setupRequired = null;
    message = '正在检查或创建 Reading-Sync 私有仓库';
    Map? verified;
    _update();
    try {
      final store = GithubSyncStore(session.token);
      final user = await store.verify(
        createWhileActive: () => !closed && (active?.call() ?? true),
      );
      verified = user;
      if (closed || active?.call() == false) {
        message = null;
        return;
      }
      final credentials = {
        ...session.toVault(),
        'uid': user['id'],
        'login': user['login'],
      };
      await _vault.invokeMethod<void>('write', jsonEncode(credentials));
      _credentials = credentials;
      _restore();
    } on GithubSetupRequired catch (e) {
      setupRequired = e;
      message = e.message;
    } catch (e) {
      message = _error(e);
    } finally {
      busy = false;
      _update();
    }
    if (login != null) await _sync(verified: verified);
  }

  bool _temporary(Object e) =>
      e is SocketException ||
      e is TimeoutException ||
      e is HttpException ||
      e is HandshakeException;

  String _error(Object e) =>
      e is FormatException ? e.message : '同步未完成，请检查网络和 GitHub 授权后重试';
  void autoSync() {
    _background = false;
    if (!closed &&
        automatic &&
        DateTime.now().millisecondsSinceEpoch - last > 30000)
      unawaited(sync());
  }

  Future<void> sync() => _sync();

  Future<void> _sync({Map? verified}) async {
    final credentials = _credentials;
    if (credentials == null || busy || closed) return;
    _cancelPending();
    busy = true;
    _changedDuringSync = false;
    message = '正在合并书架和阅读记录';
    _update();
    try {
      final previous = GithubSession.fromVault(credentials);
      final session = await previous.renewIfNeeded();
      if (!identical(previous, session)) {
        // GitHub rotates both tokens. Persist the new pair before reading books.
        final updated = {
          'uid': credentials['uid'],
          'login': credentials['login'],
          ...session.toVault(),
        };
        _credentials = updated;
        await _vault.invokeMethod<void>('write', jsonEncode(updated));
      }
      if (closed) return;
      final store = GithubSyncStore(session.token);
      // A lost PUT response can mean the commit already landed. Always
      // re-read its SHA and merge again rather than replaying the old PUT.
      for (int attempt = 0; attempt < 3; attempt++) {
        try {
          final user = attempt == 0 && verified != null
              ? verified
              : await store.verify();
          if (user['id'] != credentials['uid'])
            throw const FormatException('GitHub 账号已变化，请重新连接');
          final remote = await store.read(user['login']);
          if (closed) return;
          // Imported changes notify the same listeners as real edits. Only
          // suppress this merge's notifications, never concurrent UI writes.
          final data = await runZoned(
            () => merge(remote.data, commit: false),
            zoneValues: {this: true},
          );
          if (closed) return;
          var coversReady = false;
          try {
            coversReady = await _covers!.exchange(store, user['login'], {
              ...data['books'] as Map,
              for (final e in (data['history'] as Map).entries)
                if (e.value['meta'] != null && e.value['hidden'] != true)
                  e.key: e.value,
            });
          } catch (_) {
            // A missing cover or failed pack must never block progress sync.
          }
          if (closed) return;
          if (jsonEncode(remote.data) != jsonEncode(data))
            await store.write(user['login'], remote.sha, data);
          if (coversReady) _covers!.committed();
          await runZoned(
            () => _publish(_scope, data['books'], data['history']),
            zoneValues: {this: true},
          );
          last = DateTime.now().millisecondsSinceEpoch;
          await lan.preferences.setInt('$_scope.last', last);
          await _covers!.display(state.cloudCoverRecords);
          message =
              '已同步书架 ${state.cloudBooks.length} 本、历史 ${state.readingHistoryIds.length} 条${coversReady ? '' : '，部分封面待重试'}';
          break;
        } catch (e) {
          if (closed) return;
          final conflict = e is SyncConflict;
          if (!conflict && !_temporary(e)) rethrow;
          if (attempt == 2) {
            throw FormatException(
              conflict ? '其他设备仍在更新，已保留本机记录，请稍后重试' : '网络连接中断，已保留本机记录，请联网后重试',
            );
          }
          message = conflict
              ? '其他设备已更新，正在重新合并'
              : '网络暂时不可用，正在重试（${attempt + 1}/2）';
          _update();
          await Future<void>.delayed(
            Duration(milliseconds: (conflict ? 350 : 900) << attempt),
          );
          if (closed) return;
        }
      }
    } catch (e) {
      message = _error(e);
    } finally {
      busy = false;
      _update();
      if (_changedDuringSync) _changed();
    }
  }

  static String _normalized(String text) =>
      text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
  static String _fingerprint(String text) =>
      hash.sha256.convert(utf8.encode(text)).toString();
  static String _directory(Novel book) => _fingerprint(
    jsonEncode([
      for (final chapter in book.chapters) _normalized(chapter.title),
    ]),
  );

  // Different WKs never share offsets, locators, annotations or identities.
  // A unique chapter can be offered explicitly even if its number changed.
  static ({Novel book, int chapter})? suggestEdition(
    Novel original,
    Map record,
    Iterable<Novel> candidates,
  ) {
    final position = record['position'];
    if (position is! Map ||
        position['chapter'] is! int ||
        _normalized(original.title).isEmpty)
      return null;
    ({Novel book, int chapter})? result;
    for (final book in candidates) {
      if (book.id == original.id ||
          book.chapters.isEmpty ||
          _normalized(book.title) != _normalized(original.title) ||
          _normalized(book.author) != _normalized(original.author))
        continue;
      int index = position['chapter'];
      if (record['tocDigest'] != _directory(book)) {
        if (record['chapterDigest'] == null) continue;
        final matches = book.chapters.indexed.where(
          (entry) =>
              _fingerprint(_normalized(entry.$2.title)) ==
              record['chapterDigest'],
        );
        final found = matches.take(2).toList();
        if (found.length != 1) continue;
        index = found.single.$1;
      }
      if (index < 0 || index >= book.chapters.length) continue;
      if (result != null) return null;
      result = (book: book, chapter: index);
    }
    return result;
  }

  void _matchImports() {
    if (state.cloudBooks.isEmpty) return;
    for (final book in local.books) {
      final record = state.cloudBooks[book.id];
      if (record != null && record['digest'] == local.originalDigest(book.id))
        unawaited(
          _position(book, record).catchError((Object _) {
            message = '书籍已匹配，阅读位置待下次同步';
            _update();
          }),
        );
    }
  }

  Future<void> _position(Novel book, Map record) async {
    final pos = record['position'];
    if (pos is! Map) return;
    final position = ReadingPosition.fromJson(Map<String, dynamic>.from(pos));
    if (position.updatedAt <= (state.positionFor(book.id)?.updatedAt ?? 0) ||
        position.updatedAt > DateTime.now().millisecondsSinceEpoch + 300000)
      return;
    if (isLocalBook(book.id) &&
        record['identity'] != local.readingIdentity(book.id))
      return;
    final count = await state.mergeLanPositions({
      book: position,
    }, allowPending: true);
    if (count > 0 && isLocalBook(book.id) && record['locator'] is Map) {
      await lan.preferences.setString(
        'readium.locator.v1.${book.id}',
        jsonEncode(record['locator']),
      );
    }
  }

  static Map metadata(Novel book) {
    final data = book.toSnapshot()..remove('navigation');
    final cover = Uri.tryParse(book.coverUrl ?? '');
    if (isLocalBook(book.id) ||
        cover == null ||
        cover.scheme != 'https' ||
        cover.hasQuery ||
        cover.userInfo.isNotEmpty)
      data.remove('coverUrl');
    return data;
  }

  // The history index is independent of membership. Only detached entries
  // need their own metadata and position. A shelf deletion stays a deletion.
  Future<Map> _mergeHistory(Map previous, Map books) async {
    final result = Map<String, dynamic>.from(previous);
    final now = DateTime.now().millisecondsSinceEpoch;
    final recorded = state.recordedReadingIds;
    final ids = {
      ...recorded,
      ...result.keys.map(int.parse),
      for (final e in books.entries)
        if (e.value['position'] != null) int.parse(e.key),
    };
    for (final id in ids) {
      final key = '$id';
      final item = <String, dynamic>{...?result[key] as Map?};
      final member = books[key]?['meta'] != null ? books[key] as Map : null;
      final localBook = isLocalBook(id);
      final novel = local.book(id) ?? state.cachedNovel(id);
      final position = state.positionFor(id);
      if (member == null) {
        if (novel != null) item['meta'] ??= metadata(novel);
        final prior = state.cloudRecord(id);
        if (prior != null &&
            item['coverHash'] == null &&
            prior['coverHash'] != null) {
          item['coverHash'] = prior['coverHash'];
          item['coverPack'] = prior['coverPack'];
        }
        if (!localBook) {
          item['ref'] ??=
              online.syncReference(id) ?? state.cloudRecord(id)?['ref'];
          if (item['ref'] != null)
            await online.restoreReference(id, item['ref']);
          if (position != null &&
              position.updatedAt > (item['position']?['updatedAt'] ?? 0)) {
            item['position'] = position.toJson();
          }
        }
        if (novel == null && item['meta'] != null) {
          final restored = Novel.fromSnapshot(
            Map<String, dynamic>.from(item['meta']),
          );
          if (restored.id != id) throw const FormatException('历史图书编号不匹配');
          await state.rememberNovel(restored);
        }
        final book = novel ?? state.cachedNovel(id);
        if (!localBook && book != null) await _position(book, item);
      } else {
        for (final field in [
          'meta',
          'ref',
          'position',
          'coverHash',
          'coverPack',
        ]) {
          item.remove(field);
        }
      }
      final pos = member?['position'] ?? item['position'];
      final at = pos?['updatedAt'] ?? position?.updatedAt ?? 0;
      if (at is! int || at < 0 || at > now + 300000) continue;
      if (at >= (item['at'] ?? 0)) {
        item['at'] = at;
        item['chapter'] =
            pos?['chapter'] ??
            position?.chapter ??
            item['chapter'] ??
            state.chapterFor(id);
      }
      final visibility = state.historyChangedAt(id);
      final hidden = state.historyHidden(id);
      // Migrate local hides made before visibility changes were timestamped.
      final changed = hidden && visibility == 0 && item['changed'] == null
          ? now
          : visibility;
      if (changed > (item['changed'] ?? -1) ||
          (hidden && changed == item['changed'])) {
        item['changed'] = changed;
        item['hidden'] = hidden;
      }
      if (item['at'] > (item['changed'] ?? 0)) {
        item['hidden'] = false;
        item['changed'] = item['at'];
      }
      result[key] = item;
    }
    return result;
  }

  // Merge into the remote ledger first to keep the serialized writer ID
  // stable. Local ledgers always retain their own installation identities.
  Future<Map> _mergeReports(Map remote) async {
    final activity = state.readingActivity;
    final moments = state.readingMoments;
    var counters = activity.encode();
    var milestones = moments.encode();
    if (remote['activity'] is String) {
      final incoming = remote['activity'] as String;
      final base = ReadingActivityStore(record: incoming);
      try {
        counters = base.mergedRecord(counters);
      } finally {
        base.dispose();
      }
      if (activity.mergedRecord(incoming) != activity.encode())
        await activity.mergeRecord(incoming);
    }
    if (remote['moments'] is String) {
      final incoming = remote['moments'] as String;
      final base = ReadingMomentsStore(record: incoming);
      try {
        milestones = base.mergedRecord(milestones);
      } finally {
        base.dispose();
      }
      if (moments.mergedRecord(incoming) != moments.encode())
        await moments.mergeRecord(incoming);
    }
    final safe = jsonDecode(milestones) as Map;
    safe.remove('preferences');
    safe['presented'] = [];
    for (final event in safe['moments']) {
      event['completion']?.remove('coverPath');
    }
    return {'activity': counters, 'moments': jsonEncode(safe)};
  }

  @visibleForTesting
  Future<Map> merge(Map remote, {String? testScope, bool commit = true}) async {
    final scope = testScope ?? _scope;
    final prefs = lan.preferences;
    final records = Map<String, dynamic>.from(remote['books'] ?? {});
    final before = Map<int, Map>.of(state.cloudBooks);
    final shelf = state.shelf;
    final originals = {
      for (final b in local.originals)
        if (local.originalDigest(b.id) != null) b.id: b,
    };
    final ids = {
      ...shelf,
      ...originals.keys,
      ...before.keys,
      ...records.keys.map(int.parse),
    };
    final journal = await lan.cloudJournal();

    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in ids) {
      final old = before[id];
      final incoming = records['$id'] as Map?;
      final isFile = isLocalBook(id);
      final book = isFile ? originals[id] : state.cachedNovel(id);
      final exists = isFile ? book != null : shelf.contains(id);
      // A local removal only counts after this device has observed membership.
      if (!isFile && old != null && !exists && incoming?['deleted'] != true) {
        records['$id'] = {'deleted': true, 'at': now};
        continue;
      }
      if (incoming?['deleted'] == true &&
          (!exists || state.addedAt(id) <= (incoming!['at'] as int))) {
        if (!isFile && exists && old != null)
          await state.setShelfMembership(id, false);
        if (!exists || old != null) continue;
      }
      if (!exists && incoming == null) continue;
      final item = <String, dynamic>{...?old, ...?incoming}
        ..remove('deleted')
        ..remove('at');
      if (isFile) {
        final digest = local.originalDigest(id);
        if (digest != null &&
            item['digest'] != null &&
            digest != item['digest'])
          throw const FormatException('本地书籍 WK 编号冲突，已停止合并');
        if (digest != null) {
          item['digest'] = digest;
          item['identity'] ??= local.readingIdentity(id);
        }
        final hash = item['digest'];
        if (hash is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
            (localBookIdStart |
                    (int.parse(hash.substring(0, 8), radix: 16) &
                        0x1fffffff)) !=
                id)
          throw const FormatException('本地书籍指纹无效');
      } else {
        final ref =
            online.syncReference(id) ??
            item['ref'] ??
            state.cloudRecord(id)?['ref'];
        if (ref == null) continue;
        if (incoming?['ref'] != null)
          await online.restoreReference(id, incoming!['ref']);
        item['ref'] = ref;
        final favorite = online.community(id)?.snapshot;
        if (favorite != null) {
          final saved = favorite.value;
          if (saved != null &&
              (item['owner'] != favorite.key ||
                  (item['favoriteAt'] ?? 0) <= favorite.updatedAt)) {
            item['favorite'] = saved;
            item['owner'] = favorite.key;
            item['favoriteAt'] = favorite.updatedAt;
          } else if (item['owner'] == favorite.key &&
              item['favorite'] is String) {
            await favorite.save(
              item['favorite'],
              timestamp: item['favoriteAt'] ?? 0,
            );
          }
        }
      }
      if (book != null && (exists || item['meta'] == null)) {
        final meta = metadata(book);
        if (item['meta'] == null ||
            jsonEncode(meta) != jsonEncode(old?['meta']) && old != null)
          item['meta'] = meta;
      }
      if (item['meta'] == null) continue;
      final restored = Novel.fromSnapshot(
        Map<String, dynamic>.from(item['meta']),
      );
      if (restored.id != id) throw const FormatException('图书编号不匹配');
      if (exists &&
          !isFile &&
          book != null &&
          old != null &&
          jsonEncode(metadata(book)) == jsonEncode(old['meta']) &&
          jsonEncode(item['meta']) != jsonEncode(old['meta'])) {
        await state.rememberNovel(restored.withChapters(book.chapters));
      }
      if (!exists) {
        if (isFile) {
          if (state.cachedNovel(id) == null)
            await state.rememberNovel(restored);
        } else {
          await state.setShelfMembership(
            id,
            true,
            novel: restored,
            restoredAddedAt: item['added'],
          );
        }
      }
      item['added'] ??= isFile ? local.importedAt(id) : state.addedAt(id);
      final position = state.positionFor(id);
      if (position != null &&
          position.updatedAt > (item['position']?['updatedAt'] ?? 0) &&
          (!isFile || book != null)) {
        if (isFile) item['identity'] = local.readingIdentity(id);
        item['position'] = position.toJson();
        item.remove('locator');
        if (isFile && book != null) {
          final raw = prefs.getString('readium.locator.v1.$id');
          if (raw != null) {
            final locator = jsonDecode(raw) as Map;
            locator.remove('text');
            item['locator'] = locator;
          }
        }
      } else if (!isFile || book != null) {
        await _position(book ?? restored, item);
      }
      if (isFile &&
          book != null &&
          item['identity'] == local.readingIdentity(id)) {
        final ordinal = item['position']?['chapter'];
        if (ordinal is int && ordinal >= 0 && ordinal < book.chapters.length) {
          item['tocDigest'] ??= _directory(book);
          final title = _normalized(book.chapters[ordinal].title);
          if (title.isEmpty) {
            item.remove('chapterDigest');
          } else {
            item['chapterDigest'] = _fingerprint(title);
          }
        }
      }
      records['$id'] = item;
    }
    if (remote['library'] != null) await journal.receive(remote['library']);
    final packet = await journal.fullPacket();
    final history = await _mergeHistory(remote['history'] ?? {}, records);
    final reports = await _mergeReports(remote);
    if (commit) await _publish(scope, records, history);
    return {
      ...remote,
      'books': records,
      'library': packet,
      'history': history,
      ...reports,
    };
  }

  // Advance the local baseline only after GitHub has accepted this revision.
  Future<void> _publish(String scope, Map records, Map history) async {
    final prefs = lan.preferences;
    final visible = {
      for (final e in records.entries)
        if (e.value['deleted'] != true && e.value['meta'] != null)
          int.parse(e.key): e.value as Map,
    };
    final encoded = jsonEncode({
      for (final e in visible.entries) '${e.key}': e.value,
    });
    final index = {
      for (final e in history.entries) int.parse(e.key): e.value as Map,
    };
    final log = jsonEncode(history);
    await state.mergeHistoryVisibility(index);
    if (encoded != prefs.getString('$scope.books') ||
        log != prefs.getString('$scope.history')) {
      if (!await prefs.setString('$scope.books', encoded) ||
          !await prefs.setString('$scope.history', log))
        throw const FormatException('本机无法保存同步记录');
      state.publishCloudBooks(visible, history: index);
    }
  }

  @override
  void dispose() {
    closed = true;
    _covers?.close();
    _cancelPending();
    for (final source in _changes) {
      source.removeListener(_changed);
    }
    local.removeListener(_matchImports);
    instances[state] = null;
    super.dispose();
  }
}
