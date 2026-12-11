import 'dart:async';
import 'dart:io';

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:path_provider/path_provider.dart';

import 'online_component.dart';
import 'source_extension_http.dart';

/// Bounded cover cache shared by the shelf, details and widget snapshots.
abstract final class LegacyCover {
  static final _cache = LegacyCoverCache(request: (_) => unavailableOnline());
  static final _online = OnlineCoverCache(
    directory: () async => Directory(
      '${(await getApplicationSupportDirectory()).path}/online-covers',
    ),
    request: (uri) async => _validateCover(await _publicImage(uri)),
  );
  static final _extensions = OnlineCoverCache(
    directory: () async => Directory(
      '${(await getApplicationSupportDirectory()).path}/extension-covers',
    ),
    request: (uri) async =>
        _validateCover(await fetchSourceBytes(uri, 6 * 1024 * 1024)),
  );
  static OnlineCoverCache _onlineFor(int aid) =>
      aid < 0x20000000 ? _extensions : _online;
  static bool isOnline(int aid) => aid >= 0x10000000 && aid < 0x60000000;
  static Uint8List? peek(int aid, {String? url}) =>
      (isOnline(aid) ? _onlineFor(aid).peek(aid) : null) ?? _cache.peek(aid);
  static bool hasCached(int aid) =>
      _cache.contains(aid) || (isOnline(aid) && _onlineFor(aid).hasCached(aid));
  static Stream<Uint8List> changes(int aid) => _onlineFor(aid).changes(aid);

  static Future<Uint8List> bytes(int aid, {String? url}) =>
      isOnline(aid) && !_cache.contains(aid)
      ? _onlineFor(aid).load(aid, url == null ? null : Uri.tryParse(url))
      : _cache.load(aid);

  static Future<Uint8List> _validateCover(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      descriptor.dispose();
    } finally {
      buffer.dispose();
    }
    return bytes;
  }

  static bool _validImageUrl(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.host.isNotEmpty &&
      !uri.host.endsWith('.local') &&
      uri.host.contains('.') &&
      (!uri.hasPort || uri.port == 443) &&
      InternetAddress.tryParse(uri.host) == null;

  static Future<Uint8List> novalPieImage(String source) {
    final uri = Uri.tryParse(source);
    if (uri == null) {
      return Future.error(const FormatException('NovalPie 插图地址无效'));
    }
    return _publicImage(
      uri,
      allowed: (url) =>
          url.host == 'novalpie.cc' || url.host == 'images.novelpia.com',
    );
  }

  static Future<Uint8List> _publicImage(
    Uri uri, {
    bool Function(Uri)? allowed,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        if (!_validImageUrl(uri) || allowed?.call(uri) == false) break;
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 12),
        );
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (response.isRedirect && location != null) {
          uri = uri.resolve(location);
          await response.drain<void>().timeout(const Duration(seconds: 8));
          continue;
        }
        final contentType = response.headers.contentType;
        final binaryCover =
            (uri.host == 'images.novelpia.com' || uri.host == 'novalpie.cc') &&
            contentType?.mimeType == 'application/octet-stream';
        if (response.statusCode != HttpStatus.ok ||
            (contentType?.primaryType != 'image' && !binaryCover)) {
          break;
        }
        final image = BytesBuilder(copy: false);
        await for (final bytes in response.timeout(
          const Duration(seconds: 10),
        )) {
          image.add(bytes);
          if (image.length > 6 * 1024 * 1024) {
            throw const FormatException('封面文件过大');
          }
        }
        final bytes = image.takeBytes();
        if (binaryCover && !_hasRasterSignature(bytes)) break;
        return bytes;
      }
      throw const FormatException('封面暂时无法加载');
    } finally {
      client.close(force: true);
    }
  }

  // Novelpia's CDN serves valid raster images as .file / octet-stream.
  static bool _hasRasterSignature(Uint8List bytes) {
    if (bytes.length < 12) return false;
    return (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) ||
        (bytes[0] == 0x89 &&
            String.fromCharCodes(bytes.sublist(1, 4)) == 'PNG') ||
        String.fromCharCodes(bytes.sublist(0, 6)) == 'GIF87a' ||
        String.fromCharCodes(bytes.sublist(0, 6)) == 'GIF89a' ||
        (String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
            String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP');
  }

  /// Explicit local fixtures never query a remote cover endpoint.
  static void seedLocalBytes(int aid, Uint8List bytes) =>
      _cache.seed(aid, bytes);
}

