import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'source_extensions.dart';
import 'source_driver.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'book_search.dart';
import 'catalog.dart';
import 'legacy_wenku_repository.dart';
import 'novalpie_repository.dart';
import 'novalpie_session.dart';
import 'novelia_session.dart';
import 'reader_rich_content.dart';
import 'tag_catalogue.dart';
import 'wenku_reviews.dart';

typedef SourceSection = ({String id, String section});

enum AutoNovelCatalogue {
  web('网络小说'),
  wenku('文库小说'),
  syosetuRank('成为小说家吧榜单'),
  kakuyomuRank('Kakuyomu 榜单'),
  webFavorites('网络小说收藏'),
  wenkuFavorites('文库小说收藏'),
  novalPie('NovalPie 书目'),
  novalPieFavorites('NovalPie 收藏');

  const AutoNovelCatalogue(this.label);
  final String label;
  bool get isWeb => this != wenku && this != wenkuFavorites;
  bool get isFavorites => this == webFavorites || this == wenkuFavorites;
  bool get isNovalPie => this == novalPie || this == novalPieFavorites;
  String? get rankProvider => switch (this) {
    syosetuRank => 'syosetu',
    kakuyomuRank => 'kakuyomu',
    _ => null,
  };
}

typedef _BookKey = ({String provider, String id});
typedef AutoNovelDownload = ({String label, String filename, Uri uri});
typedef AutoNovelFolder = ({String id, String title});

enum AutoNovelTranslator {
  sakura('Sakura'),
  gpt('GPT'),
  youdao('有道');

  const AutoNovelTranslator(this.label);
  final String label;
}

enum AutoNovelEpubLanguage {
  chinese('中文'),
  chineseJapanese('中文在前'),
  japaneseChinese('日文在前'),
  japanese('日文原文');

  const AutoNovelEpubLanguage(this.label);
  final String label;
}

/// AutoNovel's catalogues, chapters and generated files use the same
/// endpoints as the official site. Legacy IDs retain their original source.
class AutoNovelRepository extends NovelRepository {
  AutoNovelRepository(
    this._preferences, {
    Uri? endpoint,
    NoveliaSession? session,
    this.novalPieSession,
  }) : session = session ?? NoveliaSession(),
       _endpoint = endpoint ?? Uri.https('n.novelia.cc'),
       extensions = SourceExtensions(_preferences) {
    for (final value
        in _preferences.getStringList(_savedBooks) ?? const <String>[]) {
      final parts = value.split(' ');
      if (parts.length != 3) continue;
      final id = int.tryParse(parts[0]);
      if (id == null || id < _idStart || id >= _idEnd) continue;
      final key = (provider: parts[1], id: parts[2]);
      _keys[id] = key;
      _ids[key] = id;
      _pinned.add(id);
    }
    this.session.configuration = () =>
        extensions.managed(ReadingSourceConnector.novelia)?.driver;
    novalPieSession?.configuration = () =>
        extensions.managed(ReadingSourceConnector.novalPie)?.driver;
    this.session.account.addListener(_updateDiscoveryAccount);
    novalPieSession?.account.addListener(_updateDiscoveryAccount);
    _activeSources = _managedSources();
    extensions.addListener(_extensionsChanged);
    _updateDiscoveryAccount();
  }

  static const _savedBooks = 'autoNovelBookKeys';
  static const _idStart = 0x40000000;
  static const _idEnd = 0x60000000;
  static const _bilingualChapterRevision = 'auto-novel-reader-v1';
  static const chapterRevision = 'auto-novel-reader-v3';
  static const _legacy = LegacyWenkuRepository();
  SourceDriver get _driver =>
      extensions.managed(ReadingSourceConnector.novelia)?.driver ??
      (throw const FormatException('请先安装或更新机翻机器人书源'));
  List<String> get _translators => _driver.value('translators').split(',');
  static final _forum = Uri.https('forum.novelia.cc');
  final SharedPreferences _preferences;
  final Uri _endpoint;
  final NoveliaSession session;
  final NovalPieSession? novalPieSession;
  final SourceExtensions extensions;
  late final NovalPieRepository? _novalPie = switch (novalPieSession) {
    final value? => NovalPieRepository(
      value,
      configuration: () =>
          extensions.managed(ReadingSourceConnector.novalPie)?.driver,
    ),
    null => null,
  };
  NovalPieRepository? get novalPie =>
      connectorInstalled(ReadingSourceConnector.novalPie) ? _novalPie : null;
  final discoveryAccount = ValueNotifier<String?>(null);
  late Map<ReadingSourceConnector, InstalledSourceExtension> _activeSources;
  Map<ReadingSourceConnector, InstalledSourceExtension> _managedSources() => {
    for (final connector in ReadingSourceConnector.values.where(
      connectorInstalled,
    ))
      connector: extensions.managed(connector)!,
  };
  bool connectorInstalled(ReadingSourceConnector connector) =>
      extensions.managed(connector) != null &&
      (connector != ReadingSourceConnector.novalPie || novalPieSession != null);
  bool get hasNovelia =>
      connectorInstalled(ReadingSourceConnector.novelia) &&
      session.account.value != null;
  bool get hasNovalPie =>
      connectorInstalled(ReadingSourceConnector.novalPie) &&
      novalPieSession?.account.value != null;
  Iterable<AutoNovelCatalogue> get catalogues sync* {
    final novelia = hasNovelia
        ? extensions.managed(ReadingSourceConnector.novelia)!.catalogues
        : const <String>{};
    final pie = hasNovalPie
        ? extensions.managed(ReadingSourceConnector.novalPie)!.catalogues
        : const <String>{};
    yield* AutoNovelCatalogue.values.where(
      (value) => (value.isNovalPie ? pie : novelia).contains(value.name),
    );
  }

