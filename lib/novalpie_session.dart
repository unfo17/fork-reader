import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'book_import_limits.dart';

typedef NovalPieChapterBody = ({String? heading, List<String> paragraphs});

abstract interface class NovalPieClient {
  Future<dynamic> get(String path, [Map<String, String>? query]);
  Future<void> favorite(int book, String type, bool selected);
  Future<NovalPieChapterBody> chapter(int book, int chapter);
}

class NovalPieSession implements NovalPieClient {
  NovalPieSession(this._prefs);

  static const _linked = 'novalpieSessionLinked';
  static const _savedAccount = 'novalpieAccountName';
  static const _signedOut = 'novalpieLocalSignOut';
  static const _vault = MethodChannel('org.mewx.wenku8/novalpie_session');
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
  DateTime? _lastVerified;
  Future<bool>? _restoring;
  bool _loginOpen = false;
  Object? _readerOwner;
  NovalPieEpubExport? _export;

  Future<WebViewController> _browser() => _view ??= _createBrowser();

  Future<WebViewController> _createBrowser({Uri? exportPage}) async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (next) {
          if (!next.isMainFrame) return NavigationDecision.navigate;
          return _onsite(next.url) &&
                  (exportPage == null ||
                      Uri.parse(next.url).path == exportPage.path)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ),
    );
    return controller;
  }

  Future<T> _run<T>(Future<T> Function(WebViewController) action) =>
      _enqueue(() async => action(await _browser()));

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  NovalPieEpubExport openEpubExport(Uri page) {
    if (!_onsite(page.toString()) ||
        !RegExp(r'^/book/\d+$').hasMatch(page.path)) {
      throw const FormatException('NovalPie 图书地址无效');
    }
    if (_loginOpen || account.value == null) {
      throw const FormatException('请在设置中登录 NovalPie');
    }
    if (_export != null) {
      throw const FormatException('NovalPie 已有 EPUB 下载任务');
    }
    if (_readerOwner != null) {
      throw const FormatException('请先返回 Reading 阅读器');
    }
    final export = NovalPieEpubExport._(this, page, ++_requestId);
    _export = export;
    export.browser = _run((browser) async {
      if (export._closed) throw const FormatException('下载已取消');
      if (!await _verify(browser)) {
        throw const FormatException('请在设置中登录 NovalPie');
      }
      return _createBrowser(exportPage: page);
    }).then(export._open);
    unawaited(
      export.browser.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    return export;
  }

  Future<bool> restore() async {
    if (_prefs.getBool(_linked) != true ||
        _prefs.getBool(_signedOut) == true ||
        _loginOpen ||
        _readerOwner != null) {
      return false;
    }
    if (_restoring case final pending?) return pending;
    final pending = _run((browser) async {
      if (_loginOpen || _readerOwner != null) return false;
      await _restoreBrowserToken(browser);
      return _verify(browser);
    }).catchError((Object _) => false);
    _restoring = pending;
    account.value ??= _prefs.getString(_savedAccount) ?? 'NovalPie';
    try {
      return await pending;
    } finally {
      _restoring = null;
    }
  }

  Future<WebViewController> openLogin() {
    if (_readerOwner != null) {
      return Future.error(const FormatException('NovalPie 官网页面正在使用'));
    }
    _loginOpen = true;
    return _run((browser) async {
      if (_prefs.getBool(_signedOut) == true) {
        if (!_onsite(await browser.currentUrl() ?? '')) {
          await browser.loadRequest(page('/'));
          await _poll(browser, '''
            location.origin === "$origin" ? 'true' : false
          ''');
        }
        await _clearBrowserToken(browser);
      }
      await browser.loadRequest(page('/login'));
      return browser;
    });
  }

  void closeLogin() => _loginOpen = false;

  Future<WebViewController> openReaderPage(Uri address, Object owner) async {
    if (!_onsite(address.toString()) ||
        !RegExp(r'^/book/\d+/\d+$').hasMatch(address.path)) {
      throw const FormatException('NovalPie 章节地址无效');
    }
    if (_loginOpen || _readerOwner != null) {
      throw const FormatException('NovalPie 官网页面正在使用');
    }
    _readerOwner = owner;
    try {
      return await _run((browser) async {
        if (_readerOwner == owner) await browser.loadRequest(address);
        return browser;
      });
    } catch (_) {
      closeReaderPage(owner);
      rethrow;
    }
  }

  void closeReaderPage(Object owner) {
    if (_readerOwner == owner) _readerOwner = null;
  }

  Future<bool> verify() => _run(_verify);

  Future<bool> _verify(WebViewController browser) async {
    if (!_loginOpen && _prefs.getBool(_signedOut) == true) return false;
    final data = await _request(browser, '/users/me', allowSignedOut: true);
    if (!_loginOpen && _prefs.getBool(_signedOut) == true) return false;
    if (data is! Map || data['success'] == false) return false;
    dynamic user = data['data'] ?? data['user'] ?? data;
    if (user is Map && user['user'] is Map) user = user['user'];
    if (user is! Map ||
        !const ['id', 'user_id', 'username'].any(user.containsKey)) {
      return false;
    }
    final display = user['username'] ?? user['nickname'] ?? user['name'];
    final name = display is String && display.isNotEmpty ? display : 'NovalPie';
    await _rememberBrowserToken(browser);
    if (_loginOpen) await _prefs.remove(_signedOut);
    if (_prefs.getBool(_signedOut) == true) return false;
    await _prefs.setString(_savedAccount, name);
    await _prefs.setBool(_linked, true);
    if (_prefs.getBool(_signedOut) == true) return false;
    _lastVerified = DateTime.now();
    account.value = name;
    return true;
  }

  Future<void> _clearAccount() async {
    _lastVerified = null;
    account.value = null;
    await _prefs.remove(_linked);
    await _prefs.remove(_savedAccount);
    await _writeVault(null);
  }

  static bool _validToken(String? token) =>
      token != null &&
      token.isNotEmpty &&
      token.length <= 16384 &&
      RegExp(r'^[A-Za-z0-9._~+/=-]+$').hasMatch(token);

  Future<void> _writeVault(String? token) async {
    try {
      await _vault.invokeMethod<void>('write', token);
    } on PlatformException {
      // Keep the website session usable while the device vault is unavailable.
    } on MissingPluginException {
      // The unit-test and desktop hosts do not register the mobile vault.
    }
  }

  Future<void> _rememberBrowserToken(WebViewController browser) async {
    try {
      final result = await browser.runJavaScriptReturningResult(r'''
        (() => {
          if (location.origin !== 'https://novalpie.cc') return 'null';
          const cookie = document.cookie.split('; ').find(v => v.startsWith('auth_token='));
          const token = cookie ? decodeURIComponent(cookie.slice(11))
              : (localStorage.getItem('auth_token') || sessionStorage.getItem('auth_token'));
          return JSON.stringify(token);
        })()
      ''');
      if (result is! String) return;
      final decoded = jsonDecode(result);
      final token = decoded is String && decoded.startsWith('"')
          ? jsonDecode(decoded)
          : decoded;
      if (token is String && _validToken(token)) await _writeVault(token);
    } on Exception {
      // The cookie and local storage can still supply the active session.
    }
  }

  Future<void> _restoreBrowserToken(WebViewController browser) async {
    String? token;
    try {
      token = await _vault.invokeMethod<String>('read');
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
    if (!_validToken(token)) return;
    await _ensureOrigin(browser);
    await browser.runJavaScript('''
      if (location.origin === "$origin" &&
          !document.cookie.split('; ').some(v => v.startsWith('auth_token=')) &&
          !localStorage.getItem('auth_token') && !sessionStorage.getItem('auth_token')) {
        localStorage.setItem('auth_token', ${jsonEncode(token)});
      }
    ''');
  }

  Future<void> _clearBrowserToken(WebViewController browser) =>
      browser.runJavaScript(r'''
      if (location.origin === 'https://novalpie.cc') {
        try { localStorage.removeItem('auth_token'); } catch (_) {}
        try { sessionStorage.removeItem('auth_token'); } catch (_) {}
        document.cookie = 'auth_token=; path=/; max-age=0; SameSite=Lax; Secure';
      }
    ''');

  Future<void> logout() async {
    await _prefs.setBool(_signedOut, true);
    account.value = null;
    await _enqueue(() async {
      await _clearAccount();
      WebViewController? browser;
      try {
        browser = await _browser();
        if (_onsite(await browser.currentUrl() ?? '')) {
          await _request(
            browser,
            '/sessions',
            method: 'DELETE',
            allowSignedOut: true,
          );
        }
      } catch (_) {
        // Local sign-out also works when the website cannot revoke its session.
      } finally {
        try {
          if (browser != null) await _clearBrowserToken(browser);
        } on Exception {
          // The next interactive login clears old website storage first.
        }
      }
    });
  }

  Future<dynamic> _poll(
    WebViewController browser,
    String script, {
    Duration timeout = const Duration(seconds: 18),
    Duration interval = const Duration(milliseconds: 150),
    bool Function()? cancelled,
  }) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < timeout) {
      if (cancelled?.call() == true) {
        throw const FormatException('NovalPie 下载已取消');
      }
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
      await Future<void>.delayed(interval);
    }
    throw const FormatException('NovalPie 响应超时，请检查网络后重试');
  }

  Future<void> _ensureOrigin(WebViewController browser) async {
    final onSite = _onsite(await browser.currentUrl() ?? '');
    if (!onSite) {
      if (_loginOpen) throw const FormatException('请等待官网登录页载入');
      if (_readerOwner != null) throw const FormatException('请先返回 Reading 阅读器');
      await browser.loadRequest(page('/'));
    }
    const ready =
        '''
      location.origin === "$origin" && document.readyState !== 'loading'
          ? 'true' : false
    ''';
    try {
      await _poll(browser, ready, timeout: const Duration(seconds: 6));
    } on FormatException {
      if (!onSite || _loginOpen || _readerOwner != null) {
        rethrow;
      }
      await browser.loadRequest(page('/'));
      await _poll(browser, ready);
    }
  }

  Future<dynamic> _request(
    WebViewController browser,
    String path, {
    Map<String, String>? query,
    Map<String, Object>? body,
    String method = 'GET',
    bool allowSignedOut = false,
  }) async {
    if (!_loginOpen &&
        method != 'DELETE' &&
        _prefs.getBool(_signedOut) == true) {
      throw const FormatException('请在设置中登录 NovalPie');
    }
    await _ensureOrigin(browser);
    final address = Uri(path: '/api$path', queryParameters: query).toString();
    final search = path == '/search';
    final id = ++_requestId;
    final request = jsonEncode({
      'address': address,
      'method': method,
      'body': body,
      'timeout': search ? 25000 : 5000,
      'deadline': search ? 35000 : 13500,
    });
    await browser.runJavaScript('''
      (async () => {
        if (location.origin !== "$origin") return;
        window.__readingNovalPieRequest = $id;
        window.__readingNovalPieResponse = null;
        const finish = result => {
          if (window.__readingNovalPieRequest === $id)
            window.__readingNovalPieResponse = JSON.stringify(result);
        };
        const request = $request;
        const read = store => {
          try { return window[store].getItem('auth_token'); }
          catch (_) { return null; }
        };
        const readToken = () => {
          try {
            const cookie = document.cookie.split('; ').find(v => v.startsWith('auth_token='));
            if (cookie) {
              try { return decodeURIComponent(cookie.slice(11)); }
              catch (_) { return cookie.slice(11); }
            }
          } catch (_) {}
          return read('localStorage') || read('sessionStorage');
        };
        const expiresSoon = token => {
          try {
            const encoded = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
            const info = JSON.parse(atob(encoded.padEnd(Math.ceil(encoded.length / 4) * 4, '=')));
            return Number.isFinite(info.exp) && info.exp * 1000 < Date.now() + 90000;
          } catch (_) { return false; }
        };
        const deadline = Date.now() + request.deadline;
        let token = readToken();
        const call = async (address, method, body) => {
          const budget = Math.min(deadline - Date.now(),
            address === request.address ? request.timeout : 5000);
          if (budget <= 0) return {status:0};
          const abort = new AbortController();
          const timer = setTimeout(() => abort.abort(), budget);
          try {
            const headers = {Accept:'application/json'};
            if (token) headers.Authorization = 'Bearer ' + token;
            if (body || method === 'POST') headers['Content-Type'] = 'application/json';
            const response = await fetch(address, {
              method, credentials:'same-origin', redirect:'manual', headers,
              signal:abort.signal, ...(body ? {body:JSON.stringify(body)} : {})
            });
            if (response.type === 'opaqueredirect') return {status:302};
            if (response.headers.get('cf-mitigated') === 'challenge')
              return {status:403, challenge:true};
            const json = response.headers.get('Content-Type')?.toLowerCase().includes('json');
            if (response.ok && response.status !== 204 && !json) return {status:0};
            const data = json ? await response.json() : null;
            return {status:response.status, data};
          } catch (_) {
            return {status:0};
          } finally {
            clearTimeout(timer);
          }
        };
        let renewal;
        const renew = async () => {
          renewal = await call('/api/sessions/refresh', 'POST');
          if (renewal.status < 200 || renewal.status >= 300 || renewal.data?.success === false) return false;
          const next = renewal.data?.token ?? renewal.data?.data?.token;
          if (typeof next === 'string' && next.length) {
            const preferred = !read('localStorage') && read('sessionStorage') ? 'sessionStorage' : 'localStorage';
            for (const store of [preferred, 'sessionStorage']) {
              try {
                window[store].setItem('auth_token', next);
                document.cookie = 'auth_token=; path=/; max-age=0; SameSite=Lax; Secure';
                break;
              } catch (_) {}
            }
            token = next;
            return true;
          }
          token = readToken();
          return true;
        };
        const retryable = status => [0, 408, 500, 502, 503, 504].includes(status);
        try {
          const canRenew = Boolean(token) && request.method !== 'DELETE';
          if (canRenew && expiresSoon(token)) await renew();
          const send = () => call(request.address, request.method, request.body);
          let result = await send();
          if (request.method === 'GET' && retryable(result.status)) {
            await new Promise(resolve => setTimeout(resolve, 350));
            result = await send();
          }
          if (result.status === 401 && canRenew && !renewal && await renew()) result = await send();
          if (result.status === 401 && request.method !== 'DELETE') {
            if (renewal && (retryable(renewal.status) || renewal.status === 429 || renewal.challenge)) {
              result = renewal;
            } else {
              // An endpoint can reject access without invalidating the account.
              const profile = request.address === '/api/users/me'
                  ? result : await call('/api/users/me', 'GET');
              result.signedOut = profile.status === 401;
            }
          }
          if (renewal?.status >= 200 && renewal?.status < 300) result.renewed = true;
          finish(result);
        } catch (_) {
          finish({status:0});
        }
      })();
    ''');
    final result =
        await _poll(browser, '''
      location.origin === "$origin" && window.__readingNovalPieRequest === $id
        ? (window.__readingNovalPieResponse || false) : false
    ''', timeout: search ? const Duration(seconds: 38) : const Duration(seconds: 18))
            as Map;
    final status = result['status'] as int;
    if (status == 401 && result['signedOut'] == true) {
      await _clearAccount();
      if (allowSignedOut) return null;
      throw const FormatException('NovalPie 登录已失效，请在设置中重新登录');
    }
    if (status == 401 && allowSignedOut && method == 'DELETE') return null;
    if (status < 200 || status >= 300) {
      throw FormatException(switch (status) {
        401 => 'NovalPie 暂时无法确认本次请求的权限，请稍后重试',
        403 => 'NovalPie 拒绝了请求，请检查账号权限或在官网登录页完成验证',
        429 => 'NovalPie 请求过于频繁，请稍后重试',
        _ => 'NovalPie 暂时无法提供内容，请稍后重试',
      });
    }
    if (result['renewed'] == true && _prefs.getBool(_signedOut) != true) {
      await _rememberBrowserToken(browser);
    }
    return result['data'];
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      _run((browser) => _request(browser, path, query: query));

  Future<void> postComment({
    required int book,
    required String content,
    int? chapter,
    int? replyTo,
  }) => _run((browser) async {
    if (account.value == null) throw const FormatException('请先登录 NovalPie');
    final result = await _request(
      browser,
      replyTo == null ? '/comments' : '/comments/$replyTo/replies',
      method: 'POST',
      body: {
        'content': content,
        if (replyTo == null) ...{
          'type': chapter == null ? 'book' : 'chapter',
          'book_id': book,
          if (chapter != null) 'chapter_id': chapter,
        },
      },
    );
    if (result is Map && result['success'] == false) {
      throw const FormatException('NovalPie 未能发表评论，请稍后重试');
    }
  });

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
  Future<NovalPieChapterBody> chapter(int book, int chapter) => _run((browser) async {
    if (_readerOwner != null) throw const FormatException('请先返回 Reading 阅读器');
    if (_loginOpen) throw const FormatException('请先完成 NovalPie 登录');
    if (account.value == null) throw const FormatException('请在设置中登录 NovalPie');
    final lastVerified = _lastVerified;
    if (lastVerified == null ||
        DateTime.now().difference(lastVerified) >= const Duration(minutes: 1)) {
      try {
        await _verify(browser);
      } on FormatException {
        // The official reader can still load while the profile API is down.
        if (account.value == null) rethrow;
      }
      if (account.value == null) {
        throw const FormatException('NovalPie 登录已失效，请在设置中重新登录');
      }
    }
    final path = '/book/$book/$chapter';
    await browser.loadRequest(page(path));
    final contents = await _poll(browser, '''
      (() => {
        if (location.origin !== "$origin" ||
            location.pathname !== ${jsonEncode(path)} ||
            document.readyState === 'loading') return false;
        const article = document.querySelector('article.reader-content');
        if (!article) return false;
        const item = article.querySelector(':scope > .chapter-item[data-chapter-id="$chapter"]');
        if (!item && article.querySelector(':scope > .chapter-item')) return false;
        const blocks = item ? [item.querySelector(':scope > .chapter-separator + div:not([class])')] :
          [...article.querySelectorAll(':scope > .page-container > .page-content, :scope > div:not([class])')];
        for (const block of blocks) {
          if (!block) continue;
          const notice = block.querySelector('.max-w-md > .text-red-600');
          const text = (notice?.innerText || block.innerText).trim();
          if (notice || text.startsWith('加载章节内容失败：'))
            return JSON.stringify({error:text});
        }
        const output = [];
        let line = '';
        const flush = () => {
          const text = line.trim();
          if (text) output.push(text);
          line = '';
        };
        const visit = node => {
          if (node.nodeType === Node.TEXT_NODE) {
            line += node.textContent.replace(/\\s+/g, ' ');
            return;
          }
          if (node.nodeType !== Node.ELEMENT_NODE ||
              node.matches('script, style, template, [hidden], [aria-hidden="true"], .loading-placeholder, .error-placeholder')) return;
          if (node.tagName === 'IMG') {
            const src = node.currentSrc || node.src;
            if (src.startsWith('https://') && !src.includes('<!--image-->')) {
              flush();
              output.push('<!--image-->' + src + '<!--image-->');
            }
            return;
          }
          if (node.tagName === 'BR') {
            flush();
            return;
          }
          const block = node.matches('p, div, section, blockquote, li, h1, h2, h3, h4, h5, h6');
          if (block) flush();
          for (const child of node.childNodes) visit(child);
          if (block) flush();
        };
        for (const block of blocks) {
          if (!block) continue;
          visit(block);
          flush();
        }
        if (!output.length) return false;
        const heading = item
          ? item.querySelector(':scope > .chapter-separator > h2')?.textContent || item.dataset.chapterTitle
          : document.querySelector('.reader-status-bar .status-chapter, .reader-status-bar-scroll .status-chapter')
              ?.textContent.trim().match(/^.*?章-"(.*)"(?: \\(\\d+\\/\\d+\\))?\$/)?.[1];
        return JSON.stringify({
          heading: heading?.replace(/\\s+/g, ' ').trim() || null,
          paragraphs: output
        });
      })()
    ''', timeout: const Duration(seconds: 25));
    final result = contents as Map;
    if (result['error'] case final String error) {
      throw FormatException(error);
    }
    return (
      heading: result['heading'] as String?,
      paragraphs: (result['paragraphs'] as List)
          .whereType<String>()
          .toList(growable: false),
    );
  });
}

