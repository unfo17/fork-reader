import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

abstract interface class NovalPieClient {
  Future<dynamic> get(String path, [Map<String, String>? query]);
  Future<void> favorite(int book, String type, bool selected);
  Future<List<String>> chapter(int book, int chapter);
}

class NovalPieSession implements NovalPieClient {
  NovalPieSession(this._prefs);

  static const _linked = 'novalpieSessionLinked';
  static const origin = 'https://novalpie.cc';
  static Uri page(String path) => Uri.https('novalpie.cc', path);
  static bool _onsite(String url) {
    final uri = Uri.tryParse(url);
    return uri?.scheme == 'https' &&
        uri?.host == 'novalpie.cc' &&
        uri!.userInfo.isEmpty &&
        !uri.hasPort;
  }

  final SharedPreferences _prefs;
  final account = ValueNotifier<String?>(null);
  Future<WebViewController>? _view;
  Future<void> _queue = Future.value();
  int _requestId = 0;
  bool _loginOpen = false;

  Future<WebViewController> _browser() => _view ??= () async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (next) => !next.isMainFrame || _onsite(next.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ),
    );
    return controller;
  }();

  Future<T> _run<T>(Future<T> Function(WebViewController) action) {
    final next = _queue.then((_) async => action(await _browser()));
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> restore() async {
    if (_prefs.getBool(_linked) != true) return;
    try {
      await verify();
    } catch (_) {
      // Keep the site's browser session available for a manual retry.
    }
  }

  Future<WebViewController> openLogin() {
    _loginOpen = true;
    return _run((browser) async {
      await browser.loadRequest(page('/login'));
      return browser;
    });
  }

  void closeLogin() => _loginOpen = false;

  Future<bool> verify() => _run((browser) async {
    final data = await _request(browser, '/users/me', allowSignedOut: true);
    if (data is! Map || data['success'] == false) {
      account.value = null;
      return false;
    }
    dynamic user = data['data'] ?? data['user'] ?? data;
    if (user is Map && user['user'] is Map) user = user['user'];
    if (user is! Map ||
        !const ['id', 'user_id', 'username'].any(user.containsKey)) {
      return false;
    }
    final display = user['username'] ?? user['nickname'] ?? user['name'];
    account.value = display is String && display.isNotEmpty
        ? display
        : 'NovalPie';
    await _prefs.setBool(_linked, true);
    return true;
  });

  Future<void> logout() => _run((browser) async {
    await _request(
      browser,
      '/sessions',
      method: 'DELETE',
      allowSignedOut: true,
    );
    await browser.runJavaScript(r'''
      if (location.origin === 'https://novalpie.cc') {
        localStorage.removeItem('auth_token');
        sessionStorage.removeItem('auth_token');
        document.cookie = 'auth_token=; path=/; max-age=0; SameSite=Lax; Secure';
      }
    ''');
    account.value = null;
    await _prefs.remove(_linked);
    await browser.loadRequest(page('/login'));
  });

  Future<dynamic> _poll(
    WebViewController browser,
    String script, {
    Duration timeout = const Duration(seconds: 18),
  }) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < timeout) {
      try {
        final result = await browser
            .runJavaScriptReturningResult(script)
            .timeout(const Duration(seconds: 3));
        if (result is String && result.isNotEmpty) {
          final decoded = jsonDecode(result);
          return decoded is String ? jsonDecode(decoded) : decoded;
        }
      } on Exception {
        // A navigation can replace the document between samples.
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    throw const FormatException('NovalPie 页面响应超时，请检查网络或重新登录');
  }

  Future<void> _ensureOrigin(WebViewController browser) async {
    if (!_onsite(await browser.currentUrl() ?? '')) {
      if (_loginOpen) throw const FormatException('请等待官网登录页载入');
      await browser.loadRequest(page('/'));
    }
    await _poll(browser, '''
      location.origin === "$origin" && document.readyState !== 'loading'
          ? 'true' : false
    ''');
  }

  Future<dynamic> _request(
    WebViewController browser,
    String path, {
    Map<String, String>? query,
    Map<String, Object>? body,
    String method = 'GET',
    bool allowSignedOut = false,
  }) async {
    await _ensureOrigin(browser);
    final address = Uri(path: '/api$path', queryParameters: query).toString();
    final id = ++_requestId;
    await browser.runJavaScript('''
      (async () => {
        if (location.origin !== "$origin") return;
        window.__readingNovalPieRequest = $id;
        window.__readingNovalPieResponse = null;
        const finish = result => {
          if (window.__readingNovalPieRequest === $id)
            window.__readingNovalPieResponse = JSON.stringify(result);
        };
        try {
          const cookie = document.cookie.split('; ').find(v => v.startsWith('auth_token='));
          const token = cookie ? decodeURIComponent(cookie.slice(11))
              : (localStorage.getItem('auth_token') || sessionStorage.getItem('auth_token'));
          const headers = {Accept:'application/json'};
          if (token) headers.Authorization = 'Bearer ' + token;
          const body = ${jsonEncode(body)};
          if (body) headers['Content-Type'] = 'application/json';
          const r = await fetch(${jsonEncode(address)}, {
            method: ${jsonEncode(method)}, credentials: 'same-origin', redirect: 'error',
            headers, ...(body ? {body:JSON.stringify(body)} : {})
          });
          let data = null;
          if (r.ok && r.status !== 204) data = await r.json();
          finish({status:r.status,data});
        } catch (_) {
          finish({status:0});
        }
      })();
    ''');
    final result =
        await _poll(browser, '''
      location.origin === "$origin" && window.__readingNovalPieRequest === $id
        ? (window.__readingNovalPieResponse || false) : false
    ''')
            as Map;
    final status = result['status'] as int;
    if (status == 401) {
      account.value = null;
      if (allowSignedOut) return null;
      throw const FormatException('请在设置中登录 NovalPie');
    }
    if (status < 200 || status >= 300) {
      throw FormatException(
        status == 403
            ? 'NovalPie 拒绝了请求，请检查账号权限或在官网登录页完成验证'
            : 'NovalPie 暂时无法提供内容',
      );
    }
    return result['data'];
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      _run((browser) => _request(browser, path, query: query));

  @override
  Future<void> favorite(int book, String type, bool selected) =>
      _run((browser) async {
        final data = await _request(
          browser,
          '/favorites',
          method: 'POST',
          body: {
            'object_id': book,
            'favorite_type': type,
            'action': selected ? 'add' : 'remove',
            'group_id': 0,
          },
        );
        if (data is Map && data['success'] == false) {
          throw const FormatException('NovalPie 收藏操作失败');
        }
      });

  @override
  Future<List<String>> chapter(int book, int chapter) => _run((browser) async {
    if (_loginOpen) throw const FormatException('请先完成 NovalPie 登录');
    if (account.value == null) throw const FormatException('请在设置中登录 NovalPie');
    final path = '/book/$book/$chapter';
    await browser.loadRequest(page(path));
    final contents = await _poll(browser, '''
      (() => {
        if (location.origin !== "$origin" ||
            location.pathname !== ${jsonEncode(path)} ||
            document.readyState === 'loading') return false;
        const article = document.querySelector('article.reader-content');
        if (!article) return false;
        const item = article.querySelector('[data-chapter-id="$chapter"]');
        let blocks = item ? [item.children[1]] : [...article.querySelectorAll('.page-content')];
        if (!blocks.length) {
          blocks = [...article.children].filter(div =>
            div.matches('div') && !div.className && div.querySelector('p'));
        }
        const output = [];
        for (const block of blocks) {
          if (!block) continue;
          for (const p of block.querySelectorAll('p, img')) {
            if (p.tagName === 'IMG') {
              const src = p.currentSrc || p.src;
              if (src.startsWith('https://') && !src.includes('<!--image-->'))
                output.push('<!--image-->' + src + '<!--image-->');
            } else {
              const text = p.innerText.trim().replace(/\\n{2,}/g,'\\n');
              if (text) output.push(text);
            }
          }
        }
        return output.length ? JSON.stringify(output) : false;
      })()
    ''', timeout: const Duration(seconds: 25));
    return (contents as List).whereType<String>().toList(growable: false);
  });
}
