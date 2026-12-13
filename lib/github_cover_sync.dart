import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'github_sync_store.dart';
import 'legacy_cover.dart';
import 'local_book_media.dart';
import 'local_books.dart';

/// Only references live in the encrypted reading snapshot. Immutable batches
/// keep ordinary progress edits independent of the size of the cover library.
class GithubCoverSync {
  GithubCoverSync(this.uid, this.books, {Directory? cache})
    : _root = cache == null ? _open(uid) : Future.value(cache);
  final int uid;
  final LocalBookStore books;
  final Future<Directory> _root;
  static const _channel = MethodChannel('org.mewx.wenku8/github_sync');
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  // Keep neither full-size covers nor their signed URLs alive for sync.
  final _seen = <int, Object>{};
  final _staged = <int, Object>{};

  void committed() {
    _seen.addAll(_staged);
    _staged.clear();
  }

  bool _closed = false;
  int _generation = 0;

  static Future<Directory> _open(int uid) async => Directory(
    '${(await getTemporaryDirectory()).path}/reading-covers-v1/$uid',
  ).create(recursive: true);

  void close() {
    _closed = true;
    LegacyCover.synced.value = const {};
  }

  static bool _valid(Map record) =>
      record['deleted'] != true &&
      GithubSyncStore.validPack(record['coverPack']) &&
      record['coverHash'] is String &&
      _hash.hasMatch(record['coverHash']);

  /// Restore previews even when the next GitHub connection is offline.
  Future<void> display(Map<int, Map> records) async {
    final generation = ++_generation;
    try {
      final root = await _root;
      final paths = {
        for (final e in records.entries)
          if (_valid(e.value))
            e.key: '${root.path}/${e.value['coverHash']}.jpg',
      };
      final available = await root
          .list(followLinks: false)
          .where((f) => f is File)
          .map((f) => f.path)
          .toSet();
      if (_closed || generation != _generation) return;
      final previous = LegacyCover.synced.value;
      final files = {
        for (final entry in paths.entries)
          if (available.contains(entry.value))
            entry.key: previous[entry.key]?.path == entry.value
                ? previous[entry.key]!
                : File(entry.value),
      };
      if (!mapEquals(files, previous)) LegacyCover.synced.value = files;
    } on FileSystemException {
      // Cache eviction does not invalidate the reading snapshot.
    } on PlatformException {
      // The platform cache may be temporarily inaccessible.
    } on MissingPluginException {
      // No native storage in headless environments.
    }
  }

  Future<void> _save(String hash, Uint8List bytes) async {
    if (!_hash.hasMatch(hash) ||
        bytes.isEmpty ||
        bytes.length > 65536 ||
        sha256.convert(bytes).toString() != hash) {
      throw const FormatException('封面校验失败');
    }
    final root = await _root;
    await root.create(recursive: true);
    final file = File('${root.path}/$hash.jpg');
    final staging = await File('${file.path}.part').writeAsBytes(bytes);
    await staging.rename(file.path);
  }

  Future<Uint8List?> _thumbnail(int id, Map record) async {
    final existing = _valid(record);
    Uint8List? bytes;
    Object revision;
    if (isLocalBook(id)) {
      final url = books.book(id)?.coverUrl;
      final uri = Uri.tryParse(url ?? '');
      if (uri == null ||
          !LocalBookMedia.valid(uri) ||
          uri.host != '$id' ||
          !(uri.path.startsWith('/cover') || uri.path.startsWith('/img-'))) {
        return null;
      }
      revision = uri.path;
      if (existing &&
          (_seen[id] == revision ||
              (!books.hasCustomCover(id) && !_seen.containsKey(id)))) {
        return null;
      }
      bytes = await LocalBookMedia.loadCover(url!);
    } else {
      // Read the existing image cache without sending a signed URL or cookies
      // to GitHub or starting another network request for the book.
      if (existing && LegacyCover.peek(id) == null) return null;
      bytes = await LegacyCover.cachedOnline(id);
      if (bytes == null) return null;
      if (_seen[id] case final WeakReference<Uint8List> reference
          when existing) {
        if (identical(reference.target, bytes)) return null;
      }
      revision = WeakReference<Uint8List>(bytes);
    }
    final thumbnail = await _channel.invokeMethod<Uint8List>(
      'thumbnail',
      bytes,
    );
    if (thumbnail == null || thumbnail.isEmpty || thumbnail.length > 65536) {
      throw const FormatException('无法生成封面缩略图');
    }
    _staged[id] = revision;
    return thumbnail;
  }

  Future<bool> exchange(
    GithubSyncStore store,
    String login,
    SecretKey key,
    Map records,
  ) async {
    final root = await _root;
    _staged.clear();
    final pending = <String, String>{};
    final refs = <int, String>{};
    final missing = <String, Set<String>>{};
    var size = 0;
    var complete = true;

    Future<void> flush() async {
      if (pending.isEmpty || _closed) return;
      final pack = await store.putCoverPack(login, key, pending);
      for (final entry in refs.entries) {
        records['${entry.key}']['coverPack'] = pack;
        records['${entry.key}']['coverHash'] = entry.value;
      }
      refs.clear();
      pending.clear();
      size = 0;
    }

    for (final entry in records.entries) {
      if (_closed) return false;
      final record = entry.value as Map;
      if (record['deleted'] == true || record['meta'] == null) continue;
      final id = int.parse(entry.key);
      Uint8List? thumbnail;
      try {
        thumbnail = await _thumbnail(id, record);
      } catch (_) {
        complete = false;
      }
      if (thumbnail != null) {
        final hash = sha256.convert(thumbnail).toString();
        if (!_valid(record) || record['coverHash'] != hash) {
          if (size + thumbnail.length > 600000 || refs.length >= 128) {
            await flush();
          }
          await _save(hash, thumbnail);
          pending[hash] = base64Encode(thumbnail);
          refs[id] = hash;
          size += thumbnail.length;
          continue;
        }
      }
      if (!_valid(record)) continue;
      final hash = record['coverHash'] as String;
      if (await File('${root.path}/$hash.jpg').exists()) continue;
      if (thumbnail != null) {
        await _save(hash, thumbnail);
      } else {
        (missing[record['coverPack'] as String] ??= {}).add(hash);
      }
    }
    await flush();
    for (final entry in missing.entries) {
      if (_closed) return false;
      try {
        final pack = await store.readCoverPack(login, key, entry.key);
        for (final hash in entry.value) {
          await _save(hash, base64Decode(pack[hash] as String));
        }
      } catch (_) {
        complete = false;
      }
    }
    return complete;
  }
}