typedef NovalPieEpubQuote = ({
  int balance,
  int cost,
  int minimum,
  bool available,
});

/// The official page calculates the quote and generates the EPUB in its own
/// browser. Reading shows the quote and submits the confirmed download once.
class NovalPieEpubExport {
  NovalPieEpubExport._(this._session, this.page, this._id);

  final NovalPieSession _session;
  final Uri page;
  final int _id;
  late final Future<WebViewController> browser;
  bool _closed = false;
  bool _submitted = false;
  int _loadStamp = 0;

  String get _onBook =>
      'location.origin === "${NovalPieSession.origin}" && '
      'location.pathname === ${jsonEncode(page.path)}';
  String get _onExport =>
      '($_onBook) && window.__readingNovalPieExport?.id === $_id';

  Future<WebViewController> _open(WebViewController view) async {
    if (_closed) return view;
    final stamp = ++_loadStamp;
    await view.runJavaScript('''
      if ($_onBook) {
        window.__readingNovalPieExport?.close();
        window.__readingNovalPiePreviousDocument = $stamp;
      }
    ''');
    await view.loadRequest(page);
    await _session._poll(view, '''
      $_onBook && window.__readingNovalPiePreviousDocument !== $stamp &&
        document.readyState !== 'loading' ? 'true' : false
    ''', cancelled: () => _closed);
    await view.runJavaScript('''
      (() => {
        if (!($_onBook)) return;
        const create = URL.createObjectURL;
        const revoke = URL.revokeObjectURL;
        const click = HTMLAnchorElement.prototype.click;
        let candidate;
        const job = {id: $_id};
        const createEpub = function(blob) {
          const url = create.call(this, blob);
          if (blob instanceof Blob && blob.type === 'application/epub+zip')
            candidate = {url, blob};
          return url;
        };
        const revokeEpub = function(url) {
          if (candidate?.url === url) candidate = undefined;
          return revoke.call(this, url);
        };
        const downloadEpub = function() {
          if ($_onExport && candidate?.url === this.href &&
              /[.]epub\$/i.test(this.download)) {
            job.blob ??= candidate.blob;
            job.filename ??= this.download;
            return;
          }
          return click.call(this);
        };
        job.close = () => {
          job.observer?.disconnect();
          if (URL.createObjectURL === createEpub) URL.createObjectURL = create;
          if (URL.revokeObjectURL === revokeEpub) URL.revokeObjectURL = revoke;
          if (HTMLAnchorElement.prototype.click === downloadEpub)
            HTMLAnchorElement.prototype.click = click;
          delete window.__readingNovalPieExport;
        };
        URL.createObjectURL = createEpub;
        URL.revokeObjectURL = revokeEpub;
        HTMLAnchorElement.prototype.click = downloadEpub;
        window.__readingNovalPieExport = job;

        let opened = false;
        let selected = false;
        const text = element => element?.textContent.normalize('NFKC').trim() ?? '';
        // The official modal is teleported to the body, outside book content.
        const panel = () => [...document.body.querySelectorAll(':scope > .fixed > .modal-panel')]
          .find(element => text(element.querySelector('h3')) === '下载');
        const select = () => {
          if (!($_onExport) || selected) return;
          if (!opened) {
            const download = document.querySelector('button[title="下载 TXT / EPUB"]:not(:disabled)');
            if (!download) return;
            opened = true;
            download.click();
          }
          const label = [...(panel()?.querySelectorAll('button:not(:disabled) span') ?? [])]
            .find(span => text(span) === 'EPUB');
          if (label) {
            selected = true;
            job.observer.disconnect();
            label.closest('button').click();
          }
        };
        const number = value => {
          const match = value.match(/^[0-9]+/);
          return match ? Number(match[0]) : null;
        };
        job.quote = () => {
          if (!selected) return null;
          const dialog = panel();
          if (!dialog) return null;
          const total = [...dialog.querySelectorAll('span')].find(span => text(span) === '本次合计');
          const cost = number(text(total?.nextElementSibling));
          const rows = [...dialog.querySelectorAll('div')].filter(row => !row.firstElementChild);
          const balanceRow = rows.find(row => text(row).startsWith('当前积分:'));
          const minimumRow = rows.find(row => text(row).startsWith('需满足最低积分:'));
          const balance = number(text(balanceRow).split(':')[1]?.trim() ?? '');
          const minimum = number(text(minimumRow).split(':')[1]?.trim() ?? '') ?? 0;
          if (!Number.isSafeInteger(cost) || !Number.isSafeInteger(balance) ||
              !Number.isSafeInteger(minimum)) return null;
          const label = cost > 0 ? '支付' + cost + '积分并下载' : '开始下载';
          const button = [...dialog.querySelectorAll('button')]
            .find(button => text(button).replace(/\\s+/g, '') === label);
          return button ? {
            balance, cost, minimum,
            available: !button.disabled && balance >= Math.max(cost, minimum), button
          } : null;
        };
        job.submit = expected => {
          const current = job.quote();
          if (job.submitted || !current?.available ||
              current.balance !== expected.balance || current.cost !== expected.cost ||
              current.minimum !== expected.minimum) return false;
          job.submitted = true;
          current.button.click();
          return true;
        };
        job.failure = () => job.submitted &&
          [...(panel()?.querySelectorAll('div') ?? [])].some(div =>
            !div.firstElementChild && text(div).startsWith('失败:'));
        job.observer = new MutationObserver(select);
        job.observer.observe(document.body, {childList:true, subtree:true, attributes:true});
        select();
      })();
    ''');
    await _session._poll(
      view,
      "$_onExport ? 'true' : false",
      cancelled: () => _closed,
    );
    return view;
  }