class LegacyCoverCache {
  LegacyCoverCache({
    required this.request,
    this.maxBytes = 16 * 1024 * 1024,
    this.maxEntries = 256,
    this.retryDelay = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : now = now ?? DateTime.now,
       assert(maxBytes > 0 && maxEntries > 0);
  final Future<Uint8List?> Function(int) request;
  final int maxBytes, maxEntries;
  final Duration retryDelay;
  final DateTime Function() now;
  final _entries = <int, _CoverEntry>{};
  final _pending = <int, Future<Uint8List>>{};
  final _failures = <int, (DateTime, Future<Uint8List>)>{};
  int _encodedBytes = 0;
  int get encodedBytes => _encodedBytes;
  int get cachedEntries => _entries.length;
  int get pendingRequests => _pending.length;
  int get cachedFailures => _failures.length;

  _CoverEntry? _touch(int aid) {
    final entry = _entries.remove(aid);
    if (entry != null) _entries[aid] = entry;
    return entry;
  }

  Uint8List? peek(int aid) => _touch(aid)?.bytes;
  bool contains(int aid) => _entries.containsKey(aid);

  void seed(int aid, Uint8List bytes) {
    if (aid <= 0 || bytes.isEmpty) throw ArgumentError('Invalid local cover');
    final local = Uint8List.fromList(bytes).asUnmodifiableView();
    // A delayed older network response must not overwrite an explicit seed.
    _pending.remove(aid);
    _failures.remove(aid);
    _store(aid, _CoverEntry(local, Future.value(local)));
  }

  void _store(int aid, _CoverEntry entry) {
    final previous = _entries.remove(aid);
    if (previous != null) _encodedBytes -= previous.bytes.length;
    if (entry.bytes.length > maxBytes) return;
    _entries[aid] = entry;
    _encodedBytes += entry.bytes.length;
    while (_encodedBytes > maxBytes || _entries.length > maxEntries) {
      final removed = _entries.remove(_entries.keys.first)!;
      _encodedBytes -= removed.bytes.length;
    }
  }

  Future<Uint8List> load(
    int aid, {
    Future<Uint8List?> Function()? requestOverride,
  }) {
    if (aid <= 0) return Future.error(ArgumentError('Invalid cover ID'));
    final entry = _touch(aid);
    if (entry != null) return entry.future;
    final failure = _failures[aid];
    if (failure != null && now().isBefore(failure.$1)) return failure.$2;
    _failures.remove(aid);
    final pending = _pending[aid];
    if (pending != null) return pending;
    final completer = Completer<Uint8List>();
    final future = completer.future;
    _pending[aid] = future;
    unawaited(() async {
      try {
        final image = await (requestOverride?.call() ?? request(aid));
        if (image == null || image.isEmpty) throw const FormatException('封面为空');
        final bytes = image.asUnmodifiableView();
        if (identical(_pending[aid], future)) {
          _store(aid, _CoverEntry(bytes, future));
        }
        completer.complete(bytes);
      } catch (error, stack) {
        if (identical(_pending[aid], future)) {
          _failures[aid] = (now().add(retryDelay), future);
          // Failed IDs must not grow forever while browsing offline either.
          while (_failures.length > maxEntries) {
            _failures.remove(_failures.keys.first);
          }
        }
        completer.completeError(error, stack);
      } finally {
        if (identical(_pending[aid], future)) _pending.remove(aid);
      }
    }());
    return future;
  }
}

class _CoverEntry {
  const _CoverEntry(this.bytes, this.future);
  final Uint8List bytes;
  final Future<Uint8List> future;
}

/// The app's online sources share this cache. Keep encoded RAM bounded while
/// preserving visited covers on disk across shelves, routes and launches.
class OnlineCoverCache {
  OnlineCoverCache({required this.directory, required this.request});

  final Future<Directory> Function() directory;
  final Future<Uint8List> Function(Uri) request;
  final _memory = LegacyCoverCache(request: (_) async => null);
  final _diskIds = <int>{};
  final _checked = <int>{};
  final _reads = <int, Future<Uint8List?>>{};
  final _downloads = <int, Future<Uint8List>>{};
  final _retryAt = <int, DateTime>{};
  final _changes = StreamController<(int, Uint8List)>.broadcast();
  late final Future<Directory?> _root = _open();

  Uint8List? peek(int id) => _memory.peek(id);
  bool hasCached(int id) => _memory.contains(id) || _diskIds.contains(id);
  Stream<Uint8List> changes(int id) => _changes.stream
      .where((update) => update.$1 == id)
      .map((update) => update.$2);

  Future<Directory?> _open() async {
    try {
      final root = await (await directory()).create(recursive: true);
      final files = <(int, File, FileStat)>[];
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (name.endsWith('.part')) {
          await entry.delete();
          continue;
        }
        final id = int.tryParse(name);
        if (id != null) files.add((id, entry, await entry.stat()));
      }
      files.sort((a, b) => b.$3.modified.compareTo(a.$3.modified));
      var budget = 256 * 1024 * 1024;
      for (final (id, file, stat) in files) {
        if (stat.size <= 0 || stat.size > budget) {
          await file.delete();
        } else {
          _diskIds.add(id);
          budget -= stat.size;
        }
      }
      return root;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _read(int id) async {
    try {
      final root = await _root;
      if (root == null || !_diskIds.contains(id)) return null;
      final bytes = await File('${root.path}/$id').readAsBytes();
      if (bytes.isEmpty) throw const FormatException('封面为空');
      _memory.seed(id, bytes);
      return _memory.peek(id);
    } catch (_) {
      _diskIds.remove(id);
      return null;
    } finally {
      _reads.remove(id);
    }
  }

  Future<Uint8List> load(int id, Uri? url) async {
    final cached = peek(id) ?? await (_reads[id] ??= _read(id));
    if (url == null) {
      if (cached != null) return cached;
      throw const FormatException('暂无封面地址');
    }
    if (cached != null) {
      if (_checked.add(id)) {
        // Let the caller paint the saved cover before refreshing it.
        unawaited(
          _fetch(id, url, cached).then<void>((_) {}, onError: (Object _) {}),
        );
      }
      return cached;
    }
    if (_retryAt[id]?.isAfter(DateTime.now()) == true) {
      throw const FormatException('封面暂时无法加载');
    }
    return _fetch(id, url, null);
  }

  Future<Uint8List> _fetch(int id, Uri url, Uint8List? cached) =>
      _downloads[id] ??= _download(id, url, cached);

  Future<Uint8List> _download(int id, Uri url, Uint8List? cached) async {
    try {
      final bytes = await request(url);
      if (bytes.isEmpty) throw const FormatException('封面为空');
      final changed = !listEquals(cached, bytes);
      final current = changed ? bytes.asUnmodifiableView() : cached!;
      _checked.add(id);
      _retryAt.remove(id);
      if (changed) {
        _memory.seed(id, current);
        _changes.add((id, _memory.peek(id)!));
      }
      await _save(id, changed ? current : null);
      return _memory.peek(id) ?? current;
    } catch (_) {
      if (cached == null) {
        _retryAt[id] = DateTime.now().add(const Duration(seconds: 30));
        if (_retryAt.length > 256) _retryAt.remove(_retryAt.keys.first);
      }
      rethrow;
    } finally {
      _downloads.remove(id);
    }
  }

  Future<void> _save(int id, Uint8List? bytes) async {
    try {
      final root = await _root;
      if (root == null) return;
      final target = File('${root.path}/$id');
      if (bytes != null) {
        final staging = await File('${target.path}.part').writeAsBytes(bytes);
        await staging.rename(target.path);
        _diskIds.add(id);
      } else {
        await target.setLastModified(DateTime.now());
      }
    } on FileSystemException {
      // The live cover remains available when storage is full or unavailable.
    }
  }
}
