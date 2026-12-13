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
import 'source_community.dart';
import 'source_web_account.dart';

typedef SourceSection = ({String id, String section});

class AutoNovelCatalogue {
  const AutoNovelCatalogue(this.name, [this.menu = const {}]);
  static const web = AutoNovelCatalogue('web'),
      wenku = AutoNovelCatalogue('wenku'),
      novalPie = AutoNovelCatalogue('novalPie'),
      novalPieFavorites = AutoNovelCatalogue('novalPieFavorites');
  final String name;
  final Map menu;
  String get label => menu['label'] ?? '书目';
  bool get isWeb => name != 'wenku' && name != 'wenkuFavorites';
  bool get isFavorites => name == 'webFavorites' || name == 'wenkuFavorites';
  bool get isNovalPie => this == novalPie || this == novalPieFavorites;
  String? get rankProvider => menu['provider'];
  bool get singlePage => menu['singlePage'] == true;
  List<String> get periods => (menu['periods'] as List).cast<String>();
  @override
  bool operator ==(Object other) =>
      other is AutoNovelCatalogue && other.name == name;
  @override
  int get hashCode => name.hashCode;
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
       _override = endpoint,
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
  Uri get _forum => _driver.reviews;
  final SharedPreferences _preferences;
  final Uri? _override;
  Uri get _endpoint => _override ?? _driver.base;
  final NoveliaSession session;
  final NovalPieSession? novalPieSession;
  final SourceExtensions extensions;
  late final NovalPieRepository? _novalPie = switch (novalPieSession) {
    final value? => NovalPieRepository(
      value,
      preferences: _preferences,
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
  BrowserAccount? browserAccount(InstalledSourceExtension source) =>
      source.connector == ReadingSourceConnector.novalPie
      ? novalPieSession
      : extensions.webAccountFor(source.id);
  ValueListenable<String?>? accountFor(InstalledSourceExtension source) {
    if (source.connector case final connector?
        when !connectorInstalled(connector))
      return null;
    return source.connector == ReadingSourceConnector.novelia
        ? session.account
        : browserAccount(source)?.account;
  }

  bool get hasNovelia =>
      connectorInstalled(ReadingSourceConnector.novelia) &&
      session.account.value != null;
  bool get hasNovalPie =>
      connectorInstalled(ReadingSourceConnector.novalPie) &&
      novalPieSession?.account.value != null;
  Iterable<AutoNovelCatalogue> get catalogues sync* {
    for (final source in extensions.installed) {
      if (source.connector == null || accountFor(source)?.value == null)
        continue;
      if (!connectorInstalled(source.connector!)) continue;
      for (final key in source.catalogues) {
        yield AutoNovelCatalogue(key, source.document['menus'][key]);
      }
    }
  }

  InstalledSourceExtension? get selectedSource =>
      selectedExtension ??
      extensions.installed
          .where(
            (s) =>
                s.connector != null &&
                s.catalogues.contains(catalogue.name) &&
                accountFor(s)?.value != null,
          )
          .firstOrNull;

  String get discoveryTitle => selectedSource?.name ?? '书源扩展';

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
        choices[source.id] = source.catalogLabel;
        for (final name in source.sections.keys) {
          final key = (id: source.id, section: name);
          if (_available(key)) {
            choices[key] = name;
          } else if (source.sections[name]?.requiresLogin == true &&
              extensions.webAccountFor(source.id) != null) {
            choices[key] = '$name（需登录）';
          }
        }
        final session = extensions.webAccountFor(source.id);
        if (session != null && session.account.value == null)
          choices[source] = '登录';
      }
      yield (name: source.name, options: choices);
    }
  }

  Map<Object, String> get searchSources {
    final choices = <Object, String>{};
    for (final source in extensions.installed) {
      if (source.connector == null) {
        if (!source.requiresLogin || accountFor(source)?.value != null)
          choices[source.id] = source.name;
        continue;
      }
      if (accountFor(source)?.value == null) continue;
      final roots = catalogues
          .where(
            (type) =>
                source.catalogues.contains(type.name) &&
                !type.isFavorites &&
                type.rankProvider == null &&
                type != AutoNovelCatalogue.novalPieFavorites,
          )
          .toList();
      for (final type in roots) {
        choices[type] = roots.length == 1
            ? source.name
            : '${source.name} · ${type.label}';
      }
    }
    return choices;
  }

  List<BookSearchField> get searchModes {
    final source = selectedSource;
    if (source != null && source.searchModes.isNotEmpty)
      return source.searchModes;
    return [
      const BookSearchField('all', '综合', '搜索书名、作者或标签'),
      if (source?.connector != null) ...[
        BookSearchField.tags,
        const BookSearchField('id', 'ID', '输入书籍 ID'),
      ],
    ];
  }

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
      _detailOwner.clear();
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
      for (final source in extensions.installed.where(
        (s) => s.connector != null,
      ))
        '${source.id}:${source.version}',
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
  final _detailOwner = <int, String?>{};
  final _metadata = <int, Map<String, dynamic>>{};
  final _chapters = <int, Map<int, String>>{};
  final _selection = ValueNotifier<Object>(AutoNovelCatalogue.web);
  ValueListenable<Object> get catalogueChanges => _selection;
  Object get discoverySource => _selection.value;
  var _catalogue = AutoNovelCatalogue.web;
  AutoNovelCatalogue get catalogue =>
      catalogues.where((item) => item == _catalogue).firstOrNull ?? _catalogue;
  set catalogue(AutoNovelCatalogue value) {
    _catalogue = value;
    _selection.value = value;
  }

  Set<String> blockedTags = const {};

  static bool isBookId(int id) => id >= _idStart && id < _idEnd;
  bool owns(int id) =>
      connectorInstalled(ReadingSourceConnector.novelia) &&
      _keys.containsKey(id);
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

  bool isWenku(int id) => _keys[id]?.provider == 'wenku';
  List<SourceFilter> get discoveryFilters =>
      selectedExtension?.filters[selectedSection] ?? const [];
  List<NovelSort> get sorts {
    final keys = selectedExtension == null ? catalogue.menu['sorts'] : null;
    return [
      NovelSort.lastUpdate,
      if (selectedSource?.version == 4 && selectedExtension == null)
        ...switch (catalogue.name) {
          'web' => [NovelSort.allVisit, NovelSort.fullFlag],
          'novalPie' => [
            NovelSort.postDate,
            NovelSort.allVisit,
            NovelSort.goodNum,
          ],
          _ => <NovelSort>[],
        },
      if (keys is List)
        for (final option in NovelSort.values)
          if (option != NovelSort.lastUpdate && keys.contains(option.name))
            option,
    ];
  }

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

  Map<String, dynamic>? syncReference(int id) {
    final ref = extensions.bookReference(id);
    final key = _keys[id];
    final source =
        ref?.$1 ??
        (NovalPieRepository.isBookId(id)
            ? ReadingSourceConnector.novalPie.id
            : key == null
            ? null
            : ReadingSourceConnector.novelia.id);
    if (source == null) return null;
    final plugin = extensions.installationHint(source);
    if (plugin == null) return null;
    final link = ref == null ? null : Uri.parse(ref.$2);
    if (link != null && (link.hasQuery || link.hasFragment || link.userInfo.isNotEmpty)) {
      return null;
    }
    return {
      'source': source,
      'name': plugin.name,
      'index': plugin.index.toString(),
      if (ref != null) 'url': ref.$2,
      if (key != null) ...{'provider': key.provider, 'siteId': key.id},
    };
  }

  Future<void> restoreReference(int id, Map ref) async {
    if (SourceExtensions.owns(id)) {
      await extensions.restoreReference(id, ref['source'], ref['url']);
    } else if (isBookId(id)) {
      final key = (
        provider: ref['provider'] as String,
        id: ref['siteId'] as String,
      );
      if (ref['source'] != ReadingSourceConnector.novelia.id ||
          !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(key.provider) ||
          !RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(key.id) ||
          (_keys[id] != null && _keys[id] != key) ||
          (_ids[key] != null && _ids[key] != id) ||
          (_keys[id] == null &&
              id !=
                  _idStart +
                      _fingerprint('${key.provider}/${key.id}') %
                          (_idEnd - _idStart)))
        throw const FormatException('书籍编号与来源不匹配');
      _keys[id] = key;
      _ids[key] = id;
      await _remember(id);
    } else if (!NovalPieRepository.isBookId(id) ||
        ref['source'] != ReadingSourceConnector.novalPie.id) {
      throw const FormatException('无效书源编号');
    }
  }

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

  SourceCommunity? community(int id) {
    if (SourceExtensions.owns(id))
      return extensions.sourceForBook(id)?.community(id);
    if (novalPie?.owns(id) == true)
      return novalPie!.community(
        id,
        extensions
            .managed(ReadingSourceConnector.novalPie)
            ?.document['community'],
      );
    final key = _keys[id];
    final manifest = extensions.managed(ReadingSourceConnector.novelia);
    if (key == null || manifest == null) return null;
    final schema =
        manifest.document[isWenku(id) ? 'volumeCommunity' : 'community'];
    if (schema is! Map) return null;
    final current = schema['favorite']?['current'];
    final meta = _detailOwner[id] == session.account.value
        ? _metadata[id]
        : null;
    SourceCall transport(Uri host) => (method, path, query, body) async {
      if (!identical(
        manifest,
        extensions.managed(ReadingSourceConnector.novelia),
      ))
        throw const FormatException('请重新打开图书');
      final uri = host
          .resolve(path)
          .replace(queryParameters: query.isEmpty ? null : query);
      return _request<Object?>(
        uri,
        (response) async {
          final raw = await utf8.decoder
              .bind(response)
              .join()
              .timeout(const Duration(seconds: 30));
          return raw.isEmpty ? null : jsonDecode(raw);
        },
        authority: host,
        method: method,
        authenticated: method != 'GET',
        body: body,
      );
    };
    return SourceCommunity(
      schema,
      {
        ..._bookArguments(key),
        if (meta != null) 'current': meta[current] ?? '',
      },
      () => session.account.value,
      transport(_endpoint),
      snapshot: session.account.value == null
          ? null
          : FavoriteSnapshot(
              _preferences,
              manifest.id,
              id,
              session.account.value!,
            ),
      reviewCall: transport(_forum),
      onFavorite: (next) {
        if (current is String) meta?[current] = next;
      },
    );
  }

  static String _text(Object? value) => value is String ? value.trim() : '';
  static List<dynamic> _array(Object? value) =>
      value is List ? value : const [];

  Novel _novel(int id, Map<String, dynamic> data, {bool full = false}) {
    final wenku = isWenku(id);
    final result = _driver.project(wenku ? 'volume' : 'book', data);
    final coverReference = _text(result['cover']);
    final cover = coverReference.isEmpty
        ? null
        : _endpoint.resolveUri(Uri.tryParse(coverReference) ?? Uri());

    final chapters = <NovelChapter>[];
    if (full && !wenku) {
      final source = <int, String>{};
      final used = <String>{};
      var volume = '';
      var volumeId = 0;
      for (final row in _array(_driver.read(data, 'toc')).whereType<Map>()) {
        final item = _driver.project('chapter', row);
        final remoteId = _text(item['id']);
        final title = _text(item['title']);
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
      title: _text(result['title']),
      author: _text(result['author']),
      genre: _text(result['tags']),
      summary: _text(result['summary']),
      colors: const [],
      coverUrl:
          cover?.scheme == 'https' &&
              cover!.host.isNotEmpty &&
              cover.userInfo.isEmpty &&
              cover.path.isNotEmpty
          ? cover.toString()
          : null,
      isComplete: result['complete'] == true,
      lastUpdate: result['updated'] as String?,
      chapterCount: chapters.isEmpty
          ? (result['chapterCount'] as int? ?? 0)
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
        discovery: collection,
      );
    }
    if (!sorts.contains(sort)) sort = NovelSort.lastUpdate;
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
    final web = catalogue.isWeb;
    final provider = collection ? catalogue.rankProvider : null;
    final favorites = collection && catalogue.isFavorites;
    if (provider != null && catalogue.singlePage && page > 1) {
      return NovelPage(items: const [], page: page, totalPages: 1);
    }
    final route = provider != null
        ? 'rank'
        : favorites
        ? (web ? 'webFavorites' : 'wenkuFavorites')
        : (web ? 'web' : 'wenku');
    final result = await _json(
      route,
      arguments: {
        if (provider != null) 'provider': provider,
        if (favorites) 'folder': favoredFolder,
      },
      query: _driver.query(provider == null ? route : catalogue.name, {
        'page': '$page',
        'page0': '${page - 1}',
        'period': rankPeriod,
        'level': collection ? '$wenkuLevel' : '0',
        'sort': sort.name,
        'providers': _driver.value('providers'),
        'query': [
          query,
          for (final tag in blockedTags)
            if (tag.isNotEmpty && !tag.contains(RegExp(r'[\s$]'))) '-$tag\$',
        ].where((s) => s.isNotEmpty).join(' '),
      }),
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
      totalPages: provider != null && catalogue.singlePage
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
      return extensions
          .source(selectedExtension!.id)
          .readPage(query.trim(), page: page, field: field);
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
  }) => searchFilteredPage(
    author,
    field: BookSearchField.author,
    page: page,
    refresh: refresh,
  );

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
    final owner = session.account.value;
    final data = await _json(
      isWenku(id) ? 'wenkuDetail' : 'webDetail',
      arguments: _bookArguments(_keys[id]!),
    );
    final book = _novel(id, data, full: true);
    await _remember(id);
    if (owner != session.account.value)
      throw const FormatException('账号已切换，请重新打开图书');
    _detailOwner[id] = owner;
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