  Future<NovalPieEpubQuote> quote() async {
    final view = await browser;
    final data =
        await _session._poll(view, '''
      (() => {
        if (!($_onExport)) return false;
        const current = window.__readingNovalPieExport.quote();
        if (!current) return document.querySelector('button[title="此书籍不允许下载"]')
          ? JSON.stringify({blocked:true}) : false;
        const {balance, cost, minimum, available} = current;
        return JSON.stringify({balance, cost, minimum, available});
      })()
    ''', cancelled: () => _closed)
            as Map;
    if (data['blocked'] == true) throw const FormatException('官网当前不允许下载本书');
    return (
      balance: data['balance'] as int,
      cost: data['cost'] as int,
      minimum: data['minimum'] as int,
      available: data['available'] == true,
    );
  }

  /// A changed balance or price needs a new confirmation, without a charge.
  Future<NovalPieEpubQuote?> confirm(NovalPieEpubQuote approved) async {
    if (_submitted ||
        _closed ||
        _session.account.value == null ||
        !approved.available) {
      throw const FormatException('当前无法下载 EPUB');
    }
    final view = await browser;
    await _open(view);
    final current = await quote();
    if (current != approved) return current;
    if (_session.account.value == null ||
        _session._prefs.getBool(NovalPieSession._signedOut) == true ||
        _closed) {
      throw const FormatException('请先在设置中登录 NovalPie');
    }
    final expected = jsonEncode({
      'balance': approved.balance,
      'cost': approved.cost,
      'minimum': approved.minimum,
    });
    final Object accepted;
    try {
      accepted = await view
          .runJavaScriptReturningResult('''
        (() => ($_onExport) && window.__readingNovalPieExport.submit($expected))()
      ''')
          .timeout(const Duration(seconds: 5));
    } on Exception {
      throw const FormatException('无法确认官网是否已开始下载，请先核对积分记录');
    }
    _submitted = accepted == true || accepted == 'true';
    if (!_submitted) return quote();
    return null;
  }

