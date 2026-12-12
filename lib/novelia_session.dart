import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'source_driver.dart';

/// The official Novelia account API accepts the same app identifier as its
/// reader website. Passwords are sent once over HTTPS and are never stored.
class NoveliaSession {
  NoveliaSession({
    Uri? authority,
    Future<String?> Function()? readVault,
    Future<void> Function(String?)? writeVault,
  }) : _override = authority,
       _readVault = readVault ?? (() => _vault.invokeMethod<String>('read')),
       _writeVault =
           writeVault ?? ((value) => _vault.invokeMethod<void>('write', value));

  static const _vault = MethodChannel('org.mewx.wenku8/novelia_session');
  final Uri? _override;
  Uri get _authority => _override ?? _driver.auth;
  Uri get website => _driver.base;
  SourceDriver? Function()? configuration;
  SourceDriver get _driver =>
      configuration?.call() ?? (throw const FormatException('请先安装或更新机翻机器人书源'));
  final Future<String?> Function() _readVault;
  final Future<void> Function(String?) _writeVault;
  final _account = ValueNotifier<String?>(null);
  ValueListenable<String?> get account => _account;
  final _cookies = <String, String>{};
  String? _token;
  DateTime? _expires;
  int? _fullWebCatalogueSince;
  Future<String?>? _renewing;
  Timer? _expiryTimer;
  int _generation = 0;

  /// Uses the same account age and role as the site's catalogue selector.
  /// The server still authorizes the token attached to the request.
  bool allowsFullWebCatalogue(String? token) {
    final now = DateTime.now();
    final since = _fullWebCatalogueSince;
    return token != null &&
        token == _token &&
        _expires?.isAfter(now) == true &&
        since != null &&
        now.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond >= since;
  }

  Future<void> restore() async {
    if (configuration?.call() == null) return;
    final generation = _generation;
    try {
      final record = await _readVault();
      if (record == null || generation != _generation) return;
      final json = jsonDecode(record) as Map<String, dynamic>;
      final token = json['token'] as String;
      _cookies.addAll(Map<String, String>.from(json['cookies'] as Map));
      _accept(token);
      if (_account.value == null) await tokenForRequest();
    } on MissingPluginException {
      // On hosts without a vault, the session lasts until the process exits.
    } catch (_) {
      if (_account.value == null && _token == null) _cookies.clear();
    }
  }

  Future<void> login(String username, String password) async {
    ++_generation;
    final generation = _generation;
    final result = await _post(
      'login',
      body: {
        _driver.value('usernameField'): username.trim(),
        _driver.value('passwordField'): password,
        _driver.value('appField'): _driver.value('app'),
      },
    );
    if (generation != _generation) return;
    _cookies.clear();
    _updateCookies(result.cookies);
    _accept(result.value);
    await _persist();
  }

  Future<void> logout() async {
    ++_generation;
    _renewing = null;
    final cookies = Map<String, String>.of(_cookies);
    _clear();
    try {
      await _persist();
    } finally {
      if (cookies.isNotEmpty) {
        try {
          await _post('logout', cookies: cookies);
        } catch (_) {
          // Local sign-out does not depend on the network.
        }
      }
    }
  }

  /// Stop refreshing while the extension is uninstalled, keeping the vault
  /// available if the user installs it again.
  void suspend() {
    _generation++;
    _renewing = null;
    _clear();
  }

  Future<String?> tokenForRequest({bool force = false}) async {
    if (!force &&
        _expires?.isAfter(DateTime.now().add(const Duration(minutes: 1))) ==
            true) {
      return _token;
    }
    if (_cookies.isEmpty) {
      if (force || _expires?.isAfter(DateTime.now()) != true) {
        final wasSignedIn = _token != null;
        _clear();
        if (wasSignedIn) await _persist();
      }
      return _token;
    }
    if (_renewing case final pending?) return pending;
    final generation = _generation;
    final pending = _refresh(generation);
    _renewing = pending;
    try {
      return await pending;
    } finally {
      if (identical(_renewing, pending)) _renewing = null;
    }
  }

  Future<String?> _refresh(int generation) async {
    try {
      final result = await _post(
        'refresh',
        query: {_driver.value('appField'): _driver.value('app')},
        cookies: _cookies,
      );
      if (generation != _generation) return null;
      _updateCookies(result.cookies);
      _accept(result.value);
      await _persist();
      return _token;
    } on _NoveliaUnauthorized {
      if (generation == _generation) {
        _clear();
        await _persist();
      }
      return null;
    } catch (_) {
      if (generation != _generation ||
          _expires?.isAfter(DateTime.now()) != true) {
        return null;
      }
      return _token;
    }
  }

