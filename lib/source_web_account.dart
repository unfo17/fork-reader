import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'source_extension_http.dart';

class SourceWebAccountSpec {
  SourceWebAccountSpec(this.base, Map<String, dynamic> value)
    : login = _route(base, value['login']),
      profile = _route(base, value['profile']),
      logout = _route(base, value['logout']),
      account = _field(value['account']),
      json = value['format'] == 'json' {
    if (value['format'] != null &&
        !const {'html', 'json'}.contains(value['format']))
      throw const FormatException('不支持的账户响应格式');
    if (!json) html.parse('').querySelector(account);
  }
  final bool json;

  String displayName(String raw) {
    if (json) {
      Object? value = jsonDecode(raw);
      for (final part in account.split('.')) {
        if (value is! Map || !value.containsKey(part))
          throw const FormatException('官网未返回账户信息');
        value = value[part];
      }
      if (value == null) return '';
      if (value is String) return value.trim();
      throw const FormatException('账户名称无效');
    }
    final element = html.parse(raw).querySelector(account);
    if (element == null) throw const FormatException('官网未返回账户信息');
    return element.text.trim();
  }

  final Uri base, login, profile, logout;
  final String account;

  static Uri _route(Uri base, Object? value) =>
      sourceRelative(_field(value), base);
  static String _field(Object? value) {
    if (value is String && value.isNotEmpty && value.length <= 256)
      return value;
    throw const FormatException('书源账户配置无效');
  }
}

abstract interface class BrowserAccount {
  ValueListenable<String?> get account;
  Future<WebViewController> openLogin();
  Future<bool> verifyLogin(WebViewController browser);
  void closeLogin();
  Future<void> logout();
}

/// Credentials stay in the site's WebView. Only the account's display name is
/// stored by Reading. Authenticated requests share the browser's cookie store.
class SourceWebAccount implements BrowserAccount {
  SourceWebAccount(this.spec, this._prefs, String id, {String? legacyId})
    : _key = 'sourceWebAccount:$id:${spec.base.origin}' {
    account.value = _prefs.getString(_key);
    if (legacyId != null && account.value == null) {
      final oldKey = 'sourceWebAccount:$legacyId';
      final old = _prefs.getString(oldKey);
      if (old != null) {
        account.value = old;
        _prefs.setString(_key, old).then((ok) {
          if (ok) _prefs.remove(oldKey);
        });
      }
    }
  }

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  final SourceWebAccountSpec spec;
  final SharedPreferences _prefs;
  final String _key;
  final ValueNotifier<String?> account = ValueNotifier<String?>(null);
  Future<WebViewController>? _background;
  Future<void> _queue = Future.value();
  int _sequence = 0;

  bool _onsite(String? address) {
    final uri = Uri.tryParse(address ?? '');
    return uri?.scheme == 'https' &&
        uri!.hasAuthority &&
        uri.origin == spec.base.origin &&
        uri.userInfo.isEmpty;
  }

  @override
  void closeLogin() {}
  @override
  Future<bool> verifyLogin(WebViewController browser) => verify(browser);
  @override
  Future<WebViewController> openLogin() => _createBrowser(spec.login);