  Future<({String name, int length})?> waitForFile() async {
    final view = await browser;
    final waiting = Stopwatch()..start();
    while (!_closed && waiting.elapsed < const Duration(minutes: 15)) {
      final result = await _session._poll(view, '''
        (() => {
          if (!($_onExport)) return false;
          const job = window.__readingNovalPieExport;
          return JSON.stringify(job.blob ? {name:job.filename,length:job.blob.size} :
            (job.failure() ? {failed:true} : null));
        })()
      ''', cancelled: () => _closed);
      if (result is Map && result['failed'] == true) {
        throw const FormatException('官网未完成下载，请先核对积分记录');
      }
      if (result is Map &&
          result['name'] is String &&
          result['length'] is int) {
        final length = result['length'] as int;
        if (length > maxLocalEpubBytes) {
          throw FormatException(localBookSizeMessage('book.epub'));
        }
        if (length < 4) throw const FormatException('官网返回的 EPUB 不完整');
        final name = (result['name'] as String)
            .split(RegExp(r'[/\\]'))
            .last
            .replaceAll(RegExp(r'[\x00-\x1f]'), '')
            .trim();
        return (
          name: name.length > 5 && name.toLowerCase().endsWith('.epub')
              ? name
              : 'NovalPie.epub',
          length: length,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!_closed) throw const FormatException('等待 EPUB 超时，请先核对官网积分记录');
    return null;
  }

  Future<void> writeFile(File file, int length) async {
    final view = await browser;
    final output = await file.open(mode: FileMode.write);
    const chunkSize = 192 * 1024;
    try {
      for (var offset = 0; offset < length; offset += chunkSize) {
        if (_closed) throw const FormatException('NovalPie 下载已取消');
        final end = (offset + chunkSize).clamp(0, length);
        await view.runJavaScript('''
          (() => {
            if (!($_onExport)) return;
            const job = window.__readingNovalPieExport;
            job.chunk = null;
            const reader = new FileReader();
            reader.onload = () => {
              job.chunk = JSON.stringify({offset:$offset,
                data:reader.result.split(',')[1]});
            };
            reader.readAsDataURL(job.blob.slice($offset, $end));
          })();
        ''');
        final chunk = await _session._poll(
          view,
          '''
          $_onExport ? (window.__readingNovalPieExport.chunk || false) : false
        ''',
          interval: const Duration(milliseconds: 16),
          cancelled: () => _closed,
        );
        if (chunk is! Map ||
            chunk['offset'] != offset ||
            chunk['data'] is! String) {
          throw const FormatException('官网返回的 EPUB 不完整');
        }
        final bytes = base64Decode(chunk['data'] as String);
        if (bytes.length != end - offset ||
            (offset == 0 &&
                (bytes[0] != 0x50 ||
                    bytes[1] != 0x4b ||
                    bytes[2] != 3 ||
                    bytes[3] != 4))) {
          throw const FormatException('官网返回的文件不是有效的 EPUB');
        }
        await output.writeFrom(bytes);
      }
    } finally {
      await output.close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      final view = await browser;
      await view
          .runJavaScript('''
        if ($_onExport) window.__readingNovalPieExport.close();
      ''')
          .timeout(const Duration(seconds: 3));
    } on Exception {
      // Navigating away already removes the export hooks.
    } finally {
      if (_session._export == this) _session._export = null;
    }
  }
}