  Iterable<InstalledSourceExtension> get standaloneSources =>
      extensions.installed.where((source) => source.connector == null);

  Iterable<InstalledSourceExtension> get browsableExtensions =>
      standaloneSources.where(
        (source) =>
            !source.requiresLogin ||
            extensions.webAccountFor(source.id)?.account.value != null,
      );

  bool get hasBrowsableSources =>
      catalogues.isNotEmpty || browsableExtensions.isNotEmpty;

  String? get selectedSection => switch (_selection.value) {
    SourceSection key => key.section,
    _ => null,
  };
  InstalledSourceExtension? get selectedExtension => switch (_selection.value) {
    SourceSection key => extensions.installedById(key.id),
    String id => extensions.installedById(id),
    _ => null,
  };

  bool _available(SourceSection key) {
    if (!browsableExtensions.any((source) => source.id == key.id)) return false;
    final group = extensions.installedById(key.id)?.sections[key.section];
    return group != null &&
        (!group.requiresLogin ||
            extensions.webAccountFor(key.id)?.account.value != null);
  }

  Iterable<({String name, Map<Object, String> options})>
  get discoveryGroups sync* {
    for (final source in extensions.installed) {
      final connector = source.connector;
      if (connector != null && !connectorInstalled(connector)) continue;
      final choices = <Object, String>{};
      if (connector != null) {
        for (final type in catalogues) {
          if (source.catalogues.contains(type.name)) choices[type] = type.label;
        }
        if (choices.isEmpty) choices[source] = '登录';
      } else {
        if (source.requiresLogin &&
            extensions.webAccountFor(source.id)?.account.value == null) {
          choices[source] = '登录';
          yield (name: source.name, options: choices);
          continue;
        }
        choices[source.id] = source.name;
        for (final name in source.sections.keys) {
          final key = (id: source.id, section: name);
          if (_available(key)) choices[key] = name;
        }
        final session = extensions.webAccountFor(source.id);
        if (session != null && session.account.value == null)
          choices[source] = '登录';
      }
      yield (name: source.name, options: choices);
    }
  }

  Map<Object, String> get searchSources => {
    if (hasNovelia) ...{
      AutoNovelCatalogue.web: '机翻机器人 · 网络小说',
      AutoNovelCatalogue.wenku: '机翻机器人 · 文库小说',
    },
    if (hasNovalPie) AutoNovelCatalogue.novalPie: 'NovalPie',
    for (final source in browsableExtensions) source.id: source.name,
  };

  Object get searchSource =>
      selectedExtension?.id ??
      (catalogue.isNovalPie
          ? AutoNovelCatalogue.novalPie
          : catalogue.isWeb
          ? AutoNovelCatalogue.web
          : AutoNovelCatalogue.wenku);

  bool selectDiscoverySource(Object source) {
    if (source is SourceSection && _available(source)) {
      _selection.value = source;
      return true;
    }
    if (source is AutoNovelCatalogue && catalogues.contains(source)) {
      catalogue = source;
      return true;
    }
    if (source is String &&
        browsableExtensions.any((entry) => entry.id == source)) {
      _selection.value = source;
      return true;
    }
    return false;
  }

  bool _restoringSessions = false;
  Future<void> restoreInstalledSessions() async {
    _restoringSessions = true;
    try {
      await extensions.upgradeLegacyConnectors();
    } finally {
      _restoringSessions = false;
    }
    await Future.wait<void>([
      extensions.restoreWebAccounts(),
      if (connectorInstalled(ReadingSourceConnector.novelia)) session.restore(),
      if (connectorInstalled(ReadingSourceConnector.novalPie))
        novalPieSession!.restore().then<void>((_) {}),
    ]);
  }

  void _extensionsChanged() {
    final previous = _activeSources;
    _activeSources = _managedSources();
    const novelia = ReadingSourceConnector.novelia;
    const pie = ReadingSourceConnector.novalPie;
    if (!identical(previous[novelia], _activeSources[novelia])) {
      _metadata.clear();
      _chapters.clear();
    }
    if (!identical(previous[pie], _activeSources[pie])) {
      _novalPie?.clearCatalogueCache();
    }
    if (previous.containsKey(novelia) && !_activeSources.containsKey(novelia)) {
      session.suspend();
    }
    if (!_restoringSessions &&
        previous[novelia] == null &&
        _activeSources[novelia] != null) {
      unawaited(session.restore());
    }
    if (!_restoringSessions &&
        previous[pie] == null &&
        _activeSources[pie] != null) {
      unawaited(novalPieSession!.restore());
    }
    _updateDiscoveryAccount();
  }

