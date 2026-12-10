import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'book_import_limits.dart';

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
  Object? _readerOwner;
  NovalPieEpubExport? _export;

  Future<WebViewController> _browser() => _view ??= () async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (next) {
          if (!next.isMainFrame) return NavigationDecision.navigate;
          final export = _export;
          return _onsite(next.url) &&
                  (export == null ||
                      Uri.parse(next.url).path == export.page.path)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ),
    );
    return controller;
  }();

  Future<T> _run<T>(Future<T> Function(WebViewController) action) {
    final next = _queue.then((_) async => action(await _browser()));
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
    if (_export != null || _readerOwner != null) {
      throw const FormatException('NovalPie 官网页面正在使用');
    }
    final export = NovalPieEpubExport._(this, page, ++_requestId);
    _export = export;
    export.browser = _run(export._open);
    return export;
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
    if (_export != null || _readerOwner != null) {
      return Future.error(const FormatException('NovalPie 官网页面正在使用'));
    }
    _loginOpen = true;
    return _run((browser) async {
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
    if (_export != null || _loginOpen || _readerOwner != null) {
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
    if (_export != null) throw const FormatException('NovalPie 正在下载');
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
    if (_export != null) throw const FormatException('NovalPie 正在下载');
    if (_readerOwner != null) throw const FormatException('请先返回 Reading 阅读器');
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
        const item = article.querySelector('.chapter-item[data-chapter-id="$chapter"]');
        const blocks = item ? [item.children[1]] :
          [...article.querySelectorAll('.page-content'), ...article.querySelectorAll(':scope > div:not([class])')];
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
              node.matches('script, style, template, [hidden], [aria-hidden="true"], .error-placeholder')) return;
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
        return output.length ? JSON.stringify(output) : false;
      })()
    ''', timeout: const Duration(seconds: 25));
    if (contents is Map && contents['error'] is String) {
      throw FormatException(contents['error'] as String);
    }
    return (contents as List).whereType<String>().toList(growable: false);
  });
}

/// Transfers the website's completed EPUB in bounded chunks. The website
/// handles export availability, confirmation, and generation in its own UI.
class NovalPieEpubExport {
  NovalPieEpubExport._(this._session, this.page, this._id);

  final NovalPieSession _session;
  final Uri page;
  final int _id;
  late final Future<WebViewController> browser;
  bool _closed = false;

  String get _onBook =>
      'location.origin === "${NovalPieSession.origin}" && '
      'location.pathname === ${jsonEncode(page.path)}';
  String get _onExport =>
      '($_onBook) && window.__readingNovalPieExport?.id === $_id';

  Future<WebViewController> _open(WebViewController view) async {
    if (_closed) return view;
    await view.loadRequest(page);
    await _session._poll(view, '''
      $_onBook && document.readyState !== 'loading' ? 'true' : false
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

        // Open the site's options, then preselect EPUB. Confirmation stays
        // with the user, including any payment or points the site displays.
        let opened = false;
        const select = () => {
          if (!($_onExport)) return;
          if (!opened) {
            const download = [...document.querySelectorAll(
              'button[title="下载 TXT / EPUB"]:not(:disabled)'
            )].find(button => button.getClientRects().length);
            if (!download) return;
            opened = true;
            download.click();
          }
          const label = [...document.querySelectorAll('button:not(:disabled) span')]
            .find(span => span.textContent.trim() === 'EPUB' && span.getClientRects().length);
          if (label) {
            job.observer.disconnect();
            label.closest('button').click();
          }
        };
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

  Future<({String name, int length})?> waitForFile() async {
    final view = await browser;
    while (!_closed) {
      final result = await _session._poll(view, '''
        $_onExport ? JSON.stringify(window.__readingNovalPieExport.blob
          ? {name:window.__readingNovalPieExport.filename,
             length:window.__readingNovalPieExport.blob.size} : null) : false
      ''', cancelled: () => _closed);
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
      await _session._run(
        (view) => view
            .runJavaScript('''
        if ($_onExport) window.__readingNovalPieExport.close();
      ''')
            .timeout(const Duration(seconds: 3)),
      );
    } on Exception {
      // Navigating away already removes the export hooks.
    } finally {
      if (_session._export == this) _session._export = null;
    }
  }
}