  void _updateCookies(List<Cookie> cookies) {
    for (final cookie in cookies) {
      if (cookie.maxAge == 0 ||
          cookie.value.isEmpty ||
          cookie.expires?.isBefore(DateTime.now()) == true) {
        _cookies.remove(cookie.name);
      } else {
        _cookies[cookie.name] = cookie.value;
      }
    }
  }

  void _accept(String token) {
    final segments = token.trim().split('.');
    if (segments.length != 3) throw const FormatException('官网未返回有效的登录会话');
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(segments[1]))),
    );
    if (payload is! Map ||
        _driver.read(payload, 'account') is! String ||
        _driver.read(payload, 'expires') is! int) {
      throw const FormatException('官网未返回有效的登录会话');
    }
    final expires = DateTime.fromMillisecondsSinceEpoch(
      (_driver.read(payload, 'expires') as int) * 1000,
    );
    final remaining = expires.difference(DateTime.now());
    final created = _driver.read(payload, 'created');
    final role = _driver.read(payload, 'role');
    _fullWebCatalogueSince =
        created is int &&
            created > 0 &&
            _driver.value('catalogueRoles').split(',').contains(role)
        ? created +
              Duration(
                days: int.tryParse(_driver.value('catalogueAgeDays')) ?? 30,
              ).inSeconds
        : null;
    _token = token.trim();
    _expires = expires;
    _account.value = remaining.isNegative
        ? null
        : _driver.read(payload, 'account') as String;
    _expiryTimer?.cancel();
    if (!remaining.isNegative) _planRenewal(expires, remaining);
  }

  void _planRenewal(DateTime expires, Duration remaining) {
    _expiryTimer?.cancel();
    const lead = Duration(minutes: 1);
    final delay = remaining > lead ? remaining - lead : remaining;
    _expiryTimer = Timer(delay, () async {
      try {
        await tokenForRequest(force: true);
      } catch (_) {
        // The expiry timer still clears unavailable sessions.
      }
      if (_expires != expires) return;
      final left = expires.difference(DateTime.now());
      if (left > Duration.zero) {
        _planRenewal(expires, left);
      } else {
        _account.value = null;
      }
    });
  }

  void _clear() {
    _expiryTimer?.cancel();
    _token = null;
    _expires = null;
    _fullWebCatalogueSince = null;
    _cookies.clear();
    _account.value = null;
  }

  Future<void> _persist() async {
    try {
      await _writeVault(
        _token == null
            ? null
            : jsonEncode({'token': _token, 'cookies': _cookies}),
      );
    } on MissingPluginException {
      // This host does not support persistent secure sessions.
    }
  }

  Future<({String value, List<Cookie> cookies})> _post(
    String operation, {
    Map<String, String>? body,
    Map<String, String>? query,
    Map<String, String> cookies = const {},
  }) async {
    final driver = _driver;
    final uri = _authority
        .resolve(driver.route(operation))
        .replace(queryParameters: query);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.openUrl(driver.method(operation), uri);
      request.followRedirects = false;
      request.cookies.addAll(
        cookies.entries.map((item) => Cookie(item.key, item.value)),
      );
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode == HttpStatus.unauthorized ||
          response.statusCode == HttpStatus.forbidden) {
        if (operation == 'refresh') throw const _NoveliaUnauthorized();
        throw const FormatException('机翻机器人拒绝了登录，请核对账号、密码或官网账号状态');
      }
      if (operation == 'login' &&
          response.statusCode == HttpStatus.badRequest) {
        throw const FormatException('请核对机翻机器人账号和密码，或在官网确认账号状态');
      }
      if (response.statusCode == HttpStatus.tooManyRequests) {
        throw const FormatException('登录请求过多，请稍后重试');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('机翻机器人登录服务返回 ${response.statusCode}');
      }
      final value = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 15));
      if (operation == 'logout' || driver.value('tokenFormat') == 'text') {
        return (value: value, cookies: response.cookies);
      }
      final token = driver.read(jsonDecode(value), 'token');
      if (token is! String) throw const FormatException('官网未返回登录会话');
      return (value: token, cookies: response.cookies);
    } finally {
      client.close(force: true);
    }
  }
}

class _NoveliaUnauthorized implements Exception {
  const _NoveliaUnauthorized();
}