  void _updateDiscoveryAccount() {
    if (_selection.value case SourceSection key when !_available(key)) {
      _selection.value = key.id;
    }
    if (selectedExtension case final selected?
        when selected.requiresLogin &&
            extensions.webAccountFor(selected.id)?.account.value == null) {
      _selection.value = catalogue;
    }
    if (selectedExtension == null &&
        (_selection.value is String || !catalogues.contains(catalogue))) {
      catalogue = hasNovalPie
          ? AutoNovelCatalogue.novalPie
          : AutoNovelCatalogue.web;
      if (catalogues.isEmpty) {
        if (browsableExtensions.firstOrNull case final source?) {
          _selection.value = source.id;
        }
      }
      favoredFolder = 'all';
    }
    final visible = [
      ...catalogues.map((value) => value.name),
      ...standaloneSources.map(
        (source) =>
            '${source.id}:${source.version}:${extensions.webAccountFor(source.id)?.account.value}',
      ),
    ].join(',');
    discoveryAccount.value = visible.isNotEmpty
        ? visible
        : extensions.installed.isEmpty
        ? null
        : 'extensions';
  }

  String rankPeriod = '每周';
  String favoredFolder = 'all';
  int wenkuLevel = 0;
  List<AutoNovelTranslator> get downloadPriority {
    final saved =
        _preferences.getStringList('autoNovelEpubPriority') ?? const [];
    final enabled = {
      for (final name in saved)
        ...AutoNovelTranslator.values.where(
          (translator) => translator.name == name,
        ),
    };
    return enabled.isEmpty ? AutoNovelTranslator.values : enabled.toList();
  }

  Future<void> saveDownloadPriority(
    List<AutoNovelTranslator> translators,
  ) async {
    await _preferences.setStringList(
      'autoNovelEpubPriority',
      translators.map((it) => it.name).toList(),
    );
  }

  final _keys = <int, _BookKey>{};
  final _ids = <_BookKey, int>{};
  final _pinned = <int>{};
  final _metadata = <int, Map<String, dynamic>>{};
  final _chapters = <int, Map<int, String>>{};
  final _selection = ValueNotifier<Object>(AutoNovelCatalogue.web);
  ValueListenable<Object> get catalogueChanges => _selection;
  Object get discoverySource => _selection.value;
  var _catalogue = AutoNovelCatalogue.web;
  AutoNovelCatalogue get catalogue => _catalogue;
  set catalogue(AutoNovelCatalogue value) {
    _catalogue = value;
    _selection.value = value;
  }

  Set<String> blockedTags = const {};

  static bool isBookId(int id) => id >= _idStart && id < _idEnd;
  bool owns(int id) =>
      connectorInstalled(ReadingSourceConnector.novelia) &&
      _keys.containsKey(id);
  String? favoriteFolder(int id) {
    if (!connectorInstalled(ReadingSourceConnector.novelia)) return null;
    final folder = _text(_metadata[id]?[_driver.value('favoredField')]);
    return folder.isEmpty ? null : folder;
  }

  Future<List<AutoNovelFolder>> favoriteFolders({required bool wenku}) async {
    final data = await _json('folders');
    return [
      for (final row in _array(
        _driver.read(data, wenku ? 'wenkuFolders' : 'webFolders'),
      ).whereType<Map>())
        if (_text(row['id']).isNotEmpty)
          (id: _text(row['id']), title: _text(row['title'])),
    ];
  }

  Future<void> setFavorite(int id, String? folder) async {
    final key = _keys[id]!;
    final current = favoriteFolder(id);
    if (current == folder) return;
    final wenku = isWenku(id);
    await _request<void>(
      _uri(
        wenku ? 'wenkuFavorite' : 'webFavorite',
        arguments: {
          'folder': folder ?? current!,
          'provider': key.provider,
          'book': key.id,
        },
      ),
      (response) => response.drain<void>().timeout(const Duration(seconds: 15)),
      method: folder == null ? 'DELETE' : 'PUT',
      authenticated: true,
    );
    _metadata[id]?[_driver.value('favoredField')] = folder;
  }

  bool isWenku(int id) => _keys[id]?.provider == 'wenku';
  List<NovelSort> get sorts => [
    NovelSort.lastUpdate,
    if (selectedExtension == null &&
        catalogue == AutoNovelCatalogue.novalPie) ...[
      NovelSort.postDate,
      NovelSort.allVisit,
      NovelSort.goodNum,
    ],
    if (selectedExtension == null && catalogue == AutoNovelCatalogue.web) ...[
      NovelSort.allVisit,
      NovelSort.fullFlag,
    ],
  ];

