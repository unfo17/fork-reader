import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'package:crypto/crypto.dart' as crypto;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';

/// The slug is public. Resolve it only under the publisher's numeric GitHub
/// account so renaming an account cannot redirect login to another publisher.
abstract final class ReadingGithubApp {
  static const slug = String.fromEnvironment(
    'READING_GITHUB_APP_SLUG',
    defaultValue: 'reading-sync-by-unfo17',
  );
  static const ownerId = int.fromEnvironment(
    'READING_GITHUB_APP_OWNER',
    defaultValue: 61056271,
  );
  static Uri get installation =>
      Uri.https('github.com', '/apps/$slug/installations/new');

  static Future<String> clientId() async {
    final app = await GithubSyncStore._request(
      Uri.https('api.github.com', '/apps/$slug'),
      optional: true,
    );
    if (app['missing'] == true) {
      throw const FormatException('GitHub App 暂不可用，请稍后再试');
    }
    final id = app['client_id'];
    if (app['owner']?['id'] != ownerId ||
        app['slug'] != slug ||
        id is! String ||
        id.isEmpty ||
        app['permissions']?['contents'] != 'write') {
      throw const FormatException('无法确认 GitHub App 的发布者或仓库权限');
    }
    return id;
  }
}

/// GitHub omits both expiry and refresh token for a long-lived device grant.
/// Previously issued rotating grants still work directly against GitHub.
class GithubSession {
  const GithubSession(
    this.token, {
    required this.clientId,
    this.refreshToken,
    this.expiresAt,
  }) : assert((refreshToken == null) == (expiresAt == null));
  final String token, clientId;
  final String? refreshToken;
  final int? expiresAt;
  bool get longLived => expiresAt == null;

  factory GithubSession.fromVault(Map value) {
    if (value['githubApp'] != ReadingGithubApp.slug ||
        value['publisher'] != ReadingGithubApp.ownerId ||
        value['clientId'] is! String ||
        (value['clientId'] as String).isEmpty ||
        value['token'] is! String ||
        (value['token'] as String).isEmpty ||
        value.containsKey('broker')) {
      throw const FormatException('云同步已改用 GitHub App，请重新登录');
    }
    // Only an explicitly marked vault entry can omit renewal data.
    if (value['longLived'] == true &&
        !value.containsKey('refreshToken') &&
        !value.containsKey('expiresAt')) {
      return GithubSession(value['token'], clientId: value['clientId']);
    }
    final refresh = value['refreshToken'];
    final expiry = value['expiresAt'];
    if (value.containsKey('longLived') ||
        refresh is! String ||
        refresh.isEmpty ||
        expiry is! int ||
        expiry <= 0) {
      throw const FormatException('GitHub 授权信息不完整，请重新登录');
    }
    return GithubSession(
      value['token'],
      clientId: value['clientId'],
      refreshToken: refresh,
      expiresAt: expiry,
    );
  }

  Map<String, Object> toVault() => {
    'githubApp': ReadingGithubApp.slug,
    'publisher': ReadingGithubApp.ownerId,
    'token': token,
    'clientId': clientId,
    if (longLived)
      'longLived': true
    else ...{
      'refreshToken': refreshToken!,
      'expiresAt': expiresAt!,
    },
  };

  factory GithubSession._grant(String id, Map result) {
    final access = result['access_token'];
    if (result.containsKey('error') || access is! String || access.isEmpty) {
      throw const FormatException('GitHub App 授权无效或已过期，请重新登录');
    }
    if (!result.containsKey('expires_in') &&
        !result.containsKey('refresh_token') &&
        !result.containsKey('refresh_token_expires_in')) {
      return GithubSession(access, clientId: id);
    }
    final refresh = result['refresh_token'];
    final seconds = result['expires_in'];
    if (refresh is! String ||
        refresh.isEmpty ||
        seconds is! int ||
        seconds <= 0) {
      throw const FormatException('GitHub App 授权无效或已过期，请重新登录');
    }
    return GithubSession(
      access,
      clientId: id,
      refreshToken: refresh,
      expiresAt: DateTime.now().millisecondsSinceEpoch + seconds * 1000,
    );
  }

