import 'dart:async';
import 'dart:io';

import 'dart:typed_data';
import 'online_component.dart';

/// Bounded cover cache shared by the shelf, details and widget snapshots.
abstract final class LegacyCover {
  static final _cache = LegacyCoverCache(request: (_) => unavailableOnline());
  static Uint8List? peek(int aid, {String? url}) => _cache.peek(aid);
  static bool hasCached(int aid) => _cache.contains(aid);
  static Future<Uint8List> bytes(int aid, {String? url}) {
    final uri = aid >= 0x20000000 && aid < 0x60000000 && url != null
        ? Uri.tryParse(url)
        : null;
    return _cache.load(
      aid,
      requestOverride: uri == null ? null : () => _publicImage(uri),
    );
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