  static int _fingerprint(String text) {
    final bytes = sha256.convert(utf8.encode(text)).bytes;
    return (bytes[0] & 0x7f) << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3];
  }

  int _bookId(_BookKey key) => _ids.putIfAbsent(key, () {
    var id =
        _idStart +
        _fingerprint('${key.provider}/${key.id}') % (_idEnd - _idStart);
    while (_keys.containsKey(id)) {
      id = id + 1 == _idEnd ? _idStart : id + 1;
    }
    _keys[id] = key;
    return id;
  });

  Future<void> _remember(int id) async {
    if (!_pinned.add(id)) return;
    try {
      if (!await _preferences.setStringList(_savedBooks, [
        for (final id in _pinned)
          if (_keys[id] case final key?) '$id ${key.provider} ${key.id}',
      ])) {
        throw const FormatException('书籍来源保存失败');
      }
    } catch (_) {
      _pinned.remove(id);
      rethrow;
    }
  }

  Uri _uri(
    String route, {
    Map<String, Object> arguments = const {},
    Map<String, dynamic>? query,
  }) => _endpoint
      .resolve(_driver.route(route, arguments))
      .replace(
        queryParameters: query == null
            ? null
            : _driver.parameters(route, query),
      );

  Map<String, Object> _bookArguments(_BookKey key) => {
    'provider': key.provider,
    'book': key.id,
  };

  Uri sitePage(int id) {
    final key = _keys[id]!;
    return _uri(
      isWenku(id) ? 'wenkuBook' : 'webBook',
      arguments: _bookArguments(key),
    );
  }

  Future<T> _request<T>(
    Uri uri,
    Future<T> Function(HttpClientResponse response) read, {
    String method = 'GET',
    bool authenticated = false,
    Uri? authority,
    Map<String, Object>? body,
  }) async {
    if (!connectorInstalled(ReadingSourceConnector.novelia)) {
      throw const FormatException('请先安装机翻机器人书源');
    }
    final origin = (authority ?? _endpoint).origin;
    if (uri.origin != origin || uri.userInfo.isNotEmpty) {
      throw const FormatException('机翻机器人请求地址无效');
    }
    var token = await session.tokenForRequest();
    if (authenticated && token == null) {
      throw const FormatException('请先登录机翻机器人');
    }
    var didRefresh = false;
    var generalAudienceOnly = false;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      for (var i = 0; i < 4; i++) {
        final webCatalogue =
            method == 'GET' &&
            uri.origin == _endpoint.origin &&
            uri.path == _driver.route('web');
        final fullCatalogue =
            webCatalogue &&
            !generalAudienceOnly &&
            session.allowsFullWebCatalogue(token);
        final requestUri = webCatalogue
            ? uri.replace(
                queryParameters: {
                  ...uri.queryParameters,
                  _driver.value('levelField'): _driver.value(
                    fullCatalogue ? 'privateLevel' : 'publicLevel',
                  ),
                },
              )
            : uri;
        final request = await client.openUrl(method, requestUri);
        request.followRedirects = false;
        if (token != null &&
            uri.path.startsWith(_driver.value('authorizationPrefix'))) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close().timeout(
          const Duration(seconds: 60),
        );
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (method == 'GET' && response.isRedirect && location != null) {
          final target = requestUri.resolve(location);
          if (target.origin != origin || target.userInfo.isNotEmpty) {
            throw const FormatException('下载地址已变更，请到官网查看');
          }
          await response.drain<void>().timeout(const Duration(seconds: 15));
          uri = target;
          continue;
        }
        if (response.statusCode == HttpStatus.unauthorized &&
            token != null &&
            !didRefresh &&
            (response.headers
                    .value(HttpHeaders.wwwAuthenticateHeader)
                    ?.contains('invalid_token') ??
                false)) {
          await response.drain<void>().timeout(const Duration(seconds: 15));
          didRefresh = true;
          token = await session.tokenForRequest(force: true);
          if (token == null) throw const FormatException('登录已失效，请重新登录');
          continue;
        }
        if (fullCatalogue &&
            (response.statusCode == HttpStatus.unauthorized ||
                response.statusCode == HttpStatus.forbidden)) {
          await response.drain<void>().timeout(const Duration(seconds: 15));
          generalAudienceOnly = true;
          continue;
        }
        switch (response.statusCode) {
          case HttpStatus.ok || HttpStatus.noContent || HttpStatus.created:
            return await read(response);
          case HttpStatus.unauthorized || HttpStatus.forbidden:
            throw const FormatException('机翻机器人限制访问，请到官网查看');
          case HttpStatus.notFound:
            throw const FormatException('机翻机器人暂未提供此内容');
          case HttpStatus.tooManyRequests:
            throw const FormatException('机翻机器人请求过多，请稍后重试');
          default:
            throw FormatException('机翻机器人请求失败（${response.statusCode}）');
        }
      }
      throw const FormatException('机翻机器人重定向次数过多');
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _json(
    String route, {
    Map<String, Object> arguments = const {},
    Map<String, dynamic>? query,
  }) => _request(_uri(route, arguments: arguments, query: query), (
    response,
  ) async {
    final text = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 30));
    return jsonDecode(text) as Map<String, dynamic>;
  });

  OnlineReviewSource bookReviews(int bookId) {
    final key = _keys[bookId]!;
    final subject = key.provider == 'wenku'
        ? 'wenku-${key.id}'
        : 'web-${key.provider}-${key.id}';
    Uri reviewUri([int? reply]) => _forum.resolve(
      _driver.route(reply == null ? 'review' : 'replies', {
        'subject': subject,
        if (reply != null) 'reply': reply,
      }),
    );
    final roots = <int, WenkuReview>{};
    return OnlineReviewSource(
      accountName: () => session.account.value,
      read: (id, page, replies) async {
        final pageSize = replies ? 20 : 10;
        final uri = reviewUri(
          replies ? id : null,
        ).replace(queryParameters: {'page': '$page', 'page_size': '$pageSize'});
        final result = await _request(
          uri,
          (response) async => jsonDecode(
            await utf8.decoder
                .bind(response)
                .join()
                .timeout(const Duration(seconds: 30)),
          ),
          authority: _forum,
        );
        if (result is! Map ||
            result['items'] is! List ||
            result['total'] is! int) {
          throw const FormatException('机翻机器人未返回评论列表');
        }
        final items = [
          for (final row in (result['items'] as List).whereType<Map>())
            if (row['id'] is int &&
                row['authorBlocked'] != true &&
                row['status'] == 0)
              WenkuReview(
                id: row['id'] as int,
                userId: row['authorId'] as int? ?? 0,
                user: _text(row['authorUsername']),
                title: '',
                content: _text(row['content']),
                timestamp: _text(row['createdAt']),
                replies: row['replyCount'] as int? ?? 0,
              ),
        ];
        if (!replies) {
          for (final item in items) {
            roots[item.id] = item;
          }
        } else if (page == 1) {
          if (roots[id] case final root?) items.insert(0, root);
        }
        return WenkuReviewPage(
          items,
          ((result['total'] as int) / pageSize).ceil(),
        );
      },
      publish: (content, replyTo) => _request<void>(
        reviewUri(),
        (response) =>
            response.drain<void>().timeout(const Duration(seconds: 15)),
        authority: _forum,
        method: 'POST',
        authenticated: true,
        body: {'content': content, if (replyTo != null) 'rootId': replyTo},
      ),
    );
  }

  static String _text(Object? value) => value is String ? value.trim() : '';
  static String _prefer(Object? translated, Object? original) =>
      _text(translated).isEmpty ? _text(original) : _text(translated);
  static List<dynamic> _array(Object? value) =>
      value is List ? value : const [];
  static Iterable<String> _strings(Object? value) =>
      _array(value).whereType<String>();

  Novel _novel(int id, Map<String, dynamic> data, {bool full = false}) {
    final wenku = isWenku(id);
    final authors = _array(_driver.read(data, 'authors'))
        .map(
          (author) => _text(
            author is Map ? _driver.read(author, 'authorName') : author,
          ),
        )
        .where((name) => name.isNotEmpty);
    final coverReference = _text(_driver.read(data, 'cover'));
    final cover = coverReference.isEmpty
        ? null
        : _endpoint.resolveUri(Uri.tryParse(coverReference) ?? Uri());
    final timestamp = _driver.read(data, 'updated');
    final chapters = <NovelChapter>[];
    if (full && !wenku) {
      final source = <int, String>{};
      final used = <String>{};
      var volume = '';
      var volumeId = 0;
      for (final row in _array(_driver.read(data, 'toc')).whereType<Map>()) {
        final remoteId = _text(_driver.read(row, 'chapterId'));
        final title = _prefer(
          _driver.read(row, 'translatedTitle'),
          _driver.read(row, 'originalTitle'),
        );
        if (remoteId.isEmpty) {
          volume = title;
          volumeId++;
          continue;
        }
        if (!used.add(remoteId)) continue;
        var chapterId = _fingerprint(remoteId).clamp(1, 0x7fffffff);
        while (source.containsKey(chapterId)) {
          chapterId = chapterId == 0x7fffffff ? 1 : chapterId + 1;
        }
        source[chapterId] = remoteId;
        chapters.add(
          NovelChapter(
            title.isEmpty ? '未命名章节' : title,
            '',
            id: chapterId,
            volumeId: volumeId,
            volumeTitle: volume,
          ),
        );
      }
      _chapters[id] = source;
    }
    return Novel(
      id: id,
      title: _prefer(
        _driver.read(data, 'translatedTitle'),
        _driver.read(data, wenku ? 'wenkuTitle' : 'originalTitle'),
      ),
      author: authors.join('、'),
      genre: [
        ..._strings(_driver.read(data, 'keywords')),
        ..._strings(_driver.read(data, 'warnings')),
      ].join(' '),
      summary: wenku
          ? _text(_driver.read(data, 'wenkuSummary'))
          : _prefer(
              _driver.read(data, 'translatedSummary'),
              _driver.read(data, 'originalSummary'),
            ),
      colors: const [],
      coverUrl:
          cover?.scheme == 'https' &&
              cover!.host.isNotEmpty &&
              cover.userInfo.isEmpty &&
              cover.path.isNotEmpty
          ? cover.toString()
          : null,
      isComplete: ['已完结', '短篇'].contains(_driver.read(data, 'type')),
      lastUpdate: timestamp is int
          ? DateTime.fromMillisecondsSinceEpoch(
              timestamp * 1000,
            ).toIso8601String()
          : null,
      chapterCount: chapters.isEmpty
          ? (_driver.read(data, 'total') as int? ?? 0)
          : chapters.length,
      chapters: chapters,
    );
  }

  Future<NovelPage> _browse(
    int page,
    String query,
    NovelSort sort, {
    bool collection = false,
  }) async {
    if (selectedExtension case final extension?) {
      final source = extensions.source(extension.id);
      return source.readPage(
        query.trim(),
        page: page,
        section: collection ? selectedSection : null,
      );
    }
    if (catalogue.isNovalPie && novalPie != null) {
      return novalPie!.browse(
        page,
        query: query,
        sort: sort,
        favorites:
            collection && catalogue == AutoNovelCatalogue.novalPieFavorites,
        blockedTags: blockedTags,
      );
    }
    const pageSize = 20;
    final web = catalogue.isWeb;
    final provider = collection ? catalogue.rankProvider : null;
    final favorites = collection && catalogue.isFavorites;
    if (provider == 'kakuyomu' && page > 1) {
      return NovelPage(items: const [], page: page, totalPages: 1);
    }
    final result = await _json(
      provider != null
          ? 'rank'
          : favorites
          ? (web ? 'webFavorites' : 'wenkuFavorites')
          : (web ? 'web' : 'wenku'),
      arguments: {
        if (provider != null) 'provider': provider,
        if (favorites) 'folder': favoredFolder,
      },
      query: provider != null
          ? {
              if (provider == 'syosetu') ...{'type': '综合', 'page': '$page'},
              if (provider == 'kakuyomu') 'genre': '综合',
              'range': rankPeriod,
              'status': '全部',
            }
          : {
              'page': '${page - 1}',
              'pageSize': '$pageSize',
              'query': [
                query,
                for (final tag in blockedTags)
                  if (tag.isNotEmpty && !tag.contains(RegExp(r'[\s$]')))
                    '-$tag\$',
              ].where((value) => value.isNotEmpty).join(' '),
              if (!web) 'level': collection ? '$wenkuLevel' : '0',
              if (web && favorites) 'level': '1',
              if (favorites) 'sort': 'create',
              if (web) ...{
                'provider': _driver.value('providers'),
                'type': sort == NovelSort.fullFlag ? '2' : '0',
                if (!favorites) 'sort': sort == NovelSort.allVisit ? '1' : '0',
              },
            },
    );
    final books = <Novel>[];
    for (final row in _array(
      _driver.read(result, 'items'),
    ).whereType<Map<String, dynamic>>()) {
      final key = (
        provider: web ? _text(_driver.read(row, 'providerId')) : 'wenku',
        id: _text(_driver.read(row, web ? 'webId' : 'wenkuId')),
      );
      if (key.provider.isEmpty || key.id.isEmpty) continue;
      books.add(_novel(_bookId(key), row));
    }
    return NovelPage(
      items: books,
      page: page,
      totalPages: provider == 'kakuyomu'
          ? 1
          : _driver.read(result, 'pages') as int?,
    );
  }

  @override
  Future<NovelPage> browse({
    NovelSort sort = NovelSort.lastUpdate,
    int page = 1,
    bool refresh = false,
  }) => _browse(page, '', sort, collection: true);

  @override
  Future<NovelPage> searchPage(
    String query, {
    int page = 1,
    bool refresh = false,
  }) => _browse(page, query, NovelSort.lastUpdate);

  @override
  Future<NovelPage> searchFilteredPage(
    String query, {
    BookSearchField field = BookSearchField.all,
    int page = 1,
    bool refresh = false,
  }) {
    if (selectedExtension != null)
      return searchPage(query, page: page, refresh: refresh);
    if (catalogue.isNovalPie && novalPie != null) {
      return novalPie!.browse(
        page,
        query: query.trim(),
        field: field,
        blockedTags: blockedTags,
      );
    }
    if (field == BookSearchField.tags) {
      final terms = tagSearchTerms(query);
      return searchPage(
        terms.map((term) => '$term\$').join(' '),
        page: page,
        refresh: refresh,
      );
    }
    if (field == BookSearchField.id && query.trim().isNotEmpty) {
      return _searchId(query.trim(), page);
    }
    return searchPage(query, page: page, refresh: refresh);
  }

  Future<NovelPage> _searchId(String value, int page) async {
    final web = catalogue.isWeb;
    final numeric = int.tryParse(value);
    final known = _keys[numeric];
    final match =
        (web
                ? RegExp(r'^([a-z]+)[/:]([a-zA-Z0-9_-]+)$')
                : RegExp(r'^([0-9a-f]{24})$'))
            .firstMatch(value);
    final key =
        known ??
        (match == null
            ? null
            : (
                provider: web ? match[1]! : 'wenku',
                id: web ? match[2]! : match[1]!,
              ));
    if (page != 1 || key == null || (key.provider == 'wenku') == web) {
      return NovelPage(items: const [], page: page, totalPages: 0);
    }
    final book = await _load(_bookId(key));
    return NovelPage(items: [book], page: page, totalPages: 1);
  }

  @override
  Future<NovelPage> authorPage(
    String author, {
    int page = 1,
    bool refresh = false,
  }) => searchPage(author, page: page, refresh: refresh);

  @override
  Future<List<Novel>> list() async => (await browse()).items;

  @override
  Future<List<Novel>> search(String query) async =>
      (await searchPage(query)).items;

  @override
  Future<Novel?> find(int id) async => SourceExtensions.owns(id)
      ? await extensions.sourceForBook(id)?.find(id)
      : NovalPieRepository.isBookId(id)
      ? await novalPie?.detail(id)
      : owns(id)
      ? _load(id)
      : isBookId(id)
      ? null
      : _legacy.find(id);

  Future<Novel> _load(int id) async {
    final data = await _json(
      isWenku(id) ? 'wenkuDetail' : 'webDetail',
      arguments: _bookArguments(_keys[id]!),
    );
    final book = _novel(id, data, full: true);
    await _remember(id);
    _metadata[id] = data;
    return book;
  }

  @override
  Future<Novel> detail(Novel novel) => SourceExtensions.owns(novel.id)
      ? _extensionBook(novel.id).detail(novel)
      : NovalPieRepository.isBookId(novel.id)
      ? _pieSource().detail(novel.id)
      : owns(novel.id)
      ? _load(novel.id)
      : isBookId(novel.id) &&
            !connectorInstalled(ReadingSourceConnector.novelia)
      ? Future.error(const FormatException('请先安装机翻机器人书源'))
      : _legacy.detail(novel);

  NovalPieRepository _pieSource() =>
      novalPie ?? (throw const FormatException('请先安装 NovalPie 书源'));

  ExtensionNovelRepository _extensionBook(int id) =>
      extensions.sourceForBook(id) ??
      (throw const FormatException('请安装此书对应的书源扩展'));

  @override
  Future<List<NovelChapter>> chapters(int id) async {
    if (SourceExtensions.owns(id)) return _extensionBook(id).chapters(id);
    if (NovalPieRepository.isBookId(id)) return _pieSource().chapters(id);
    if (isBookId(id) && !connectorInstalled(ReadingSourceConnector.novelia)) {
      throw const FormatException('请先安装机翻机器人书源');
    }
    if (!owns(id)) return _legacy.chapters(id);
    final data = _metadata[id];
    return (data == null ? await _load(id) : _novel(id, data, full: true))
        .chapters;
  }

  @override
  Future<String> chapterContent(int novelId, NovelChapter chapter) async {
    if (SourceExtensions.owns(novelId)) {
      return _extensionBook(novelId).chapterContent(novelId, chapter);
    }
    if (NovalPieRepository.isBookId(novelId)) {
      return _pieSource().chapterContent(novelId, chapter);
    }
    final key = _keys[novelId];
    if (key == null) return _legacy.chapterContent(novelId, chapter);
    if (!_chapters.containsKey(novelId)) await chapters(novelId);
    final remoteId = _chapters[novelId]?[chapter.id];
    if (remoteId == null) throw const FormatException('机翻机器人暂未提供此章节');
    final data = await _json(
      'chapter',
      arguments: {..._bookArguments(key), 'chapter': remoteId},
    );
    final original = _array(_driver.read(data, 'paragraphs'));
    final translated = [
      for (final engine in _translators)
        _array(
          data[_driver
              .value('translatedParagraphs')
              .replaceAll('{engine}', engine)],
        ),
    ];
    final count = original.isNotEmpty
        ? original.length
        : translated
              .map((items) => items.length)
              .fold(0, (a, b) => a > b ? a : b);
    final aligned = translated.where((items) => items.length == count).toList();
    final paragraphs = <String>[];
    final formats = <int, ReaderRichParagraph>{};
    for (var i = 0; i < count; i++) {
      final chinese = aligned
          .map((items) => _text(items[i]))
          .where((text) => text.isNotEmpty)
          .firstOrNull;
      final source = i < original.length ? _text(original[i]) : '';
      for (final text in (chinese ?? source).split('\n\n')) {
        if (chinese == null && text.isNotEmpty) {
          formats[paragraphs.length] = const ReaderRichParagraph(
            language: 'ja',
          );
        }
        paragraphs.add(text);
      }
    }
    if (paragraphs.every((value) => value.isEmpty)) {
      throw const FormatException('机翻机器人暂未提供此章节正文');
    }
    final originalTitle = _text(
      _driver.read(data, 'originalTitle'),
    ).replaceAll(RegExp(r'\s+'), ' ');
    final translatedTitle = _text(
      _driver.read(data, 'translatedTitle'),
    ).replaceAll(RegExp(r'\s+'), ' ');
    return ReaderRichBody.withHeadings(
      paragraphs,
      headings: {
        if (translatedTitle.isNotEmpty)
          translatedTitle: 'zh'
        else if (originalTitle.isNotEmpty)
          originalTitle: 'ja',
      },
      alternateHeading: originalTitle,
      formats: formats,
      revision: chapterRevision,
    ).encode();
  }

  /// The previous cache already has the source titles, so it can be upgraded
  /// even when the device is offline.
  static Future<String> upgradeCachedChapter(String source) async {
    if (!source.contains(ReaderRichBody.prefix)) return source;
    final body = ReaderRichBody.decode(source);
    if (body.revision != _bilingualChapterRevision) return source;
    final start =
        body.formats[0]?.language == 'ja' && body.formats[1]?.language == 'zh'
        ? 1
        : 0;
    final updated = ReaderRichBody(
      body.paragraphs.sublist(start),
      formats: {
        for (final entry in body.formats.entries)
          if (entry.key >= start) entry.key - start: entry.value,
      },
      notes: body.notes,
      revision: chapterRevision,
    ).encode();
    return ReaderRichBody.preserveCachedPositions(source, updated);
  }

  List<AutoNovelDownload> downloads(Novel novel) {
    final key = _keys[novel.id];
    final data = _metadata[novel.id];
    if (key == null ||
        data == null ||
        !connectorInstalled(ReadingSourceConnector.novelia))
      return const [];
    if (key.provider != 'wenku') {
      if (_translators.any((engine) => (data[engine] as num? ?? 0) > 0)) {
        return [_download(key, novel.title, translated: true)];
      }
      return [_download(key, novel.title, translated: false)];
    }
    return [
      for (final volume in _array(
        _driver.read(data, 'volumes'),
      ).whereType<Map>())
        if (_text(
              _driver.read(volume, 'volumeId'),
            ).toLowerCase().endsWith('.epub') &&
            _translators.any((engine) => (volume[engine] as num? ?? 0) > 0))
          _download(
            key,
            _text(_driver.read(volume, 'volumeId')),
            translated: true,
            volume: _text(_driver.read(volume, 'volumeId')),
          ),
    ];
  }

  AutoNovelDownload _download(
    _BookKey key,
    String title, {
    required bool translated,
    String? volume,
  }) {
    final label = volume == null
        ? (translated ? '中文译本' : '日文原文')
        : title.substring(0, title.length - 5);
    final stem = (volume == null ? title : label)
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '')
        .trim();
    final filename =
        '${stem.isEmpty ? '机翻机器人' : String.fromCharCodes(stem.runes.take(65))}.epub';
    return (
      label: label,
      filename: filename,
      uri: _uri(
        volume == null ? 'webEpub' : 'wenkuEpub',
        arguments: {
          ..._bookArguments(key),
          if (volume != null) 'volume': volume,
        },
        query: {
          _driver.value('downloadMode'): _driver.value(
            translated ? 'languagechinese' : 'languagejapanese',
          ),
          _driver.value('downloadTranslations'): _driver.value('priorityMode'),
          _driver.value('downloadFilename'): filename,
          if (volume == null)
            _driver.value('downloadType'): _driver.value('downloadKind'),
          if (translated) _driver.value('translationList'): _translators,
        },
      ),
    );
  }

  bool hasDownloadTranslations(AutoNovelDownload download) =>
      download.uri.queryParameters[_driver.value('downloadMode')] !=
      _driver.value('languagejapanese');

  bool providesOriginalDownload(AutoNovelDownload download) =>
      download.uri.queryParameters.containsKey(_driver.value('downloadType'));

  AutoNovelDownload configureDownload(
    AutoNovelDownload file, {
    required AutoNovelEpubLanguage language,
    required List<AutoNovelTranslator> translators,
    required bool parallel,
  }) => (
    label: file.label,
    filename: file.filename,
    uri: file.uri.replace(
      queryParameters: {
        ...file.uri.queryParameters,
        _driver.value('downloadMode'): _driver.value(
          'language${language.name}',
        ),
        _driver.value('downloadTranslations'): _driver.value(
          parallel ? 'parallelMode' : 'priorityMode',
        ),
        _driver.value(
          'translationList',
        ): language == AutoNovelEpubLanguage.japanese
            ? <String>[]
            : translators.map((it) => it.name).toList(),
      },
    ),
  );

  Future<void> download(AutoNovelDownload download, File destination) =>
      _request(download.uri, (response) async {
        const limit = 160 * 1024 * 1024;
        if (response.contentLength > limit) {
          throw const FormatException('EPUB 超过 160 MB');
        }
        final output = destination.openWrite();
        var bytes = 0;
        final header = <int>[];
        try {
          await output.addStream(
            response.timeout(const Duration(seconds: 30)).map((chunk) {
              bytes += chunk.length;
              if (bytes > limit) throw const FormatException('EPUB 超过 160 MB');
              if (header.length < 4) {
                header.addAll(chunk.take(4 - header.length));
              }
              return chunk;
            }),
          );
        } finally {
          await output.close();
        }
        if (header.length < 4 ||
            header[0] != 0x50 ||
            header[1] != 0x4b ||
            header[2] != 0x03 ||
            header[3] != 0x04) {
          throw const FormatException('官网未返回有效的 EPUB 文件');
        }
      });
}