  Future<GithubSession> renewIfNeeded() async {
    final expiry = expiresAt;
    if (expiry == null ||
        expiry > DateTime.now().millisecondsSinceEpoch + 60000) {
      return this;
    }
    final result = await GithubSyncStore._request(
      Uri.https('github.com', '/login/oauth/access_token'),
      method: 'POST',
      body: {
        'client_id': clientId,
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      },
    );
    return GithubSession._grant(clientId, result);
  }
}

/// A GitHub confirmation is still needed. Only the foreground sign-in flow
/// may open this URL. Normal background sync never opens a browser.
class GithubSetupRequired extends FormatException {
  const GithubSetupRequired(
    super.message, {
    this.installationId,
    this.creationDenied = false,
  });
  final int? installationId;
  final bool creationDenied;

  Uri get url => installationId == null
      ? ReadingGithubApp.installation
      : Uri.https('github.com', '/settings/installations/$installationId');
}

/// GitHub device authorization and private snapshots with optional parts.
/// Do not forward authorization to download links or redirect targets.
class GithubSyncStore {
  GithubSyncStore(this.token);
  final String token;
  static const repo = 'Reading-Sync';
  static Future<Map> _request(
    Uri url, {
    String? token,
    Map? body,
    String method = 'GET',
    bool optional = false,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client
          .openUrl(method, url)
          .timeout(const Duration(seconds: 15));
      req.followRedirects = false;
      req.headers.set('Accept', 'application/json');
      req.headers.set('User-Agent', 'Reading-Android');
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == 401) {
        throw const FormatException('GitHub App 授权已失效，请重新登录');
      }
      if (res.statusCode == 404 && optional) return {'missing': true};
      if (method == 'POST' && url.path == '/user/repos') {
        if (res.statusCode == 429 ||
            (res.statusCode == 403 &&
                (res.headers.value('x-ratelimit-remaining') == '0' ||
                    res.headers.value('retry-after') != null))) {
          throw const FormatException('GitHub 请求过于频繁，请稍后重新检查授权');
        }
        if (res.statusCode == 403) return {'creationDenied': true};
        if (res.statusCode == 409 || res.statusCode == 422) {
          // GitHub can hide an existing private repository from this token.
          // Recheck the installation, never modify or replace that repository.
          return {'creationRejected': true};
        }
      }
      if (res.statusCode == 409 || (res.statusCode == 422 && method == 'PUT')) {
        throw const SyncConflict();
      }
      if (res.statusCode == 408 || res.statusCode >= 500) {
        throw HttpException('GitHub ${res.statusCode}');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw FormatException('GitHub 请求失败（${res.statusCode}），请核对授权、私有仓库及网络');
      }
      final bytes = <int>[];
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        if (bytes.length + chunk.length > 3000000) {
          throw const FormatException('同步响应过大');
        }
        bytes.addAll(chunk);
      }
      return jsonDecode(utf8.decode(bytes)) as Map;
    } finally {
      client.close(force: true);
    }
  }

  static Future<GithubSession> authorize(
    String clientId,
    Future<void> Function(String) show,
    bool Function() active, {
    bool Function()? canPoll,
  }) async {
    final code = await _request(
      Uri.https('github.com', '/login/device/code'),
      method: 'POST',
      // Respect the app's token lifetime. Requesting offline access here
      // would force even a non-expiring registration to use rotating tokens.
      body: {'client_id': clientId},
    );
    if (code['user_code'] is! String || code['device_code'] is! String) {
      throw const FormatException('GitHub App 暂时无法提供设备验证码');
    }
    if (!active()) throw const FormatException('已取消登录');
    var interval = code['interval'] as int? ?? 5;
    final end = DateTime.now().add(
      Duration(seconds: code['expires_in'] as int? ?? 900),
    );
    await show(code['user_code']);
    var failures = 0;
    while (active() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(Duration(seconds: interval));
      if (!active()) throw const FormatException('已取消登录');
      if (!DateTime.now().isBefore(end)) break;
      // Android may suspend network access while the browser is in front.
      if (canPoll != null && !canPoll()) continue;
      final Map result;
      try {
        result = await _request(
          Uri.https('github.com', '/login/oauth/access_token'),
          method: 'POST',
          body: {
            'client_id': clientId,
            'device_code': code['device_code'],
            'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          },
        );
        failures = 0;
      } catch (e) {
        // A brief connection loss while switching apps need not restart login.
        if (e is! SocketException &&
            e is! TimeoutException &&
            e is! HttpException) {
          rethrow;
        }
        if (++failures > 2) rethrow;
        continue;
      }
      if (!active()) throw const FormatException('已取消登录');
      if (result['access_token'] case final String value
          when value.isNotEmpty) {
        return GithubSession._grant(clientId, result);
      }
      if (result['error'] == 'slow_down') {
        interval += 5;
        continue;
      }
      if (result['error'] == 'access_denied') {
        throw const FormatException('你已拒绝 GitHub 授权，可随时重新登录');
      }
      if (result['error'] != 'authorization_pending') break;
    }
    throw const FormatException('授权已取消或过期');
  }

  Future<Map> api(
    String path, {
    String method = 'GET',
    Map? body,
    bool optional = false,
  }) => _request(
    Uri.https('api.github.com', path),
    token: token,
    method: method,
    body: body,
    optional: optional,
  );

  /// Validate the installation before reading or writing any repository data.
  /// GitHub returns installations of this app across the user's organizations.
  /// Only an interactive connection can supply [createWhileActive].
  Future<Map> verify({bool Function()? createWhileActive}) async {
    final user = await api('/user');
    final uid = user['id'];
    if (uid is! int || user['login'] is! String) {
      throw const FormatException('无法识别 GitHub 账号');
    }
    int page = 1;
    while (true) {
      final result = await _request(
        Uri.https('api.github.com', '/user/installations', {
          'per_page': '100',
          'page': '$page',
        }),
        token: token,
      );
      final installations = result['installations'] as List;
      for (final app in installations) {
        if (app['account']?['id'] != uid ||
            app['app_slug'] != ReadingGithubApp.slug) {
          continue;
        }
        if (app['suspended_at'] != null ||
            app['permissions']?['contents'] != 'write') {
          throw GithubSetupRequired(
            '请在 GitHub 启用 Reading Sync，并允许读写仓库内容。',
            installationId: app['id'] as int?,
          );
        }
        await _checkRepository(app, uid, user['login'], createWhileActive);
        return user;
      }
      if (installations.isEmpty ||
          page * 100 >= (result['total_count'] as int)) {
        break;
      }
      page++;
    }
    throw const GithubSetupRequired(
      '请在 GitHub 个人账号安装 Reading Sync，返回后将自动检查并创建缺少的私有仓库。',
    );
  }

  Future<void> _checkRepository(
    Map app,
    int uid,
    String login,
    bool Function()? createWhileActive,
  ) async {
    final installation = app['id'] as int;
    final narrowAccess = GithubSetupRequired(
      '请在 GitHub 选择 Only select repositories，仅授权 Reading-Sync。返回后会自动继续。',
      installationId: installation,
    );
    final selected = app['repository_selection'] == 'selected';
    if (!selected &&
        (app['repository_selection'] != 'all' || createWhileActive == null)) {
      throw narrowAccess;
    }
    Future<Map> repositories() =>
        api('/user/installations/$installation/repositories');
    bool hasTarget(Map allowed) => (allowed['repositories'] as List)
        .whereType<Map>()
        .any((info) => _isPersonalRepo(info, uid));

    // A user with no repositories may not be offered an empty selection.
    // Create only the named repo, then require a single grant before uploading.
    var allowed = selected ? await repositories() : null;
    if (createWhileActive != null && (allowed == null || !hasTarget(allowed))) {
      if (!createWhileActive()) throw const FormatException('已取消登录');
      final existing = await api('/repos/$login/$repo', optional: true);
      final missing = existing['missing'] == true;
      if (missing) {
        if (!createWhileActive()) throw const FormatException('已取消登录');
        final created = await _createPrivateRepository(uid, installation);
        if (!selected) {
          if (!created) throw narrowAccess;
          throw GithubSetupRequired(
            '已创建私有仓库 Reading-Sync。请在 GitHub 仅勾选这个仓库，返回后自动同步。',
            installationId: installation,
          );
        }
      } else {
        // A visible public repo or one owned by someone else cannot be reused.
        _validateRepository(existing, uid);
        if (!selected) throw narrowAccess;
      }
      // GitHub's installation list can lag behind a new grant or creation.
      // Also handles a simultaneous login on another device winning the race.
      // Never retry a POST or write a snapshot until the grant is confirmed.
      for (final delay in [0, 400, 1000, 2000]) {
        if (delay > 0) {
          await Future<void>.delayed(Duration(milliseconds: delay));
        }
        if (!createWhileActive()) throw const FormatException('已取消登录');
        allowed = await repositories();
        if (hasTarget(allowed)) break;
      }
    }
    if (allowed == null ||
        allowed['total_count'] != 1 ||
        (allowed['repositories'] as List).length != 1 ||
        !hasTarget(allowed)) {
      throw narrowAccess;
    }
    _validateRepository((allowed['repositories'] as List).single, uid);
  }

  void _validateRepository(Map info, int uid) {
    if (!_isPersonalRepo(info, uid) ||
        info['private'] != true ||
        info['archived'] == true ||
        info['disabled'] == true ||
        info['permissions']?['push'] != true) {
      throw const FormatException('请确认 Reading-Sync 为本人名下可写的私有仓库');
    }
  }

  bool _isPersonalRepo(Map info, int uid) =>
      info['name']?.toString().toLowerCase() == repo.toLowerCase() &&
      info['owner']?['id'] == uid;

  Future<bool> _createPrivateRepository(int uid, int installation) async {
    final created = await api(
      '/user/repos',
      method: 'POST',
      body: {'name': repo, 'private': true, 'auto_init': true},
    );
    if (created['creationDenied'] == true) {
      throw GithubSetupRequired(
        'GitHub 未允许自动建仓。请在 Reading Sync 的安装设置中确认新增的建仓权限，再返回 Reading。',
        installationId: installation,
        creationDenied: true,
      );
    }
    if (created['creationRejected'] == true) return false;
    if (!_isPersonalRepo(created, uid) || created['private'] != true) {
      throw const FormatException('无法确认新仓库的归属或可见性，已停止同步');
    }
    return true;
  }

  // Separate namespace: encrypted snapshots, parts and covers from earlier
  // versions are never read, updated or deleted by this client.
  static const _root = 'reading-v3';
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static bool validPack(Object? name) =>
      name is String && _digest.hasMatch(name);
  String _path(String login) =>
      '/repos/$login/$repo/contents/$_root/index.json';
  String _partPath(String login, String id) =>
      '/repos/$login/$repo/contents/$_root/parts/$id.gz';
  String _coverPath(String login, String id) =>
      '/repos/$login/$repo/contents/$_root/covers/$id.json';

  // GitHub's Contents API uses base64 for transport. Access to the private
  // repository grants access to the data, including notes and thumbnails.
  static List<int> _bytes(Map file) {
    if (file['type'] != 'file' ||
        file['encoding'] != 'base64' ||
        file['content'] is! String) {
      throw const FormatException('云端文件过大或格式不支持');
    }
    return base64Decode((file['content'] as String).replaceAll('\n', ''));
  }

  Future<List<int>> _fetch(String path, String id) async {
    final bytes = _bytes(await api(path));
    if (bytes.length > 950000 || _hash(bytes) != id) {
      throw const FormatException('云端文件校验失败，已停止同步');
    }
    return bytes;
  }

  Future<void> _putImmutable(String path, String id, List<int> bytes) async {
    try {
      await api(
        path,
        method: 'PUT',
        body: {'message': 'Store Reading data', 'content': base64Encode(bytes)},
      );
    } on SyncConflict {
      // Another device or a previous interrupted sync may have uploaded
      // this exact file. Reuse it only if its digest matches.
      await _fetch(path, id);
    }
  }

  Future<String> putCoverPack(String login, Map<String, String> images) async {
    final bytes = utf8.encode(jsonEncode(images));
    if (bytes.length > 950000) throw const FormatException('封面批次过大');
    final id = _hash(bytes);
    await _putImmutable(_coverPath(login, id), id, bytes);
    return id;
  }

  Future<Map> readCoverPack(String login, String name) async {
    if (!validPack(name)) throw const FormatException('封面索引无效');
    final bytes = await _fetch(_coverPath(login, name), name);
    return jsonDecode(utf8.decode(bytes)) as Map;
  }

  final _parts = <String>{};
  String? _partsOwner;
  Directory? _cache;
  void _scope(String login) {
    if (_partsOwner == login) return;
    _parts.clear();
    _partsOwner = login;
  }

  Future<File?> _cachedPart(String id) async {
    try {
      _cache ??= await Directory(
        '${(await getTemporaryDirectory()).path}/reading-parts-v3',
      ).create(recursive: true);
      return File('${_cache!.path}/$id');
    } catch (_) {
      return null;
    }
  }

  Future<void> _rememberPart(String id, List<int> bytes) async {
    try {
      final file = await _cachedPart(id);
      if (file != null) await file.writeAsBytes(bytes);
    } on FileSystemException {
      // This is an expendable cache of hash-checked compressed data.
    }
  }

  Future<void> _trimCache(Iterable<String> current) async {
    final cache = _cache;
    if (cache == null) return;
    final keep = current.toSet();
    try {
      await for (final entry in cache.list(followLinks: false)) {
        final name = entry.uri.pathSegments.last;
        if (entry is File && _digest.hasMatch(name) && !keep.contains(name)) {
          await entry.delete();
        }
      }
    } on FileSystemException {
      // Cache files can disappear under storage pressure.
    }
  }

  Future<List<int>> _loadPart(String login, String id) async {
    List<int>? bytes;
    try {
      final file = await _cachedPart(id);
      if (file != null &&
          await file.exists() &&
          await file.length() <= 900000) {
        final cached = await file.readAsBytes();
        if (_hash(cached) == id) bytes = cached;
      }
    } on FileSystemException {
      // Cache eviction between stat and read.
    }
    if (bytes == null) {
      bytes = await _fetch(_partPath(login, id), id);
      await _rememberPart(id, bytes);
    }
    return bytes;
  }

  Future<({String? sha, Map data})> read(String login) async {
    _scope(login);
    final file = await api(_path(login), optional: true);
    if (file['missing'] == true) return (sha: null, data: const {});
    final sha = file['sha'];
    final index = await compute(_decodeIndex, _bytes(file));
    if (sha is! String ||
        sha.isEmpty ||
        index is! Map ||
        index['version'] != 3) {
      throw const FormatException('无效的同步索引');
    }
    final entries = index['parts'];
    if (entries == null) {
      return (sha: sha, data: _validate(index['data']));
    }
    if (entries is! List ||
        entries.isEmpty ||
        entries.length > 512 ||
        index.containsKey('data') ||
        !entries.every(validPack)) {
      throw const FormatException('无效的同步分片索引');
    }
    final chunks = <List<int>>[];
    var size = 0;
    for (final id in entries.cast<String>()) {
      final chunk = await _loadPart(login, id);
      size += chunk.length;
      if (size > _maxSnapshot + 1024 * 1024) {
        throw const FormatException('同步数据过大');
      }
      chunks.add(chunk);
      _parts.add(id);
    }
    final restored = await compute(_joinChunks, chunks);
    await _trimCache(entries.cast<String>());
    return (sha: sha, data: restored);
  }

  Future<void> write(String login, String? sha, Map data) async {
    _scope(login);
    final snapshot = await compute(_splitSnapshot, _validate(data));
    final ids = <String>[];
    for (final piece in snapshot.parts) {
      final id = _hash(piece);
      if (!_parts.contains(id)) {
        await _putImmutable(_partPath(login, id), id, piece);
        _parts.add(id);
        await _rememberPart(id, piece);
      }
      ids.add(id);
    }
    // Publish the mutable index last, conditional on the version we merged.
    final bytes =
        snapshot.inline ??
        utf8.encode(jsonEncode({'version': 3, 'parts': ids}));
    await api(
      _path(login),
      method: 'PUT',
      body: {
        'message': 'Sync Reading library',
        'content': base64Encode(bytes),
        'sha': ?sha,
      },
    );
    await _trimCache(ids);
  }
}

