import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// Only stored in the device vault. Manual tokens and older vault entries
/// have no refresh metadata.
class GithubSession {
  const GithubSession(
    this.token, {
    this.clientId,
    this.refreshToken,
    this.expiresAt,
  });
  final String token;
  final String? clientId, refreshToken;
  final int? expiresAt;

  factory GithubSession.fromVault(Map value) => GithubSession(
    value['token'] as String,
    clientId: value['clientId'] as String?,
    refreshToken: value['refreshToken'] as String?,
    expiresAt: value['expiresAt'] as int?,
  );

  Map<String, Object> toVault() => {
    'token': token,
    'clientId': ?clientId,
    'refreshToken': ?refreshToken,
    'expiresAt': ?expiresAt,
  };

  factory GithubSession._grant(String id, Map result) {
    final access = result['access_token'];
    if (access is! String || access.isEmpty) {
      throw const FormatException('GitHub 授权已失效，请断开连接后重新登录');
    }
    final seconds = result['expires_in'] as int?;
    return GithubSession(
      access,
      clientId: id,
      refreshToken: result['refresh_token'] as String?,
      expiresAt: seconds == null
          ? null
          : DateTime.now().millisecondsSinceEpoch + seconds * 1000,
    );
  }

  Future<GithubSession> renewIfNeeded() async {
    final expiry = expiresAt;
    if (expiry == null ||
        expiry > DateTime.now().millisecondsSinceEpoch + 60000) {
      return this;
    }
    if (clientId == null || refreshToken == null) {
      throw const FormatException('GitHub 授权已过期，请断开连接后重新登录');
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
    return GithubSession._grant(clientId!, result);
  }
}

/// GitHub device authorization and a single, versioned private contents file.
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
      if (res.statusCode == 404 && optional) return {'missing': true};
      if (res.statusCode == 409 || (res.statusCode == 422 && method == 'PUT')) {
        throw const SyncConflict();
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
      body: {'client_id': clientId, 'scope': 'repo'},
    );
    if (code['user_code'] is! String || code['device_code'] is! String) {
      throw const FormatException('请检查 Client ID 并启用 Device Flow');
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

  Future<Map> verify({bool create = false}) async {
    final user = await api('/user');
    final login = user['login'] as String;
    var info = await api('/repos/$login/$repo', optional: true);
    if (info['missing'] == true && create) {
      info = await api(
        '/user/repos',
        method: 'POST',
        body: {'name': repo, 'private': true, 'auto_init': true},
      );
    }
    if (info['private'] != true ||
        info['owner']?['id'] != user['id'] ||
        info['permissions']?['push'] == false) {
      throw const FormatException(
        '请确认本人名下存在可写的 Reading-Sync 私有仓库，且授权包含 Contents 读写权限',
      );
    }
    return user;
  }

  Future<String> putCoverPack(
    String login,
    SecretKey key,
    Map<String, String> images,
  ) async {
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode(images)),
      secretKey: key,
      aad: _coverContext,
    );
    final bytes = box.concatenation();
    if (bytes.length > 950000) throw const FormatException('封面批次过大');
    final name = base64UrlEncode(box.nonce);
    await api(
      '/repos/$login/$repo/contents/covers-v1/$name',
      method: 'PUT',
      body: {
        'message': 'Sync encrypted cover previews',
        'content': base64Encode(bytes),
      },
    );
    return name;
  }

  static final _coverContext = utf8.encode('Reading-Sync/covers-v1');
  static bool validPack(Object? name) =>
      name is String && RegExp(r'^[a-zA-Z0-9_-]{16}$').hasMatch(name);

  Future<Map> readCoverPack(String login, SecretKey key, String name) async {
    if (!validPack(name)) throw const FormatException('封面索引无效');
    final file = await api('/repos/$login/$repo/contents/covers-v1/$name');
    if (file['type'] != 'file' || file['encoding'] != 'base64') {
      throw const FormatException('无法读取封面');
    }
    final box = SecretBox.fromConcatenation(
      base64Decode((file['content'] as String).replaceAll('\n', '')),
      nonceLength: 12,
      macLength: 16,
    );
    if (base64UrlEncode(box.nonce) != name) {
      throw const FormatException('封面索引不匹配');
    }
    final plain = await AesGcm.with256bits().decrypt(
      box,
      secretKey: key,
      aad: _coverContext,
    );
    return jsonDecode(utf8.decode(plain)) as Map;
  }

  String _path(String login) => '/repos/$login/$repo/contents/reading-v1.json';
  Future<({String? sha, Map data})> read(String login, SecretKey key) async {
    final file = await api(_path(login), optional: true);
    if (file['missing'] == true) return (sha: null, data: const {});
    if (file['type'] != 'file' || file['encoding'] != 'base64') {
      throw const FormatException('云端文件过大或格式不支持');
    }
    return (
      sha: file['sha'] as String,
      data: await decodeSnapshot(
        (file['content'] as String).replaceAll('\n', ''),
        key,
      ),
    );
  }

  Future<void> write(String login, SecretKey key, String? sha, Map data) async {
    final content = await encodeSnapshot(data, key);
    if (content.length > 1300000) {
      throw const FormatException('同步数据超过单文件限制，云端未覆盖');
    }
    await api(
      _path(login),
      method: 'PUT',
      body: {
        'message': 'Sync Reading library',
        'content': content,
        'sha': ?sha,
      },
    );
  }
}

class SyncConflict implements Exception {
  const SyncConflict();
}

Future<String> deriveSyncKey((String, int) input) async {
  final key =
      await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 600000,
        bits: 256,
      ).deriveKeyFromPassword(
        password: input.$1,
        nonce: utf8.encode('Reading-Sync/v1/${input.$2}'),
      );
  return base64Encode(await key.extractBytes());
}

Future<String> encodeSnapshot(Map data, SecretKey key) async {
  final plain = await compute(_compress, data);
  final box = await AesGcm.with256bits().encrypt(plain, secretKey: key);
  return base64Encode(
    utf8.encode(
      jsonEncode({'version': 1, 'data': base64Encode(box.concatenation())}),
    ),
  );
}

List<int> _compress(Map data) => gzip.encode(utf8.encode(jsonEncode(data)));
Map _decompress(List<int> bytes) =>
    jsonDecode(utf8.decode(gzip.decode(bytes))) as Map;
Future<Map> decodeSnapshot(String content, SecretKey key) async {
  try {
    final envelope = jsonDecode(utf8.decode(base64Decode(content)));
    if (envelope['version'] != 1) throw const FormatException();
    final box = SecretBox.fromConcatenation(
      base64Decode(envelope['data']),
      nonceLength: 12,
      macLength: 16,
    );
    final bytes = await AesGcm.with256bits().decrypt(box, secretKey: key);
    final data = await compute(_decompress, bytes);
    if (data['books'] is Map && data['library'] is Map) return data;
  } catch (_) {}
  throw const FormatException('同步密码不正确或云端格式不兼容，未覆盖数据');
}
