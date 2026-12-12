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

  bool _submittingReview = false;

  // A separate page keeps the site's own editor, form state and verification
  // intact. Only read-only probes may run more than once.
  Future<void> submitReview(
    Uri page,
    Map rule,
    String content,
    int? reply,
    String name,
    bool Function() installed,
  ) async {
    if (_submittingReview) throw const FormatException('已有评论正在发送');
    if (!_onsite('$page') || name.isEmpty || spec.json)
      throw const FormatException('请检查书源登录状态');
    _submittingReview = true;
    WebViewController? view;
    var attempted = false;
    try {
      final browser = view = await _createBrowser(page);
      final args = {
        'url': page.toString(),
        'account': spec.account,
        'name': name,
        'rule': rule,
        'reply': reply,
      };
      String script(String op, [Map extra = const {}]) =>
          '($_reviewDom)(${jsonEncode({...args, ...extra, 'op': op})})';
      void check() {
        if (!installed() || account.value != name)
          throw const FormatException('书源或账户已更改，请重新打开评论区');
      }

      Future<String> once(String op, [Map extra = const {}]) async {
        check();
        final result = await browser
            .runJavaScriptReturningResult(script(op, extra))
            .timeout(const Duration(seconds: 4));
        final text = result.toString();
        return text.startsWith('"') ? jsonDecode(text) as String : text;
      }

      await _poll(browser, script('ready'));
      final before = jsonDecode(await once('prepare'));
      if (before is! Map || before['ids'] == null)
        throw const FormatException('请检查官网登录状态和回复目标');
      await _poll(browser, script('editor', before));
      attempted = true;
      final sent = await once('send', {...before, 'content': content});
      if (sent != 'submitted') throw const FormatException('未能确认官网表单，请刷新评论区');
      await _poll(browser, script('confirm', {...before, 'content': content}));
    } on Exception {
      if (attempted)
        throw const FormatException('尚未确认发送结果，草稿已保留。请先刷新评论区核对，避免重复发送');
      throw const FormatException('未发送。请检查网页登录状态、评论权限及回复目标，或更新书源');
    } finally {
      _submittingReview = false;
      try {
        await view?.loadHtmlString('<html></html>');
      } on Exception {
        // The transient browser may already have closed.
      }
    }
  }

  static const _reviewDom = r'''
    a => {
      const d = document, r = a.rule, replying = a.reply != null;
      const cfg = r.nativeForm[replying ? 'reply' : 'publish'];
      const expected = new URL(a.url);
      if (location.origin !== expected.origin || location.pathname !== expected.pathname ||
          location.search !== expected.search || d.readyState !== 'complete') return false;
      const one = (root, selector) => {
        const found = root.querySelectorAll(selector);
        return found.length === 1 ? found[0] : null;
      };
      const rows = Array.from(d.querySelectorAll(r.items));
      const clean = t => (t || '').replace(/\s+/g,'');
      const text = (row, selector) => row.querySelector(selector)?.textContent?.trim();
      if (a.op === 'ready') return d.querySelector(a.account) ? 'ready' : false;
      if (text(d,a.account) !== a.name) return false;
      if (a.op === 'confirm') {
        const previous = new Set(a.ids);
        return rows.some(row => row.id && !previous.has(row.id) &&
          text(row,r.user) === a.name &&
          clean(text(row,r.content)) === clean(a.content)) ? 'confirmed' : false;
      }
      if (a.op === 'prepare') {
        const ids = rows.map(row => row.id);
        if (!replying) return JSON.stringify({ids});
        const matches = rows.filter(row => row.id === r.replyPrefix + a.reply);
        const trigger = matches.length === 1 && one(matches[0],cfg.trigger);
        if (!trigger || (trigger.getAttribute('href') || '').replace(/^#.*$/,'') ||
            trigger.form) return false;
        const target = trigger.getAttribute(cfg.attribute);
        if (!target) return false;
        trigger.click();
        return JSON.stringify({ids,target});
      }
      const form = one(d,cfg.form);
      if (!form || form.tagName !== 'FORM' || form.method !== 'post' ||
          new URL(form.action).origin !== location.origin) return false;
      if (replying && one(form,cfg.target)?.value !== a.target) return false;
      const editor = one(form,cfg.editor), button = one(form,cfg.submit);
      const mirror = cfg.mirror && one(form,cfg.mirror);
      if (!editor || !button || button.disabled || (cfg.mirror && !mirror) ||
          (button.getAttribute('href') || '').replace(/^#.*$/,'') ||
          button.hasAttribute('formaction') || (button.form && button.form !== form) ||
          !(editor.isContentEditable || editor.tagName === 'TEXTAREA') ||
          editor.disabled || editor.readOnly) return false;
      if (a.op === 'editor') return 'ready';
      if (a.op !== 'send') return false;
      if (editor.isContentEditable) {
        editor.replaceChildren();
        a.content.split(/\r?\n/).forEach((line,i) => {
          if (i) editor.append(d.createElement('br'));
          editor.append(d.createTextNode(line));
        });
      } else editor.value = a.content;
      editor.dispatchEvent(new Event('input',{bubbles:true}));
      if (mirror) mirror.value = editor.isContentEditable ? editor.innerHTML : editor.value;
      button.click();
      return 'submitted';
    }
  ''';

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
