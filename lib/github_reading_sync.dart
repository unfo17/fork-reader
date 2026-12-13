import 'dart:async';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'auto_novel_repository.dart';
import 'catalog.dart';
import 'github_sync_store.dart';
import 'github_cover_sync.dart';
import 'lan_reading_sync.dart';
import 'library_state.dart';
import 'local_books.dart';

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
  bool busy = false, automatic = false, closed = false;
  int last = 0;
  Timer? timer, debounce;
  void _changed() {
    if (!automatic || closed || busy) return;
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 12), () => unawaited(sync()));
  }

  List<Listenable> get _changes => [
    state,
    state.historyChanges,
    state.bookmarkChanges,
    state.organization,
    local,
  ];
  GithubCoverSync? _covers;
  Map? _credentials;
  String get _scope => 'githubReading.v1.${_credentials!['uid']}';
  void _update() {
    if (!closed) notifyListeners();
  }

  Future<void> initialize() async {
    instances[state] = this;
    try {
      final raw = await _vault.invokeMethod<String>('read');
      if (raw != null && !closed) {
        _credentials = jsonDecode(raw);
        _restore();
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
    timer = Timer.periodic(const Duration(minutes: 5), (_) => autoSync());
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
    state.publishCloudBooks({
      for (final e in cached.entries) int.parse(e.key): e.value,
    });
    unawaited(_covers!.display(state.cloudBooks));
  }

  Future<void> setAutomatic(bool value) async {
    await lan.preferences.setBool('$_scope.auto', value);
    automatic = value;
    if (!value) debounce?.cancel();
    _update();
  }

  Future<void> disconnect() async {
    if (busy) return;
    busy = true;
    _update();
    try {
      await _vault.invokeMethod<void>('write', null);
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

  Future<void> connect(
    GithubSession session,
    String password, {
    required bool create,
  }) async {
    if (busy || login != null) return;
    busy = true;
    message = '正在校验私有仓库';
    _update();
    try {
      final store = GithubSyncStore(session.token);
      final user = await store.verify(create: create);
      final key = await compute(deriveSyncKey, (password, user['id'] as int));
      await store.read(user['login'], SecretKey(base64Decode(key)));
      final credentials = {
        ...session.toVault(),
        'key': key,
        'uid': user['id'],
        'login': user['login'],
      };
      await _vault.invokeMethod<void>('write', jsonEncode(credentials));
      _credentials = credentials;
      _restore();
    } catch (e) {
      message = _error(e);
    } finally {
      busy = false;
      _update();
    }
    if (login != null) await sync();
  }

  String _error(Object e) =>
      e is FormatException ? e.message : '同步未完成，请检查网络和 GitHub 授权后重试';
  void autoSync() {
    if (!closed &&
        automatic &&
        DateTime.now().millisecondsSinceEpoch - last > 30000)
      unawaited(sync());
  }

  Future<void> sync() async {
    final credentials = _credentials;
    if (credentials == null || busy || closed) return;
    debounce?.cancel();
    busy = true;
    message = '正在合并书架和阅读记录';
    _update();
    try {
      final previous = GithubSession.fromVault(credentials);
      final session = await previous.renewIfNeeded();
      if (!identical(previous, session)) {
        // GitHub rotates both tokens. Persist the new pair before reading books.
        final updated = {
          'key': credentials['key'],
          'uid': credentials['uid'],
          'login': credentials['login'],
          ...session.toVault(),
        };
        _credentials = updated;
        await _vault.invokeMethod<void>('write', jsonEncode(updated));
      }
      if (closed) return;
      final store = GithubSyncStore(session.token);
      final key = SecretKey(base64Decode(credentials['key']));
      final user = await store.verify();
      if (user['id'] != credentials['uid'])
        throw const FormatException('GitHub 账号已变化，请重新连接');
      for (int attempt = 0; attempt < 3; attempt++) {
        final remote = await store.read(user['login'], key);
        if (closed) return;
        final data = await merge(remote.data, commit: false);
        if (closed) return;
        var coversReady = false;
        try {
          coversReady = await _covers!.exchange(
            store,
            user['login'],
            key,
            data['books'],
          );
        } catch (_) {
          // A missing cover or failed pack must never block progress sync.
        }
        if (closed) return;
        try {
          if (jsonEncode(remote.data) != jsonEncode(data))
            await store.write(user['login'], key, remote.sha, data);
          if (coversReady) _covers!.committed();
          await _publish(_scope, data['books']);
          last = DateTime.now().millisecondsSinceEpoch;
          await lan.preferences.setInt('$_scope.last', last);
          await _covers!.display(state.cloudBooks);
          message =
              '同步完成，共 ${state.cloudBooks.length} 本${coversReady ? '' : '，部分封面待重试'}';
          break;
        } on SyncConflict {
          if (attempt == 2) throw const FormatException('其他设备正在更新，请稍后重试');
        }
      }
    } catch (e) {
      message = _error(e);
    } finally {
      busy = false;
      _update();
    }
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
    if (position.updatedAt <= state.lastReadAt(book.id) ||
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
        final ref = online.syncReference(id) ?? item['ref'];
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
      records['$id'] = item;
    }
    if (remote['library'] != null) await journal.receive(remote['library']);
    final packet = await journal.fullPacket();
    if (commit) await _publish(scope, records);
    return {'books': records, 'library': packet};
  }

  // Advance the local baseline only after GitHub has accepted this revision.
  Future<void> _publish(String scope, Map records) async {
    final prefs = lan.preferences;
    final visible = {
      for (final e in records.entries)
        if (e.value['deleted'] != true && e.value['meta'] != null)
          int.parse(e.key): e.value as Map,
    };
    final encoded = jsonEncode({
      for (final e in visible.entries) '${e.key}': e.value,
    });
    if (encoded != prefs.getString('$scope.books')) {
      if (!await prefs.setString('$scope.books', encoded))
        throw const FormatException('本机无法保存同步记录');
      state.publishCloudBooks(visible);
    }
  }

  @override
  void dispose() {
    closed = true;
    _covers?.close();
    timer?.cancel();
    debounce?.cancel();
    for (final source in _changes) {
      source.removeListener(_changed);
    }
    local.removeListener(_matchImports);
    instances[state] = null;
    super.dispose();
  }
}