Object? _decodeIndex(List<int> bytes) => jsonDecode(utf8.decode(bytes));

Map _validate(Object? data) {
  if (data is! Map || data['books'] is! Map || data['library'] is! Map) {
    throw const FormatException('同步记录不完整');
  }
  return data;
}

const _maxSnapshot = 64 * 1024 * 1024;
String _hash(List<int> bytes) => crypto.sha256.convert(bytes).toString();

// Boundaries depend on the most recent bytes, so inserting a book only
// invalidates its neighborhood instead of shifting every subsequent chunk.
({List<int>? inline, List<List<int>> parts}) _splitSnapshot(Map data) {
  final json = jsonEncode(data);
  final bytes = utf8.encode(json);
  if (bytes.length > _maxSnapshot) {
    throw const FormatException('同步记录超过 64 MiB，云端未覆盖');
  }
  if (bytes.length <= 640000) {
    return (inline: utf8.encode('{"version":3,"data":$json}'), parts: const []);
  }
  final result = <List<int>>[];
  var start = 0, fingerprint = 0;
  for (int i = 0; i < bytes.length; i++) {
    fingerprint = ((fingerprint << 1) + _gear[bytes[i]]) & 0x7fffffff;
    final length = i + 1 - start;
    if (length >= 768000 ||
        (length >= 160000 && fingerprint & 0x3ffff == 0) ||
        i == bytes.length - 1) {
      result.add(gzip.encode(bytes.sublist(start, i + 1)));
      start = i + 1;
    }
  }
  return (inline: null, parts: result);
}

final _gear = List.generate(
  256,
  (i) => crypto.sha256
      .convert([i])
      .bytes
      .take(4)
      .fold<int>(0, (v, b) => (v << 8) | b),
);
Map _joinChunks(List<List<int>> chunks) {
  final bytes = BytesBuilder(copy: false);
  for (final chunk in chunks) {
    final sink = _ChunkSink(bytes);
    gzip.decoder.startChunkedConversion(sink)
      ..add(chunk)
      ..close();
  }
  return _validate(jsonDecode(utf8.decode(bytes.takeBytes())));
}

// Limit decompression while streaming, before allocating a whole bad chunk.
class _ChunkSink implements Sink<List<int>> {
  _ChunkSink(this.output);
  final BytesBuilder output;
  int size = 0;
  @override
  void add(List<int> data) {
    size += data.length;
    if (size > 768000 || output.length + data.length > _maxSnapshot) {
      throw const FormatException('同步分片长度异常');
    }
    output.add(data);
  }

  @override
  void close() {}
}

class SyncConflict implements Exception {
  const SyncConflict();
}