  Future<WebViewController> openReviewForm(Uri page) async {
    if (account.value == null ||
        !_onsite(page.toString()) ||
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,90}$').hasMatch(page.fragment)) {
      throw const FormatException('请登录并重新打开评论');
    }
    return _createBrowser(page, anchor: page.fragment);
  }

  Future<WebViewController> _createBrowser(Uri page, {String? anchor}) async {
    await resolveSourceHost(page);
    final browser = WebViewController();
    await browser.setJavaScriptMode(JavaScriptMode.unrestricted);
    await browser.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: anchor == null
            ? null
            : (url) async {
                if (!_onsite(url) || Uri.tryParse(url)?.path != page.path)
                  return;
                try {
                  await browser.runJavaScript('''
              (() => {
                if(location.origin !== ${jsonEncode(page.origin)} || location.pathname !== ${jsonEncode(page.path)})return;
                const node=document.getElementById(${jsonEncode(anchor)});
                let attempts=0;
                const timer=setInterval(()=>{
                  if(++attempts>24){clearInterval(timer);return;}
                  if(node && node.getClientRects().length){
                    clearInterval(timer);
                    node.scrollIntoView({block:'center'});
                  }
                },150);
              })();
            ''');
                } on Exception {
                  /* The browser can already have closed. */
                }
              },
        onNavigationRequest: (request) =>
            !request.isMainFrame || _onsite(request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ),
    );
    await browser.loadRequest(page);
    return browser;
  }

  Future<T> _run<T>(Future<T> Function(WebViewController) operation) {
    final next = _queue.then((_) async {
      try {
        return await operation(
          await (_background ??= _createBrowser(spec.base)),
        );
      } on Exception {
        _background = null;
        rethrow;
      }
    });
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> restore() async {
    if (account.value == null) return;
    try {
      await _run(verify);
    } on Exception {
      // A transient offline/verification error leaves the saved account available.
    }
  }

  Future<bool> verify(WebViewController browser) async {
    final name = spec.displayName(
      await _fetch(browser, spec.profile, 512 * 1024),
    );
    if (name.isEmpty) {
      await _prefs.remove(_key);
      account.value = null;
      return false;
    }
    if (name.length > 120) throw const FormatException('官网返回的账户名称无效');
    await _prefs.setString(_key, name);
    account.value = name;
    return true;
  }

  Future<void> forget() async {
    await _prefs.remove(_key);
    account.value = null;
  }

  Future<void> logout() => _run((browser) async {
    await _fetch(browser, spec.logout, 64 * 1024, logout: true);
    if (await verify(browser)) throw const FormatException('官网仍显示已登录，请重试');
  });

  Future<String> load(Uri uri, int limit) =>
      _run((browser) => _fetch(browser, uri, limit));

  Future<String> submit(Uri uri, String method, Map<String, Object>? body) {
    if (account.value == null ||
        !const {'POST', 'PUT', 'DELETE', 'PATCH'}.contains(method))
      throw const FormatException('请先登录书源');
    return _run(
      (browser) => _fetch(browser, uri, 512 * 1024, method: method, body: body),
    );
  }

  Future<String> _fetch(
    WebViewController browser,
    Uri uri,
    int limit, {
    bool logout = false,
    String method = 'GET',
    Map<String, Object>? body,
  }) async {
    if (!_onsite('$uri')) throw const FormatException('账户请求超出了官网');
    final origin = jsonEncode(spec.base.origin);
    final ready = await _poll(
      browser,
      'location.origin === $origin && document.readyState !== "loading" ? "true" : false',
    );
    if (ready != 'true') throw const FormatException('请等待官网页面加载');
    final id = ++_sequence;
    final options = jsonEncode({
      'url': '$uri',
      'limit': limit,
      'logout': logout,
      'method': method,
      'body': body,
    });
    await browser.runJavaScript('''
      (async () => {
        if (location.origin !== $origin) return;
        const options = $options;
        const request = window.__readingSourceAccount = { id: $id, result: null };
        const abort = new AbortController();
        const timer = setTimeout(() => abort.abort(), 14000);
        try {
          const response = await fetch(options.url, {
            method:options.method,
            ...(options.body==null?{}:{headers:{'Content-Type':'application/json'},body:JSON.stringify(options.body)}),
            credentials: 'same-origin', redirect: 'manual', cache: 'no-store', signal: abort.signal
          });
          if (options.logout && (response.ok || response.type === 'opaqueredirect')) {
            request.result = JSON.stringify({ body: '' });
            return;
          }
          if (response.status===204){ request.result = JSON.stringify({body:''}); return; }
          if (!response.ok || !response.body) throw Error('HTTP ' + response.status);
          const reader = response.body.getReader();
          const decoder = new TextDecoder();
          let size = 0;
          let body = '';
          for (;;) {
            const chunk = await reader.read();
            if (chunk.done) break;
            size += chunk.value.byteLength;
            if (size > options.limit) { await reader.cancel(); throw Error('limit'); }
            body += decoder.decode(chunk.value, { stream: true });
          }
          request.result = JSON.stringify({ body: body + decoder.decode() });
        } catch (_) {
          request.result = JSON.stringify({ error: true });
        } finally {
          clearTimeout(timer);
        }
      })();
    ''');
    final content = await _poll(browser, '''
      location.origin === $origin && window.__readingSourceAccount?.id === $id
        ? (window.__readingSourceAccount.result || false) : false
    ''');
    final result = jsonDecode(content);
    if (result is Map && result['body'] is String)
      return result['body'] as String;
    throw const FormatException('官网未能完成账户请求，请检查网络或登录状态');
  }

  Future<String> _poll(WebViewController browser, String script) async {
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 17)) {
      try {
        final value = await browser
            .runJavaScriptReturningResult(script)
            .timeout(const Duration(seconds: 2));
        if (value is String && value.isNotEmpty && value != 'false') {
          return value.startsWith('"') ? jsonDecode(value) as String : value;
        }
      } on Exception {
        // Page navigation can replace the JavaScript context.
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    throw const FormatException('官网访问超时，请重试');
  }
}
