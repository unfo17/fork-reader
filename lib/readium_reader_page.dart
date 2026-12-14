import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_readium/flutter_readium.dart' as rd;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'catalog.dart';
import 'frame_rate_settings.dart';
import 'loading_ui.dart';
import 'local_books.dart';
import 'reader_preferences.dart';
import 'reader_selection.dart';
import 'readium_page_turn.dart';

enum _ReaderDragSource { navigator, retained }

class _HeldReaderDrag {
  _HeldReaderDrag(this.start, this.source);
  final _ReaderDragSource source;
  final Map<String, dynamic> start;
  Map<String, dynamic>? latest;
}

typedef _ParkedPublication = ({
  LocalBookStore books,
  Object identity,
  Directory? staging,
  rd.Publication publication,
});

/// Engine adapter only. ReaderPage retains every Flutter control and panel.
class ReadiumReaderBridge extends ChangeNotifier {
  ReadiumReaderBridge({
    required this.book,
    required this.books,
    required this.initialChapter,
    this.restoreLocator = true,
    this.fromBeginning = false,
    this.coverInitialEntry = false,
    required this.onLocation,
    required this.onPage,
    required this.onAction,
    required this.onTap,
    required this.onUserNavigation,
    required this.onPageTurn,
    required this.onAnnotation,
    required this.onSelection,
    required this.onSelectionEnd,
    required bool chromeVisible,
  }) {
    controls = ValueNotifier(chromeVisible);
    native.setMethodCallHandler((call) async {
      final owner = _owner;
      if (owner == null || owner._disposed) return;
      switch (call.method) {
        case 'selectionStarted':
          owner._resetSelection(active: true);
          owner.selectedLocator = null;
          owner.onSelectionEnd();
          owner.turns.setSelectionActive(true);
          owner._seekTicket++;
          owner.onUserNavigation();
        case 'selectionChanged':
          if (owner._selecting && call.arguments is Map) {
            owner._selected(call.arguments as Map);
          }
        case 'selectionEnded':
          owner._resetSelection(active: false);
          owner.turns.setSelectionActive(false);
          owner.onSelectionEnd();
        case 'pageContact':
          owner.turns.setNativeContact(call.arguments == true);
      }
    });
    chapter = initialChapter;
    opening = _open();
    if (Platform.isAndroid) {
      FrameRateSettings.shared.addListener(_frameRateChanged);
      unawaited(FrameRateSettings.shared.load());
    }
  }
  double _refreshRateLimit = 0;
  void _frameRateChanged() {
    final rate = FrameRateSettings.shared.info?.target ?? 0;
    if (_disposed || rate == _refreshRateLimit) return;
    _refreshRateLimit = rate;
    notifyListeners();
  }

  Novel book;
  final LocalBookStore books;
  final int initialChapter;
  final bool restoreLocator;
  final bool fromBeginning;
  final bool coverInitialEntry;
  bool get hasSavedLocator => _hasSavedLocator;
  bool _hasSavedLocator = false;
  static ReadiumReaderBridge? _owner;
  static Future<void> _lifecycle = Future.value();
  static Timer? _idlePublicationClose;
  static _ParkedPublication? _parked;
  Object? _sourceIdentity;
  var _firstLocation = Completer<void>();
  bool _suspended = false;
  bool _openedOnce = false;
  rd.EPUBPreferences _preferences = const rd.EPUBPreferences(
    publisherStyles: true,
  );
  final void Function(int chapter, double fraction, String? text) onLocation;
  final ValueChanged<int> onPage;
  final void Function(String action, String text) onAction;
  final ValueChanged<Offset> onTap;
  final VoidCallback onUserNavigation;
  final VoidCallback onPageTurn;
  final ValueChanged<String> onAnnotation;
  final void Function(String text, Rect bounds, ReaderRangeHandles? handles) onSelection;
  final VoidCallback onSelectionEnd;
  final _viewKey = GlobalKey();
  bool _selecting = false;
  int _selectionEpoch = 0;
  void _resetSelection({required bool active}) {
    _selectionEpoch++;
    _selecting = active;
    _pendingHandle = null;
  }

  Future<void> clearSelection() async {
    _resetSelection(active: false);
    if (Platform.isAndroid && _owner == this)
      await native.invokeMethod<void>('clearSelection');
  }

  void _selected(Map snapshot) {
    final rawBounds = snapshot['bounds'];
    if (rawBounds is! List || rawBounds.length != 4 ||
        rawBounds.any((n) => n is! num || !n.isFinite)) return;
    final box = _viewKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final values = rawBounds.cast<num>().map((n) => n.toDouble()).toList();
    final bounds = Rect.fromLTWH(
      values[0], values[1], values[2], values[3],
    ).intersect(Offset.zero & box.size);
    if (bounds.isEmpty) return;
    final at = rd.Locator.fromJson(jsonDecode(snapshot['locator'] as String));
    final text = at?.text?.highlight;
    if (text == null || text.isEmpty) return;
    selectedLocator = at;
    final handles = snapshot['handles'];
    ReaderRangeHandles? range;
    if (snapshot['custom'] == true && handles is List && handles.length == 6 &&
        handles.every((n) => n is num && n.isFinite)) {
      final v = handles.cast<num>().map((n) => n.toDouble()).toList();
      range = (
        start: Rect.fromLTWH(v[0], v[1] - v[4], 0, v[4]),
        end: Rect.fromLTWH(v[2], v[3] - v[5], 0, v[5]),
        rtl: snapshot['rtl'] == true,
      );
    }
    onSelection(text, bounds, range);
  }

  // Coalesce pointer moves while WebView resolves the previous DOM caret.
  ({bool start, Offset point})? _pendingHandle;
  bool _movingHandle = false;
  Future<void> moveSelection(bool start, Offset point) async {
    _pendingHandle = (start: start, point: point);
    if (_movingHandle) return;
    _movingHandle = true;
    try {
      while (_pendingHandle != null && _selecting && !_disposed && _owner == this) {
        final next = _pendingHandle!;
        _pendingHandle = null;
        final epoch = _selectionEpoch;
        try {
          final snapshot = await native.invokeMapMethod<String, dynamic>('moveSelection', {
            'start': next.start, 'x': next.point.dx, 'y': next.point.dy,
          });
          if (snapshot != null && epoch == _selectionEpoch && _selecting &&
              !_disposed && _owner == this) {
            _selected(snapshot);
          }
        } on PlatformException {
          // A failed request on the previous page must not clear a new range.
          if (epoch == _selectionEpoch && !_disposed && _owner == this) {
            await clearSelection();
          }
        }
      }
    } finally {
      _movingHandle = false;
    }
  }

  bool _previewing = false, _landing = false;
  int _previewEpoch = 0;
  void _interruptPreview() {
    _previewEpoch++;
    if (Platform.isAndroid && _previewing) {
      unawaited(native.invokeMethod<void>('interruptPreview').catchError((Object _) {}));
    }
  }
  bool _dragInFlight = false;
  _ReaderDragSource? _receivingDrag;
  rd.Locator? _dragLocation;
  _HeldReaderDrag? _heldDrag;

  void _pageDrag(
    Map<String, dynamic> event, {
    _ReaderDragSource source = _ReaderDragSource.navigator,
  }) {
    if (_disposed || _owner != this) return;
    final phase = event['phase'];
    if (phase == 'Start') {
      if (!ready || turns.waitingForEntry) return;
      _heldDrag = null;
      if (!_pagePending) {
        _startPageDrag(event, source);
      } else if (_receivingDrag != null || !_startOverlappingDrag(event, source)) {
        _heldDrag = _HeldReaderDrag(event, source);
      }
      return;
    }
    // The next pointer can reach Flutter's retained page while Readium's
    // platform-channel End for the previous pointer is still in transit.
    if (_receivingDrag == source) {
      _updatePageDrag(event);
    } else if (_heldDrag case final drag? when drag.source == source) {
      if (phase == 'End' || phase == 'Cancel') {
        _heldDrag = null;
      } else {
        drag.latest = event;
        _continueHeldDrag();
      }
    }
  }

  ({int direction, double dx, double width, double y}) _dragStart(Map<String, dynamic> event) {
    final dx = (event['dx'] as num).toDouble();
    final box = _viewKey.currentContext?.findRenderObject();
    final width = box is RenderBox && box.hasSize ? box.size.width : 400.0;
    final direction = (dx < 0 ? 1 : -1) * (_rightToLeft ? -1 : 1);
    return (direction: direction, dx: dx, width: width, y: (event['y'] as num?)?.toDouble() ?? .5);
  }

  bool get _rightToLeft => _preferences.verticalText == true ||
      publication?.metadata.readingProgression == rd.ReadingProgression.rtl;

  bool _startOverlappingDrag(Map<String, dynamic> event, _ReaderDragSource source) {
    final start = _dragStart(event);
    if (!turns.beginOverlappingDrag(
      start.direction, start.dx, start.width, start.y,
      startX: (event['startX'] as num?)?.toDouble(),
    )) return false;
    _dragInFlight = true;
    _receivingDrag = source;
    onUserNavigation();
    return true;
  }

  void _continueHeldDrag() {
    final drag = _heldDrag;
    if (drag == null || _disposed || _owner != this || !ready || _receivingDrag != null) return;
    if (_pagePending) {
      if (!_startOverlappingDrag(drag.start, drag.source)) return;
    } else {
      _startPageDrag(drag.start, drag.source);
    }
    _heldDrag = null;
    if (drag.latest case final event?) _updatePageDrag(event);
  }

  void _startPageDrag(Map<String, dynamic> event, _ReaderDragSource source) {
    final start = _dragStart(event);
    final direction = start.direction;
    turns.requestTurn(direction);
    _pagePending = true;
    _pageIdle ??= Completer<void>();
    _dragInFlight = true;
    _receivingDrag = source;
    _dragLocation = null;
    onUserNavigation();
    turns.beginDrag(start.dx, start.width, start.y, direction: direction);
    unawaited(command(() => turns.drag(direction), waitForPreparation: false).whenComplete(_completePageRequest));
  }

  void _updatePageDrag(Map<String, dynamic> event) {
    final phase = event['phase'];
    if (phase != 'Cancel') {
      turns.updateDrag((event['dx'] as num).toDouble(), touchY: (event['y'] as num?)?.toDouble());
    }
    if (phase == 'End' || phase == 'Cancel') {
      _receivingDrag = null;
      turns.endDrag(
        cancel: phase == 'Cancel',
        releaseVelocity: (event['velocityX'] as num?)?.toDouble(),
        durationMillis: (event['durationMillis'] as num?)?.toInt(),
      );
      _continueHeldDrag();
    }
  }

  void _completePageRequest() {
    _dragInFlight = false;
    _receivingDrag = null;
    final at = _dragLocation;
    _dragLocation = null;
    if (at != null && !_disposed && _owner == this) _located(at);
    _pagePending = false;
    _continueHeldDrag();
    if (_pagePending) return;
    _heldDrag = null;
    _pageIdle?.complete();
    _pageIdle = null;
  }

  rd.Locator? selectedLocator;
  final progress = ValueNotifier<double>(0);
  final api = rd.FlutterReadium();
  final turns = ReadiumPageTurnController();
  ReaderPreferences _appearance = const ReaderPreferences();
  bool _dark = false;
  Color? _systemPaper;
  Color? _pagePaper;
  Color get pagePaper =>
      (Platform.isAndroid ? _pagePaper : _systemPaper ?? _pagePaper) ??
      _systemPaper ?? _appearance.background(_dark);
  void motionPreferences(ReaderPreferences preferences, bool dark, {ColorScheme? systemPalette}) {
    final changedPaper = _dark != dark || _appearance.paper != preferences.paper;
    _appearance = preferences;
    _dark = dark;
    if (!Platform.isAndroid && (_systemPaper != systemPalette?.surface || changedPaper)) {
      _pagePaper = null;
    }
    _systemPaper = systemPalette?.surface;
  }

  late final ValueNotifier<bool> controls;
  late Future<void> opening;
  rd.Publication? publication;
  rd.Locator? initialLocator, locator;
  StreamSubscription<rd.Locator>? _events;
  Directory? _staging;
  SharedPreferences? _prefs;
  String? error;
  bool _disposed = false;
  bool _navigatorReady = false, _styleReady = false;
  bool get canShowChrome => _navigatorReady && _styleReady;
  bool get ready => canShowChrome && !_navigating;
  bool? _fixedLayout;
  String? _appliedStyleSignature;
  int chapter = 0;
  double fraction = 0;
  bool _scrollAtEnd = false;
  bool get atResourceEnd {
    if (_preferences.scroll == true) return _scrollAtEnd;
    final locations = locator?.locations?.toJson();
    final page = locations?['currentPage'], count = locations?['totalPages'];
    return page is num && count is num && count > 0 && page >= count - 1;
  }

  bool get atBookEnd =>
      atResourceEnd &&
      publication?.readingOrder.lastOrNull?.href.split('#').first ==
          locator?.href.split('#').first;
  Future<void> _saves = Future.value();
  Future<void> _commands = Future.value();
  static const positionExtent = 100000.0;
  int _locationTicket = 0;
  static const native = MethodChannel('org.mewx.wenku8/readium_controls');
  String get _key => 'readium.locator.v1.${book.id}';
  final _chapterLinks = <int, rd.Link?>{};
  final _chaptersByHref = <String, List<int>>{};
  Novel? _indexedBook;
  rd.Publication? _indexedPublication;

  void _indexChapters() {
    if (identical(book, _indexedBook) && identical(publication, _indexedPublication)) return;
    _indexedBook = book;
    _indexedPublication = publication;
    _chapterLinks.clear();
    _chaptersByHref.clear();
    final pub = publication;
    if (pub == null) return;
    final origins = <int, String>{};
    final tocTitles = <int, Set<String>>{};
    final linksByTitle = <String?, ({int order, rd.Link link})>{};
    for (final (order, link) in pub.tocFlattened.indexed) {
      linksByTitle.putIfAbsent(link.title, () => (order: order, link: link));
    }
    final addresses = <String>{};
    void addAddresses(Iterable<rd.Link> links) {
      for (final link in links) {
        addresses.add(link.href);
        addAddresses(link.alternates);
        addAddresses(link.children);
      }
    }
    addAddresses(pub.readingOrder);
    addAddresses(pub.resources);
    addAddresses(pub.links);
    final navigation = book.navigation;
    if (navigation != null) {
      for (final entry in navigation.targets.entries) {
        origins.putIfAbsent(entry.value.chapterId, () => entry.key);
      }
      for (final entry in navigation.entries) {
        (tocTitles[entry.target.chapterId] ??= {}).add(entry.title);
      }
    }
    for (final (index, source) in book.chapters.indexed) {
      final origin = books.readiumChapterHref(book.id, index) ?? origins[source.id];
      rd.Link? link;
      if (origin != null &&
          (addresses.contains(origin) || addresses.contains(origin.split(RegExp(r'[?#]')).first))) {
        link = rd.Link(href: origin, title: source.title);
      } else {
        var earliest = linksByTitle[source.title];
        for (final title in tocTitles[source.id] ?? const <String>{}) {
          final candidate = linksByTitle[title];
          if (candidate != null && (earliest == null || candidate.order < earliest.order)) {
            earliest = candidate;
          }
        }
        link = earliest?.link;
      }
      _chapterLinks[index] = link;
      if (link != null) {
        (_chaptersByHref[link.href.split('#').first] ??= []).add(index);
      }
    }
  }

  rd.Link? linkForChapter(int index) {
    _indexChapters();
    return _chapterLinks[index];
  }


  String get chapterTitle {
    final tocHref = locator?.locations?.toJson()['tocHref'];
    final title = publication?.tocFlattened
        .where((l) => l.href == tocHref)
        .firstOrNull
        ?.title;
    if (title != null && title.trim().isNotEmpty) return title.trim();
    return book.chapters[chapter.clamp(0, book.chapters.length - 1)].title;
  }

  Future<List<String>> visibleImages() async {
    if (!Platform.isAndroid || _disposed) return const [];
    final raw = await native.invokeMethod<String>('evaluate', {'script':
      "(function(){return JSON.stringify(Array.from(document.querySelectorAll('img,image')).filter(function(i){var r=i.getBoundingClientRect();return r.right>0&&r.left<innerWidth&&r.bottom>0&&r.top<innerHeight;}).slice(0,2).map(function(i){return new URL(i.currentSrc||(typeof i.src==='string'?i.src:null)||(i.href&&i.href.baseVal)||'',document.baseURI).href;}));})()"});
    if (raw == null || raw == 'null') return const [];
    Object? decoded = jsonDecode(raw);
    if (decoded is String) decoded = jsonDecode(decoded);
    if (decoded is! List) return const [];
    final paths = decoded.whereType<String>();
    final links = [...?publication?.resources, ...?publication?.readingOrder];
    return [for (final source in paths)
      ...links.where((link) {
        try { return ('/'+Uri.parse(source).pathSegments.join('/')).endsWith('/'+Uri.parse(link.href).pathSegments.join('/')); }
        catch (_) { return false; }
      }).take(1).map((link)=>link.href)];
  }

  bool get turnBusy => _pagePending || _previewing;
  Completer<void>? _pageIdle;
  Future<void> get whenTurnIdle => _pageIdle?.future ?? Future<void>.value();
  Future<void> get whenPageIdle async {
    await _pageIdle?.future;
    await turns.whenPrepared;
  }

  Future<Uint8List> imageBytes(String href) async {
    if (href.startsWith("data:image/") && !href.startsWith("data:image/svg"))
      return Uri.parse(href).data!.contentAsBytes();
    if (href.toLowerCase().split('?').first.endsWith('.svg') &&
        Platform.isAndroid) {
      final path = jsonEncode(href);
      final raw = await native.invokeMethod<String>('evaluate', {
        'script':
            '''(function(){
        var path=$path;
        var img=Array.from(document.images).find(i=>{try{return decodeURI(new URL(i.currentSrc||i.src).pathname).endsWith('/'+decodeURI(path));}catch(e){return false;}});
        if(!img||!img.complete||!img.naturalWidth)return null;
        var ratio=Math.min(1,2048/Math.max(img.naturalWidth,img.naturalHeight));
        var c=document.createElement('canvas');c.width=Math.max(1,Math.round(img.naturalWidth*ratio));c.height=Math.max(1,Math.round(img.naturalHeight*ratio));
        c.getContext('2d').drawImage(img,0,0,c.width,c.height);return c.toDataURL('image/png').split(',')[1];
      })()''',
      });
      if (raw != null && raw != 'null') {
        final value = jsonDecode(raw);
        if (value is String) return base64Decode(value);
      }
    }
    final url = Uri.parse(await api.getResourceUrl(href));
    if (url.scheme != 'file') throw StateError('原书插图未能缓存到本地');
    return File.fromUri(url).readAsBytes();
  }

  String? noteImageHref(String source) {
    final value = Uri.tryParse(source);
    if (value == null || source.isEmpty) return null;
    if (value.scheme == 'data') {
      return source.length <= 24000 && value.data?.isBase64 == true &&
          const {'image/png', 'image/jpeg', 'image/gif', 'image/webp'}
              .contains(value.data?.mimeType)
          ? source
          : null;
    }
    if (value.hasAuthority || value.hasScheme) {
      if (value.scheme != 'https' || value.host != 'readium_package' ||
          value.userInfo.isNotEmpty || value.hasPort) return null;
    }
    final path = value.hasScheme
        ? value.pathSegments.join('/')
        : (Uri.tryParse(locator?.href ?? '') ?? Uri()).resolveUri(value).pathSegments.join('/');
    String? match;
    var length = 0;
    for (final link in [...?publication?.resources, ...?publication?.readingOrder]) {
      if (link.type?.startsWith('image/') != true) continue;
      final resource = Uri.tryParse(link.href)?.pathSegments.join('/');
      if (resource == null || resource.length <= length) continue;
      if (path == resource || (value.hasScheme && path.endsWith('/$resource'))) {
        match = link.href;
        length = resource.length;
      }
    }
    return match;
  }

  int chapterFor(rd.Locator at) {
    final pub = publication;
    if (pub == null) return chapter;
    final href = at.href.split('#').first;
    final tocHref = at.locations?.toJson()['tocHref'] as String?;
    if (tocHref != null) {
      final target = book.navigation?.targets[tocHref];
      if (target != null) {
        final i = book.chapters.indexWhere((c) => c.id == target.chapterId);
        if (i >= 0) return i;
      }
    }
    _indexChapters();
    final candidates = _chaptersByHref[href] ?? const [];
    if (candidates.length == 1) return candidates.single;
    if (candidates.contains(chapter)) return chapter;
    if (candidates.isNotEmpty) return candidates.first;
    final matches = pub.tocFlattened.where(
      (l) => l.href.split('#').first == href,
    );
    for (final link in matches) {
      for (final entry
          in book.navigation?.entries ?? const <BookNavigationEntry>[]) {
        if (entry.title == link.title) {
          final i = book.chapters.indexWhere(
            (c) => c.id == entry.target.chapterId,
          );
          if (i >= 0) return i;
        }
      }
      final i = book.chapters.indexWhere((c) => c.title == link.title);
      if (i >= 0) return i;
    }
    return chapter;
  }

  void activate() {
    if (_disposed || !_suspended) return;
    _suspended = false;
    _styleReady = false;
    _navigatorReady = false;
    _layoutAnchor = null;
    _hasSavedLocator = false;
    _appliedDecorationKeys.clear();
    _firstLocation = Completer<void>();
    initialLocator = null;
    _commands = Future.value();
    opening = _open();
    notifyListeners();
  }

  /// Start opening the EPUB while its details are on screen. The reader takes
  /// the same publication through the lifecycle queue if the user opens it.
  static Future<void> preparePublication(LocalBookStore books, int id) async {
    if (!Platform.isAndroid || _owner != null) return;
    final identity = books.readiumSourceIdentity(id);
    if (identity == null) return;
    final api = rd.FlutterReadium();
    final prepare = _lifecycle.then((_) async {
      if (_owner != null || books.readiumSourceIdentity(id) != identity) return;
      if (identical(_parked?.books, books) && _parked?.identity == identity) {
        return;
      }
      if (_parked != null) await _closeParked(api);
      final source = await _stagePublication(books, id);
      try {
        final publication = await api.openPublication(source.file.uri.toString());
        _parkPublication((books: books, identity: identity,
          staging: source.staging, publication: publication));
      } catch (_) {
        await _deleteStaging(source.staging);
        rethrow;
      }
    });
    _lifecycle = prepare.catchError((Object _) {});
    await _lifecycle;
  }

  static Future<({File file, Directory? staging})> _stagePublication(
    LocalBookStore books, int id,
  ) async {
    final managed = await books.managedEpubForReadium(id);
    if (managed != null) return (file: managed, staging: null);
    final staging = await (await getTemporaryDirectory()).createTemp('readium-render-');
    try {
      final file = File('${staging.path}/publication.epub');
      await books.copyEpubForReadium(id, file);
      return (file: file, staging: staging);
    } catch (_) {
      await _deleteStaging(staging);
      rethrow;
    }
  }

  static Future<void> _deleteStaging(Directory? staging) async {
    if (staging != null && await staging.exists()) {
      await staging.delete(recursive: true);
    }
  }

  static void _parkPublication(_ParkedPublication parked) {
    _parked = parked;
    _idlePublicationClose?.cancel();
    _idlePublicationClose = Timer(const Duration(seconds: 45), () {
      final close = _lifecycle.then((_) async {
        if (identical(_parked, parked) && _owner == null) {
          await _closeParked(rd.FlutterReadium());
        }
      });
      _lifecycle = close.catchError((Object _) {});
    });
  }

  Future<void> _open() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      if (_disposed) return;
      final acquire = _lifecycle.catchError((Object _) {}).then((_) async {
        if (_disposed) return;
        _sourceIdentity = books.readiumSourceIdentity(book.id);
        final parked = _parked;
        if (parked != null) {
          if (identical(parked.books, books) && parked.identity == _sourceIdentity) {
            try {
              // Open an inexpensive read lease again so a revoked grant or
              // changed original cannot silently reopen the staged revision.
              await books.validateReadiumOriginal(book.id);
              if (_disposed) return;
              final staged = parked.staging;
              if (staged == null || await File('${staged.path}/publication.epub').exists()) {
                if (_disposed) return;
                if (_staging?.path != staged?.path) await _deleteStaging(_staging);
                _idlePublicationClose?.cancel();
                _staging = staged;
                _parked = null;
                _owner = this;
                api.setDefaultPreferences(_preferences);
                publication = parked.publication;
                return;
              }
            } catch (_) {
              await _closeParked(api);
              rethrow;
            }
          }
          await _closeParked(api);
        }
        final staged = _staging == null ? null : File('${_staging!.path}/publication.epub');
        final File file;
        if (staged != null && await staged.exists()) {
          file = staged;
        } else {
          final source = await _stagePublication(books, book.id);
          await _deleteStaging(_staging);
          _staging = source.staging;
          file = source.file;
        }
        if (_disposed) return;
        final previous = _owner;
        if (previous != null) {
          await previous._events?.cancel();
          if (!previous._firstLocation.isCompleted)
            previous._firstLocation.complete();
          await previous._commands;
          await api.closePublication();
          previous.publication = null;
          previous._navigatorReady = false;
          previous._suspended = true;
          if (!previous._disposed) previous.notifyListeners();
        }
        _owner = this;
        api.setDefaultPreferences(_preferences);
        publication = await api.openPublication(file.uri.toString());
        _androidBackgroundId = null;
        _pagePaper = null;
        _paintedPalette.value = null;
        _backgroundRequest = null;
      });
      _lifecycle = acquire.catchError((Object _) {});
      await acquire;
      if (_disposed || _owner != this) return;
      final raw = _prefs!.getString(_key);
      if ((restoreLocator || _openedOnce) && raw != null) {
        try {
          final saved = rd.Locator.fromJson(
            jsonDecode(raw) as Map<String, dynamic>,
          );
          if (saved != null && chapterFor(saved) == chapter) {
            initialLocator = saved;
            _layoutAnchor = saved;
            _hasSavedLocator = true;
          }
        } catch (_) {}
      }
      final first = fromBeginning && !_openedOnce
          ? publication?.readingOrder.firstOrNull
          : linkForChapter(chapter);
      _openedOnce = true;
      if (initialLocator == null && first != null)
        initialLocator = publication!.locatorFromLink(first);
      _events = api.onTextLocatorChanged.listen((at) {
        if (!_navigating) unawaited(_receiveLocator(at));
      });
      notifyListeners();
    } catch (e) {
      error = 'EPUB 打开失败：$e';
      if (!_disposed) notifyListeners();
    }
  }

  static Future<void> _closeParked(rd.FlutterReadium api) async {
    _idlePublicationClose?.cancel();
    final parked = _parked;
    _parked = null;
    try {
      await api.closePublication();
    } finally {
      await _deleteStaging(parked?.staging);
    }
  }

  String? _stableVisualKey;
  int _nativeEventTicket = 0;
  Future<void> _receiveLocator(rd.Locator at) async {
    if (_disposed || _owner != this || _previewing || _landing || _navigating) return;
    if (!Platform.isAndroid || !_navigatorReady) { _located(at); return; }
    final ticket = ++_nativeEventTicket;
    try {
      final page = await native.invokeMapMethod<String, dynamic>('visualPage');
      if (_disposed || ticket != _nativeEventTicket || _previewing || _landing || _navigating || page == null) return;
      final key = page['key'] as String?;
      final url = page['url'] as String?;
      // A delayed SDK event is not a new rendered page. It may describe an old
      // preview, or the same last page using progression 1 instead of its start.
      if (url != null && !('/'+Uri.parse(url).pathSegments.join('/')).endsWith('/'+Uri.parse(at.href).pathSegments.join('/'))) return;
      if (key != null && key == _stableVisualKey && locator?.href == at.href && _appearance.mode.paginated) return;
      _stableVisualKey = key;
      _located(at);
    } catch (_) {
      if (!_disposed && ticket == _nativeEventTicket && !_previewing && !_landing && !_navigating) _located(at);
    }
  }

  bool _navigating = false;
  void _located(rd.Locator at) {
    final locationTicket = ++_locationTicket;
    if (_disposed || _owner != this || _previewing || _landing) return;
    if (!_firstLocation.isCompleted) _firstLocation.complete();
    if (_dragInFlight) {
      _dragLocation = at;
      return;
    }
    final sameResource = locator?.href == at.href;
    if (!sameResource) _scrollAtEnd = false;
    locator = at;
    chapter = chapterFor(at);
    fraction = at.locations?.progression ?? (sameResource ? fraction : 0);
    _navigatorReady = true;
    progress.value = fraction;
    onLocation(chapter, fraction, at.text?.highlight);
    if ((at.text?.highlight ?? '').trim().isEmpty &&
        Platform.isAndroid &&
        at.locations?.cssSelector != null) {
      unawaited(
        () async {
          final selector = jsonEncode(at.locations!.cssSelector);
          final raw = await native.invokeMethod<String>('evaluate', {
            'script':
                '(function(){var e=document.querySelector($selector);if(!e)return null;var c=e.cloneNode(true);c.querySelectorAll("rt,script,style").forEach(function(n){n.remove();});return (c.textContent||"").trim().slice(0,500);})()',
          });
          if (_disposed || locationTicket != _locationTicket || raw == null)
            return;
          final text = jsonDecode(raw);
          if (text is String && text.trim().isNotEmpty)
            onLocation(chapter, fraction, text);
        }().catchError((Object _) {}),
      );
    }
    persist();
    notifyListeners();
  }

  Future<void> _navigate(rd.Locator at, {
    int? transitionDirection, bool seek = false, bool chapterEntrance = false,
  }) async {
    _navigating = Platform.isAndroid;
    _nativeEventTicket++;
    try {
      await turns.navigate(() => _jumpToLocator(at, seek: seek),
        capture: () => _capturePage(allowNavigating: true),
        present: Platform.isAndroid ? () => native.invokeMethod<void>('present') : null,
        transitionDirection: transitionDirection, chapterEntrance: chapterEntrance);
    } finally {
      _navigating = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _jumpToLocator(rd.Locator at, {bool seek = false}) async {
    if (!Platform.isAndroid) {
      await api.goToLocator(at);
      return;
    }
    final moved = await native.invokeMethod<bool>('jump', {
      'locator': jsonEncode(at.toJson()),
      'seek': seek,
      'style': _fixedLayout == true ? null : _appliedStyleSignature,
    });
    if (moved != true) throw StateError('原书位置未能打开');
    await _waitForPageReady(stable: true, expectedHref: at.href);
    final visible = await _visibleLocator();
    if (visible != null) await _publishVisibleLocator(visible);
  }

  Future<void> _followBookLink(String href) async {
    if (_disposed || _owner != this || _navigating) return;
    onUserNavigation();
    _layoutAnchor = null;
    final ticket = ++_seekTicket;
    _interruptPreview();
    await command(() async {
      if (ticket != _seekTicket) return;
      final origin = locator;
      int? direction;
      _navigating = true;
      _nativeEventTicket++;
      try {
        await turns.navigate(() async {
          if (_disposed || _owner != this || ticket != _seekTicket) return;
          final moved = await native.invokeMethod<bool>('bookLink', {
            'href': href,
            'style': _fixedLayout == true ? null : _appliedStyleSignature,
          });
          if (_disposed || _owner != this) return;
          if (moved != true) {
            onAction('boundary', '原书链接的目标暂时无法定位');
          }
          final visible = await _visibleLocator();
          if (visible == null) return;
          if (moved == true) direction = _bookLinkDirection(origin, visible);
          await _publishVisibleLocator(visible);
        }, capture: () => _capturePage(allowNavigating: true),
          present: () => native.invokeMethod<void>('present'),
          landedDirection: () => direction);
      } on PlatformException {
        if (!_disposed) onAction('boundary', '原书链接的目标暂时无法定位');
      } finally {
        _navigating = false;
        if (!_disposed) notifyListeners();
      }
    }, waitForPreparation: false);
  }

  int? _bookLinkDirection(rd.Locator? origin, rd.Locator destination) {
    if (origin == null) return null;
    String resource(String href) => href.split('#').first.split('?').first;
    final from = resource(origin.href), to = resource(destination.href);
    if (from == to) {
      final previous = origin.locations?.progression;
      final current = destination.locations?.progression;
      if (previous == null || current == null || (previous - current).abs() < 0.00001) {
        return null;
      }
      return current.compareTo(previous);
    }
    final order = publication?.readingOrder;
    final start = order?.indexWhere((link) => resource(link.href) == from) ?? -1;
    final end = order?.indexWhere((link) => resource(link.href) == to) ?? -1;
    if (start >= 0 && end >= 0) return end.compareTo(start);
    return chapterFor(destination) < chapterFor(origin) ? -1 : 1;
  }

  Future<rd.Locator?> _visibleLocator() async {
    final raw = await native.invokeMethod<String>('locator');
    return raw == null ? null :
        rd.Locator.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> _publishVisibleLocator(rd.Locator visible) async {
    if (_disposed || _owner != this) return;
    final page = await native.invokeMapMethod<String, dynamic>('visualPage');
    if (_disposed || _owner != this) return;
    _stableVisualKey = page?['key'] as String?;
    _located(visible);
  }

  bool _matchesInitialLocation(rd.Locator? visible, rd.Locator saved) {
    if (visible == null || visible.href != saved.href) return false;
    final at = visible.locations;
    final target = saved.locations;
    if (at == null || target == null || target.progression == null) return false;
    if (target.cssSelector != null && target.cssSelector != at.cssSelector) {
      return false;
    }
    final fragments = target.toJson()['fragments'] as List?;
    final visibleFragments = at.toJson()['fragments'] as List?;
    if (fragments?.isNotEmpty == true &&
        !fragments!.every((fragment) => visibleFragments?.contains(fragment) == true)) {
      return false;
    }
    final highlight = saved.text?.highlight;
    if (highlight?.isNotEmpty == true && highlight != visible.text?.highlight) {
      return false;
    }
    return ((at.progression ?? -1) - target.progression!).abs() < 0.00001;
  }

  Future<void> seekProgress(double fraction) {
    final ticket = ++_seekTicket;
    _interruptPreview();
    return command(() async {
      final current = locator;
      if (ticket != _seekTicket || current == null) return;
      final json = current.toJson()
        ..remove('text')
        ..['locations'] = {'progression': fraction.clamp(0.0, 1.0)};
      final requested = rd.Locator.fromJson(json);
      if (requested != null) await _navigate(requested, seek: true);
    }, waitForPreparation: false);
  }

  Future<void> goBookEdge({required bool end, required bool animated}) {
    final ticket = ++_seekTicket;
    _layoutAnchor = null;
    _interruptPreview();
    onUserNavigation();
    return command(() async {
      if (ticket != _seekTicket) return;
      final publication = this.publication;
      final order = publication?.readingOrder;
      final link = end ? order?.lastOrNull : order?.firstOrNull;
      if (link == null) return;
      final position = publication?.locatorFromLink(link);
      if (position == null) return;
      final at = rd.Locator.fromJson(
        position.toJson()..['locations'] = {'progression': end ? 1.0 : 0.0},
      );
      if (at == null) return;
      await _navigate(
        at,
        seek: true,
        transitionDirection: animated ? (end ? 1 : -1) : null,
      );
    }, waitForPreparation: false);
  }

  Future<void> command(
    Future<void> Function() action, {
    bool waitForView = true,
    bool waitForPreparation = true,
  }) {
    final next = _commands.catchError((Object _) {}).then((_) async {
      await opening;
      if (_disposed || publication == null || _owner != this) return;
      if (waitForView) await _firstLocation.future;
      if (_disposed || _owner != this) return;
      if (waitForPreparation) await turns.whenPrepared;
      await action();
      error = null;
    });
    _commands = next.catchError((Object e) {
      error = '阅读操作失败：$e';
      if (!_disposed) notifyListeners();
    });
    return _commands;
  }

  bool _pagePending = false;
  Future<void> pageBy(int direction, {bool animated = true}) async {
    if (_disposed || _navigating || turns.waitingForEntry) return;
    if (_pagePending) {
      if (_heldDrag == null && _receivingDrag == null &&
          turns.turnExposedPage(direction, animated: animated)) {
        onUserNavigation();
      }
      return;
    }
    turns.requestTurn(direction);
    _pagePending = true;
    _pageIdle ??= Completer<void>();
    try {
      await command(() => turns.turn(direction, animated: animated), waitForPreparation: false);
    } finally {
      _completePageRequest();
    }
  }

  Future<bool> _canTurnPage(int direction) async {
    if (!Platform.isAndroid) return true;
    final allowed = await native.invokeMethod<bool>('canTurn', {'direction': direction}) ?? true;
    if (!allowed && !_disposed) onAction('boundary', direction < 0 ? '已到书籍首页' : '已到书籍末页');
    return allowed;
  }

  Future<bool> _stepPage(int direction, bool animated) async {
    if (_disposed || _owner != this) return false;
    if (Platform.isAndroid) {
      final previousHref = (_dragLocation ?? locator)?.href;
      final result = await native.invokeMapMethod<String, dynamic>('page', {
        'direction': direction,
        'animated': animated,
      });
      final raw = result?['locator'] as String?;
      final at = raw == null ? null : rd.Locator.fromJson(jsonDecode(raw));
      if (_dragInFlight && at != null) _dragLocation = at;
      // A newly loaded spine may install the app font after its first layout.
      // Keep the old sheet covering it until the destination geometry is stable.
      if (result?['resourceChanged'] == true ||
          (at != null && at.href != previousHref)) {
        await _waitForLayoutStable();
        final settled = await native.invokeMethod<String>('locator');
        final visible = settled == null
            ? null
            : rd.Locator.fromJson(jsonDecode(settled));
        if (visible != null) {
          if (_dragInFlight)
            _dragLocation = visible;
          else
            _located(visible);
        }
      }
      return result?['moved'] == true;
    } else if (direction > 0) {
      await api.goForward();
    } else {
      await api.goBackward();
    }
    return true;
  }

  Future<ReadiumPageFrame?> _previewPage(int direction, ReadiumPageFrame origin) async {
    ReadiumPageFrame? frame;
    var delivered = false;
    try {
      await _previewRun([direction], origin, (_, value) {
        frame = value;
        delivered = true;
      });
      if (!delivered) throw StateError('相邻页未能就绪');
      return frame;
    } catch (_) {
      frame?.dispose();
      rethrow;
    }
  }

  Future<void> _previewRun(
    List<int> offsets,
    ReadiumPageFrame origin,
    void Function(int offset, ReadiumPageFrame? frame) onFrame,
  ) async {
    if (_disposed || origin.anchor == null) return;
    final epoch = _previewEpoch;
    final direction = offsets.first.sign;
    var travelled = 0;
    var restorePosition = false;
    var atEdge = false;
    _previewing = true;
    try {
      try {
        final version = await native.invokeMethod<int>('previewVersion');
        for (final offset in offsets) {
          while (travelled < offset.abs() && !atEdge) {
            if (_disposed || epoch != _previewEpoch) return;
            atEdge = await native.invokeMethod<bool>('canTurn', {'direction': direction}) == false;
            if (_disposed || epoch != _previewEpoch) return;
            if (atEdge) break;
            restorePosition = true;
            final result = await native.invokeMapMethod<String, dynamic>('page', {
              'direction': direction,
              'animated': false,
            });
            if (result?['moved'] != true) return;
            travelled++;
            if (_disposed || epoch != _previewEpoch) return;
            if (travelled == offset.abs() || result?['resourceChanged'] == true) {
              await _waitForPageReady(previewVersion: version, stable: true, waitForPaint: false);
            }
          }
          if (atEdge) {
            onFrame(offset, null);
            continue;
          }
          for (var attempt = 0; attempt < 3; attempt++) {
            if (_disposed || epoch != _previewEpoch) return;
            final captured = await _capturePage();
            if (captured != null && captured.location != origin.location) {
              onFrame(offset, captured);
              break;
            }
            captured?.dispose();
            await Future<void>.delayed(const Duration(milliseconds: 16));
          }
        }
      } finally {
        // Keep the navigator behind the retained page for the entire run.
        // A newly committed turn can adopt its target without restoring twice.
        final destination = turns.pendingPage;
        if (!_disposed && (restorePosition || destination != null)) {
          if (!await _landFrame(destination ?? origin, publish: false)) {
            throw StateError('阅读位置未能恢复');
          }
          if (controls.value && !_disposed) {
            // Keep the visible page in place until the restored viewport has
            // reached Android's rendered surface, even when the menu opens.
            await native.invokeMethod<void>('present');
          }
          if (destination != null) turns.previewHandedOff();
        }
      }
    } finally {
      _previewing = false;
    }
  }

  Future<void> _waitForPageReady({
    String? anchor, int? previewVersion, bool stable = false, bool waitForPaint = true,
    String? expectedHref,
  }) async {
    final ready = await native.invokeMethod<bool>('ready', {
      'style': _fixedLayout == true ? null : _appliedStyleSignature,
      'stable': stable,
      'waitForPaint': waitForPaint,
      if (anchor != null) 'anchor': anchor,
      if (previewVersion != null) 'previewVersion': previewVersion,
      if (expectedHref != null) 'expectedHref': expectedHref,
    });
    if (ready != true) throw StateError('页面尚未就绪');
  }

  Future<bool> _landFrame(ReadiumPageFrame frame, {bool publish = true}) async {
    if (_disposed || frame.anchor == null) return false;
    _landing = true;
    try {
      final landed = await native.invokeMethod<bool>('land', {'anchor': frame.anchor}) == true;
      if (!landed) return false;
      await _waitForPageReady(anchor: frame.anchor);
      await native.invokeMethod<void>('paper', {'color': frame.paper.toARGB32()});
      if (publish) {
        _nativeEventTicket++;
        _pagePaper = frame.paper;
        final page = await native.invokeMapMethod<String, dynamic>('visualPage');
        _stableVisualKey = page?['key'] as String?;
      }
    } finally { _landing = false; }
    // Adopt the captured page locator only after its exact scroll position is restored.
    // Preview events never reach saved progress, chapter controls or reading statistics.
    if (publish && !_disposed) {
      final anchor = jsonDecode(frame.anchor!) as Map<String, dynamic>;
      final at = rd.Locator.fromJson(anchor['locator'] as Map<String, dynamic>);
      if (at != null) {
        if (_dragInFlight) { _dragLocation = at; } else { _located(at); }
      }
    }
    return true;
  }

  Future<void> waitForEntryPaint() async {
    if (!Platform.isAndroid) return;
    Future<void> pending;
    do {
      pending = _commands;
      await pending;
    } while (!_disposed && !identical(pending, _commands));
    if (_disposed || _owner != this || !ready) return;
    try {
      await _waitForPageReady(stable: true);
    } catch (_) {
      // Layout is already applied. A slow paint acknowledgement must not
      // leave the reading controls behind the loading view permanently.
    }
  }

  Future<ReadiumPageFrame?> _capturePage({bool allowNavigating = false}) async {
    if (!Platform.isAndroid || _disposed || _owner != this || !_styleReady || _paletteApplying)
      return null;
    if (_navigating && !allowNavigating) return null;
    final style = _preferencesTicket, palette = _paletteTicket;
    final pixels = await native.invokeMapMethod<String, dynamic>('capture', {
      'bands': _appearance.pageEffect == ReaderPageEffect.staggered,
      'vertical': _preferences.verticalText == true,
      'allowLateCapture': allowNavigating,
      if (_systemPaper case final paper? when _fixedLayout == true)
        'paper': paper.toARGB32(),
    });
    if (pixels == null) return null;
    final bytes = pixels['pixels'] as Uint8List;
    final width = pixels['width'] as int, height = pixels['height'] as int;
    if (width <= 0 || height <= 0 || bytes.length != width * height * 4)
      return null;
    final decoded = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      bytes,
      width,
      height,
      ui.PixelFormat.rgba8888,
      decoded.complete,
    );
    final image = await decoded.future;
    if (_disposed ||
        (_navigating && !allowNavigating) ||
        style != _preferencesTicket || palette != _paletteTicket) {
      image.dispose();
      return null;
    }
    final location = pixels['locator'] as String?;
    final at = location == null
        ? null
        : jsonDecode(location) as Map<String, dynamic>;
    final loc = at?['locations'] as Map?;
    final bands = (pixels['bands'] as List).map((e) {
      final r = (e as List).cast<num>();
      return Rect.fromLTRB(
        r[0].toDouble(),
        r[1].toDouble(),
        r[2].toDouble(),
        r[3].toDouble(),
      );
    }).toList();
    final color = (pixels['color'] as List).cast<num>();
    final frame = ReadiumPageFrame(
      image,
      pixels['identity'] as String? ??
          '${at?['href']}|${loc?['currentPage']}|${loc?['progression']}',
      bands,
      Color.fromARGB(255, color[0].round(), color[1].round(), color[2].round()),
      anchor: pixels['anchor'] as String?,
      returnBottoms: (pixels['returnBottoms'] as List?)?.cast<double>() ?? const [],
    );
    return frame;
  }

  rd.Locator? locationFor(
    int index, {
    double? progression,
    String? text,
    String? before,
    String? after,
  }) {
    final link = linkForChapter(index);
    if (link == null) return null;
    final base = publication!.locatorFromLink(link);
    if (base == null) return null;
    final json = base.toJson();
    if (text != null && text.trim().isNotEmpty) {
      json['text'] = {
        'highlight': text,
        if (before != null) 'before': before,
        if (after != null) 'after': after,
      };
      json['locations'] = {
        if (progression != null) 'progression': progression.clamp(0.0, 1.0),
      };
    } else if (progression != null) {
      json['locations'] = {'progression': progression.clamp(0.0, 1.0)};
    }
    return rd.Locator.fromJson(json);
  }

  int _seekTicket = 0;
  Future<bool> goTarget(BookReadingTarget target, {
    bool animated = false, bool chapterEntrance = false,
  }) async {
    final addresses = book.navigation?.targets.entries
        .where((entry) {
          final value = entry.value;
          return value.chapterId == target.chapterId &&
              value.paragraph == target.paragraph &&
              value.offset == target.offset;
        })
        .map((entry) => entry.key)
        .toSet();
    if (addresses == null || addresses.isEmpty) return false;
    String decoded(String href) {
      try {
        return Uri.decodeFull(href);
      } catch (_) {
        return href;
      }
    }

    final link = publication?.tocFlattened
        .where(
          (link) =>
              addresses.any((href) => decoded(href) == decoded(link.href)),
        )
        .firstOrNull;
    if (link == null) return false;
    final ticket = ++_seekTicket;
    _layoutAnchor = null;
    onUserNavigation();
    _interruptPreview();
    var applied = false;
    await command(() async {
      if (ticket != _seekTicket) return;
      final at = publication?.locatorFromLink(link);
      if (at == null) return;
      applied = true;
      final direction = chapterFor(at).compareTo(chapter);
      await _navigate(at, transitionDirection: animated ? (direction == 0 ? 1 : direction) : null,
        chapterEntrance: chapterEntrance && direction != 0);
    }, waitForPreparation: false);
    return applied;
  }

  Future<void> go(
    int index, {
    double? progression,
    String? text,
    String? before,
    String? after,
    Map<String, dynamic>? handoffLocator,
    bool animated = false,
    bool chapterEntrance = false,
  }) {
    final ticket = ++_seekTicket;
    return command(() async {
      if (ticket != _seekTicket) return;
      final at = _verifiedHandoffLocator(handoffLocator) ?? locationFor(
        index,
        progression: progression,
        text: text,
        before: before,
        after: after,
      );
      if (at == null) throw const FormatException('原书目录没有对应的阅读位置');
      final direction = index.compareTo(chapter);
      await _navigate(at, transitionDirection: animated ? (direction == 0 ? 1 : direction) : null,
        chapterEntrance: chapterEntrance && direction != 0);
    }, waitForPreparation: false);
  }

  rd.Locator? _verifiedHandoffLocator(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    try {
      final at = rd.Locator.fromJson(raw);
      if (at == null) return null;
      final href = Uri.decodeFull(at.href.split('#').first);
      final exists = publication?.readingOrder.any(
        (link) => Uri.decodeFull(link.href.split('#').first) == href,
      );
      return exists == true ? at : null;
    } catch (_) {
      return null;
    }
  }

  String _bookmarkKey(String id) => 'readium.bookmark.v1.${book.id}.$id';
  Future<void> rememberBookmark(String id, {bool selected = false}) async {
    final at = selected ? selectedLocator : locator;
    if (at != null)
      await _prefs?.setString(_bookmarkKey(id), jsonEncode(at.toJson()));
  }

  Future<bool> openBookmark(String id) async {
    await opening;
    final raw = _prefs?.getString(_bookmarkKey(id));
    if (raw == null) return false;
    try {
      final at = rd.Locator.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      if (at == null) return false;
      await command(() => _navigate(at));
      return true;
    } catch (_) {
      return false;
    }
  }

  int _marksRevision = 0;
  final _appliedDecorationKeys = <String, String>{};
  Future<void> decorations(String group, List<Map<String, dynamic>> marks) {
    final key = jsonEncode(marks);
    final previous = _appliedDecorationKeys[group];
    if (previous == key || (previous == null && marks.isEmpty)) {
      return Future<void>.value();
    }
    _appliedDecorationKeys[group] = key;
    _marksRevision++;
    return command(() async {
      if (Platform.isAndroid) {
        await native.invokeMethod<void>('decorations', {
          'group': group,
          'marks': marks,
        });
      } else {
        await api.applyDecorations(
          group,
          marks.map(rd.ReaderDecoration.fromJson).toList(),
        );
      }
    });
  }

  Map<String, dynamic>? mark({
    required String id,
    required int chapter,
    required String text,
    String? before,
    String? after,
    String style = 'highlight',
    int color = 0xffe9c75b,
  }) {
    final at = locationFor(chapter, text: text, before: before, after: after);
    if (at == null) return null;
    return {
      'id': id,
      'locator': at.toJson(),
      'style': {
        'style': style,
        'tint': '#${color.toRadixString(16).padLeft(8, '0').substring(2)}',
      },
    };
  }

  int _preferencesTicket = 0;
  rd.Locator? _layoutAnchor;
  EdgeInsets _viewportInsets = EdgeInsets.zero;
  int _paletteTicket = 0;
  bool _paletteApplying = false;
  int _paintRevision = 0;
  final _paintedPalette = ValueNotifier<(Brightness, Color)?>(null);
  ValueListenable<(Brightness, Color)?> get paintedPalette => _paintedPalette;
  String? _androidBackgroundId;
  (String, Future<String?>)? _backgroundRequest;
  Future<int?>? _paletteDispatch;
  bool get canRecolor => Platform.isAndroid && _navigatorReady && _styleReady;

  Future<void> recolor(
    ReaderPreferences prefs, {
    required bool dark,
    required Color selectionColor,
    required Future<File?> Function(String? id) backgroundFile,
    ColorScheme? systemPalette,
  }) async {
    if (_disposed || _owner != this) return;
    final ticket = ++_paletteTicket;
    // Slider ticks replace pending paints while the native view finishes one.
    if (_paletteDispatch case final pending?) {
      try {
        await pending;
      } catch (_) {
        // A later paint can replace a failed request.
      }
    }
    if (_disposed || _owner != this || ticket != _paletteTicket) return;
    final backgroundId = prefs.backgroundImage;
    String? backgroundScript;
    if (backgroundId != _androidBackgroundId) {
      String? asset;
      if (backgroundId != null) {
        final cached = _backgroundRequest;
        final request = cached?.$1 == backgroundId
            ? cached!.$2
            : () async {
                try {
                  final file = await backgroundFile(backgroundId);
                  return file == null ? null : await _dataUrl(file, 'image/png');
                } on FileSystemException {
                  return null;
                }
              }();
        _backgroundRequest = (backgroundId, request);
        asset = await request;
      }
      backgroundScript = 'window.__wenkuBackgroundAsset=${jsonEncode(asset)};';
    }
    if (_disposed || _owner != this || ticket != _paletteTicket) return;
    final paper = systemPalette?.surface ?? prefs.background(dark);
    final ink = systemPalette?.onSurface ?? prefs.controlForeground(dark);
    final text = dark ? Color.lerp(paper, ink, prefs.nightTextBrightness)! : ink;
    String cssColor(Color color, {double? alpha}) {
      final channels = '${(color.r * 255).round()},'
          '${(color.g * 255).round()},${(color.b * 255).round()}';
      return alpha == null ? 'rgb($channels)' : 'rgba($channels,$alpha)';
    }

    final selection = cssColor(selectionColor, alpha: selectionColor.a);
    final opacity = 1 - prefs.backgroundOpacity;
    final shade = cssColor(paper, alpha: dark ? opacity.clamp(.55, 1) : opacity);
    final overridePaper = dark || prefs.paper != ReaderPaper.system || systemPalette != null;
    final fit = switch (prefs.backgroundFit) {
      BoxFit.contain => 'contain',
      BoxFit.fill => '100% 100%',
      _ => 'cover',
    };
    final overrideImage = dark || prefs.paper != ReaderPaper.system;
    final script = '''
(function(){
  var root=document.documentElement,body=document.body;
  if(!body)return ${jsonEncode(cssColor(paper))};
  var tint=document.getElementById('wenku-reader-selection');
  if(!tint){
    tint=document.createElement('style');
    tint.id='wenku-reader-selection';
    (document.head||root).appendChild(tint);
  }
  var selectionStyle=${jsonEncode('::selection,body *::selection{background-color:$selection !important;}::highlight(reading-range){background-color:$selection;}')};
  if(tint.textContent!==selectionStyle)tint.textContent=selectionStyle;
  if(${_fixedLayout == true})return ${jsonEncode(cssColor(paper))};
  var authored=window.__wenkuAuthoredPaper;
  if(!authored){
    var b=getComputedStyle(body),r=getComputedStyle(root);
    var opaque=b.backgroundColor!=='rgba(0, 0, 0, 0)'&&b.backgroundColor!=='transparent';
    var paints=!!root.style.getPropertyValue('background-color');
    function paintsRoot(rules){
      for(var rule of Array.from(rules||[])){
        if(rule.selectorText&&rule.style){
          try{if(root.matches(rule.selectorText)&&(rule.style.background||rule.style.backgroundColor))return true;}catch(e){}
        }
        if(rule.cssRules&&(!rule.media||matchMedia(rule.conditionText||'all').matches)&&paintsRoot(rule.cssRules))return true;
      }
      return false;
    }
    for(var sheet of Array.from(document.styleSheets)){
      if(/readium_assets|readium-css/i.test(sheet.href||'')||/readium|wenku/i.test(sheet.ownerNode&&sheet.ownerNode.id||''))continue;
      try{if(paintsRoot(sheet.cssRules))paints=true;}catch(e){}
    }
    var source=b.backgroundImage!=='none'?b:r;
    authored=window.__wenkuAuthoredPaper={
      color:opaque?b.backgroundColor:(paints?r.backgroundColor:null),
      image:source.backgroundImage,size:source.backgroundSize,
      repeat:source.backgroundRepeat,position:source.backgroundPosition
    };
  }
  var paper=${jsonEncode(cssColor(paper))}, text=${jsonEncode(cssColor(text))};
  var requestedAsset=window.__wenkuBackgroundAsset;
  function paint(asset){
    if(window.__wenkuPendingPalette!==paint)return;
    var color=$overridePaper||asset?paper:(authored.color||paper);
    if($dark){
      root.style.setProperty('--USER__backgroundColor',paper);
      root.style.setProperty('--USER__textColor',text);
    }else{
      root.style.removeProperty('--USER__backgroundColor');
      root.style.removeProperty('--USER__textColor');
    }
    root.style.setProperty('background-color',color,'important');
    root.style.setProperty('--wenku-paper-shade',${jsonEncode(shade)});
    var source=asset||($overrideImage?'none':authored.image);
    if(window.__wenkuPaintedBackground!==source){
      window.__wenkuPaintedBackground=source;
      var image=asset?'linear-gradient(var(--wenku-paper-shade),var(--wenku-paper-shade)),url("'+asset+'")':source;
      root.style.setProperty('background-image',image,'important');
    }
    root.style.setProperty('background-size',asset?${jsonEncode(fit)}:authored.size);
    root.style.setProperty('background-repeat',asset?'no-repeat':authored.repeat);
    root.style.setProperty('background-position',asset?'center':authored.position);
    root.style.setProperty('background-attachment','fixed');
    body.style.setProperty('background-color','transparent','important');
    body.style.setProperty('background-image','none','important');
    window.__wenkuPendingPalette=null;
    return color;
  }
  window.__wenkuPendingPalette=paint;
  if(!requestedAsset||window.__wenkuPaintedBackground===requestedAsset){
    return paint(requestedAsset);
  }
  // Leave the old paper in place until the new image can be drawn. Slider
  // changes share the pending decode and only the latest palette may commit.
  var pending=window.__wenkuBackgroundDecode;
  if(!pending||pending.asset!==requestedAsset){
    var image=new Image();
    var ready;
    if(typeof image.decode==='function'){
      image.src=requestedAsset;
      ready=image.decode();
    }else{
      ready=new Promise(function(resolve,reject){
        image.onload=resolve;
        image.onerror=reject;
        image.src=requestedAsset;
      });
    }
    pending=window.__wenkuBackgroundDecode={
      asset:requestedAsset, ready:ready.then(function(){return true;},function(){return false;})
    };
  }
  pending.ready.then(function(ready){paint(ready?requestedAsset:null);});
  return 'pending '+paper;
})();''';
    final repaint = canRecolor;
    _paletteApplying = true;
    if (repaint) {
      _interruptPreview();
      // A speculative turn uses the same native WebView. Let it return to
      // the visible locator before changing any paint colors.
      await turns.whenPrepared;
    }
    if (_disposed || _owner != this || ticket != _paletteTicket) return;
    final palette = (dark ? Brightness.dark : Brightness.light, paper);
    try {
      final applied = native.invokeMethod<int>('palette', {
        'paper': paper.toARGB32(),
        if (backgroundScript != null) 'backgroundScript': backgroundScript,
        'awaitPaint': repaint && _paintedPalette.value != palette,
        if (systemPalette != null) 'darkSelectionPalette': dark,
        'script': script,
      });
      _paletteDispatch = applied;
      final color = await applied;
      if (!_disposed && _owner == this) _androidBackgroundId = backgroundId;
      if (!_disposed && ticket == _paletteTicket) {
        _pagePaper = color == null ? paper : Color(color);
        _paintRevision++;
        _paintedPalette.value = palette;
      }
    } finally {
      _paletteDispatch = null;
      if (!_disposed && ticket == _paletteTicket) {
        _paletteApplying = false;
        if (repaint) notifyListeners();
      }
    }
  }

  Future<void> preferences(
    ReaderPreferences prefs, {
    required double fontSize,
    required double lineHeight,
    required bool dark,
    required Color selectionColor,
    ColorScheme? systemPalette,
    required String? fontFamily,
    required bool useBookFont,
    required EdgeInsets viewportInsets,
    bool defaultsOnly = false,
    File? fontFile,
    required Future<File?> Function(String? id) backgroundFile,
    Set<String> hiddenLanguages = const {},
    String? onlyLanguage,
  }) {
    final ticket = ++_preferencesTicket;
    _viewportInsets = viewportInsets;
    motionPreferences(prefs, dark, systemPalette: systemPalette);
    final paperColor = systemPalette?.surface ?? prefs.background(dark);
    final darkPaper = prefs.darkPaper(dark);
    final ink = systemPalette?.onSurface ?? prefs.controlForeground(dark);
    final textColor = darkPaper ? Color.lerp(paperColor, ink, prefs.nightTextBrightness) : ink;
    final useReadiumColors = !Platform.isAndroid && (darkPaper || systemPalette != null);
    final requestedAnchor = defaultsOnly ? null : (_layoutAnchor ??= locator);
    final nextPreferences = rd.EPUBPreferences(
      publisherStyles: true,
      fontSize: fontSize / 18,
      lineHeight: lineHeight,
      fontFamily: useBookFont ? null : fontFamily,
      textNormalization: useBookFont ? false : null,
      fontWeight: switch (prefs.textWeight) {
        ReaderTextWeight.regular => useBookFont ? null : 1.0,
        ReaderTextWeight.medium => 1.25,
        ReaderTextWeight.bold => 1.5,
      },
      scroll: prefs.mode == ReaderMode.scroll,
      verticalText: prefs.mode == ReaderMode.vertical,
      pageMargins: 0,
      paragraphIndent: prefs.indent ? 2 : null,
      paragraphSpacing: prefs.paragraphGapOverride
          ? prefs.paragraphGap / fontSize
          : null,
      letterSpacing: prefs.letterSpacing / fontSize,
      textAlign: prefs.justify ? TextAlign.justify : null,
      textColor: useReadiumColors ? textColor : null,
      // Readium pairs text/background overrides for a readable night palette.
      // Daytime paper is applied only to the page, preserving publisher boxes.
      backgroundColor: useReadiumColors ? paperColor : null,
    );
    // Set before the platform view is constructed, including its scroll mode.
    _preferences = nextPreferences;
    api.setDefaultPreferences(nextPreferences);
    if (defaultsOnly) return Future<void>.value();
    return command(() async {
      if (ticket != _preferencesTicket) return;
      final anchor = _layoutAnchor ?? requestedAnchor;
      _styleReady = false;
      notifyListeners();
      await api.setEPUBPreferences(nextPreferences);
      if (Platform.isAndroid) {
        await native.invokeMethod<void>('viewportInsets', {
          'left': viewportInsets.left,
          'top': viewportInsets.top,
          'right': viewportInsets.right,
          'bottom': viewportInsets.bottom,
        });
        _fixedLayout ??=
            await native.invokeMethod<bool>('fixedLayout') ?? false;
        _appliedStyleSignature = '${identityHashCode(this)}:$ticket';
        final css = StringBuffer(
          'body{box-sizing:border-box;'
          'padding:0 ${prefs.rightMargin}px 0 ${prefs.leftMargin}px !important;'
          '-webkit-box-decoration-break:clone;box-decoration-break:clone;line-height:$lineHeight !important;}',
        );
        // These single-image leaves can rotate landscape art after it loads.
        // Fit the rotated bounds and keep its pre-transform box out of pagination.
        css.write('''
body > .kuchie.duokan-image-single:has(> img:only-child){
  container-type:size;
  width:100%;height:90vh;min-width:0;
  overflow:clip;
}
body > .kuchie.duokan-image-single > img:only-child{
  display:block;flex:none;
  width:auto;height:auto;
  max-width:100cqw !important;max-height:100cqh !important;
}
body > .kuchie.duokan-image-single > img.change:only-child{
  max-width:100cqh !important;max-height:100cqw !important;
}''');
        // Keep the publisher's centered title and credits outside prose
        // alignment overrides. Indenting a full-width image overflows its column.
        css.write('''
body > .center:has(+ .textbox > .p-author):has(+ .textbox > .p-illust) > .tilh:has(> img),
body > .center:has(> .tilh > img) + .textbox:has(> .p-author):has(> .p-illust) > p{
  text-indent:0 !important;
  text-align:center !important;
}
@media (max-height:550px){
  body > .center:has(> .tilh > img):has(+ .textbox > .p-author):has(+ .textbox > .p-illust){
    margin-top:min(3em,9vh)!important;
  }
  body > .center:has(> .tilh > img) + .textbox:has(> .p-author):has(> .p-illust){
    padding-bottom:min(5em,8vh);
  }
}''');
        if (prefs.indent) css.write('p{text-indent:2em !important;}');
        if (prefs.justify) css.write('p{text-align:justify !important;}');
        if (prefs.paragraphGapOverride)
          css.write(
            'p{margin-block-start:0 !important;margin-block-end:${prefs.paragraphGap}px !important;}',
          );
        if (prefs.letterSpacing != .1)
          css.write(
            'body{letter-spacing:${prefs.letterSpacing}px !important;}',
          );
        if (prefs.textWeight != ReaderTextWeight.regular)
          css.write(
            'body{font-weight:${prefs.textWeight.weight.value} !important;}',
          );
        if (prefs.verticalLatinOrientation ==
            ReaderVerticalLatinOrientation.upright)
          css.write('body{text-orientation:upright !important;}');
        if (!useBookFont && fontFile != null && fontFamily != null) {
          final data = await _dataUrl(fontFile, 'font/ttf');
          final family = jsonEncode(fontFamily);
          css.write(
            '@font-face{font-family:$family;src:url("$data");}body,body *:not(code):not(pre){font-family:$family !important;}',
          );
        }
        // Native EPUB language tags stay intact; only the user's explicit filter hides them.
        for (final language in hiddenLanguages) {
          final code = language.replaceAll(RegExp('[^a-zA-Z0-9-]'), '');
          if (code.isNotEmpty)
            css.write(
              '[lang="$code"],[xml\\:lang="$code"]{display:none !important;}',
            );
        }
        if (onlyLanguage != null) {
          final code = onlyLanguage.replaceAll(RegExp('[^a-zA-Z0-9-]'), '');
          if (code.isNotEmpty)
            css.write(
              'body [lang]:not([lang|="$code"]){display:none !important;}',
            );
        }
        if (ticket != _preferencesTicket) return;
        await native.invokeMethod<String>('style', {
          'script':
              '''(function(){
                var root=document.documentElement,body=document.body;
                if(!body||${_fixedLayout == true})return;
                if(${useBookFont}){
                  root.style.removeProperty('--USER__fontFamily');
                  root.style.removeProperty('--USER__fontOverride');
                }
                if(!window.__wenkuPageReady)window.__wenkuPageReady=function(){
                  // Off-screen images in this chapter can finish independently.
                  if(document.readyState==='loading')return false;
                  var ready=true,w=innerWidth,h=innerHeight;
                  for(var img of Array.from(document.images)){
                    var r=img.getBoundingClientRect();
                    var nearby=r.right>-w&&r.left<2*w&&r.bottom>-h&&r.top<2*h;
                    if(!nearby||getComputedStyle(img).visibility!=='visible')continue;
                    var visible=r.right>0&&r.left<w&&r.bottom>0&&r.top<h;
                    if(img.loading==='lazy')img.loading='eager';
                    if(!img.complete){if(visible)ready=false;continue;}
                    if(!img.naturalWidth||!img.decode)continue;
                    var src=img.currentSrc||img.src;
                    if(img.__wenkuDecoded===src)continue;
                    if(visible)ready=false;
                    if(img.__wenkuDecoding!==src){
                      img.__wenkuDecoding=src;
                      (function(image,url){image.decode().catch(function(){}).then(function(){image.__wenkuDecoded=url;});})(img,src);
                    }
                  }return ready;
                };
                if(!window.__wenkuImageLoadHook){
                  window.__wenkuImageLoadHook=true;
                  window.addEventListener('load',function(){window.__wenkuPageReady();},{once:true});
                }
                window.__wenkuPageReady();
                var signature=${jsonEncode(_appliedStyleSignature)};
                if(window.__wenkuAppliedStyle===signature)return;
                window.__wenkuAppliedStyle=signature;
                var s=document.getElementById("wenku-reader-preferences");
                if(s)s.remove();
                s=document.createElement('style');s.id='wenku-reader-preferences';
                s.textContent=${jsonEncode(css.toString())};
                document.head.appendChild(s);
                body.style.setProperty('padding','0 ${prefs.rightMargin}px 0 ${prefs.leftMargin}px','important');
              })();''',
        });
      }
      if (Platform.isAndroid) {
        if (ticket != _preferencesTicket) return;
        await recolor(prefs, dark: dark, selectionColor: selectionColor,
          systemPalette: systemPalette, backgroundFile: backgroundFile);
        await _waitForLayoutStable(ticket: ticket);
      }
      if (anchor != null && ticket == _preferencesTicket) {
        final openingLocation = identical(anchor, initialLocator);
        final visible = Platform.isAndroid && openingLocation
            ? await _visibleLocator() : null;
        if (!Platform.isAndroid) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        if (ticket == _preferencesTicket &&
            !_disposed &&
            _owner == this &&
            identical(_layoutAnchor, anchor)) {
          final locations = anchor.locations;
          if (_matchesInitialLocation(visible, anchor)) {
            await _publishVisibleLocator(visible!);
          } else {
            await _navigate(anchor, seek: openingLocation &&
                locations?.progression != null &&
                locations?.cssSelector == null &&
                (anchor.text?.highlight ?? '').isEmpty);
          }
          _layoutAnchor = null;
        }
      }
    }, waitForView: false).whenComplete(() {
      if (!_disposed && ticket == _preferencesTicket) {
        _styleReady = true;
        persist();
        notifyListeners();
      }
    });
  }

  Future<void> _waitForLayoutStable({int? ticket}) async {
    String? previous;
    var stable = 0;
    for (
      var i = 0;
      i < 60 && !_disposed && (ticket == null || ticket == _preferencesTicket);
      i++
    ) {
      final sample = await native.invokeMethod<String>('evaluate', {
        'script':
            '(function(){document.body.offsetHeight;return (window.__wenkuPageReady&&!window.__wenkuPageReady()?"pending":document.fonts.status)+"|"+innerWidth+"|"+innerHeight+"|"+document.documentElement.scrollWidth+"|"+document.documentElement.scrollHeight+"|"+scrollX+"|"+scrollY+"|"+getComputedStyle(document.body).fontSize+"|"+(window.__wenkuAppliedStyle||"")+"|"+getComputedStyle(document.documentElement).backgroundColor+"|"+(document.body.textContent.trim()?"text":"image");})()',
      });
      final styled = sample != null &&
          (_fixedLayout == true ||
              _appliedStyleSignature == null ||
              sample.contains(_appliedStyleSignature!));
      if (styled && sample.contains('loaded') && sample == previous) {
        stable++;
      } else {
        stable = 0;
      }
      if (stable >= (sample?.contains('|image') == true ? 1 : 2)) {
        final rgb = RegExp(r'rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)').firstMatch(sample!);
        if (rgb != null) {
          final paper = _systemPaper ?? (rgb[4] != null && double.parse(rgb[4]!) == 0
              ? _appearance.background(_dark)
              : Color.fromARGB(255, int.parse(rgb[1]!), int.parse(rgb[2]!), int.parse(rgb[3]!)));
          await native.invokeMethod<void>('paper', {'color': paper.toARGB32()});
          if (!_disposed && _pagePaper != paper) {
            _pagePaper = paper;
            notifyListeners();
          }
        }
        return;
      }
      previous = sample;
      await Future<void>.delayed(const Duration(milliseconds: 32));
    }
  }

  final _dataUrls = <String, Future<String>>{};
  Future<String> _dataUrl(File file, String mime) =>
      _dataUrls.putIfAbsent(file.path, () async {
        if (_dataUrls.length > 2) _dataUrls.remove(_dataUrls.keys.first);
        return 'data:$mime;base64,${base64Encode(await file.readAsBytes())}';
      });

  Future<void> scrollBy(double pixels) => command(() async {
    if (!Platform.isAndroid) return;
    final result = await native.invokeMethod<String>('evaluate', {
      'script':
          '(function(){window.scrollBy(0,${pixels.toStringAsFixed(3)});var e=document.scrollingElement||document.documentElement;return e.scrollTop+e.clientHeight>=e.scrollHeight-1;})()',
    });
    _scrollAtEnd = result == 'true';
  });
  void persist() {
    if (initialLocator != null && identical(_layoutAnchor, initialLocator)) return;
    final at = locator;
    final prefs = _prefs;
    if (at == null || prefs == null) return;
    _saves = _saves
        .catchError((Object _) {})
        .then((_) async {
          if (!await prefs.setString(_key, jsonEncode(at.toJson())))
            throw StateError('EPUB 位置未保存');
        })
        .catchError((Object e) {
          error = '阅读位置保存失败：$e';
          if (!_disposed) notifyListeners();
        });
  }

  bool get useSnapshots => Platform.isAndroid && _appearance.mode.paginated &&
      _appearance.pageEffect != ReaderPageEffect.none;

  Widget view() {
    if (_suspended) return const SizedBox.expand();
    if (publication == null) {
      if (error case final message?) return Center(child: Text(message));
      return const ReaderLoadingIndicator();
    }
    return ReadiumPageSurface(
      controller: turns,
      frameKey:
          "${locator?.href}|$fraction|$_preferencesTicket|$_paintRevision|$_marksRevision|$_styleReady|${_appearance.pageEffect}",
      layoutKey: '$_preferencesTicket|$_marksRevision|$_styleReady|${_appearance.pageEffect}',
      preferences: _appearance,
      paper: pagePaper,
      capture: _capturePage,
      step: _stepPage,
      onPageTurn: onPageTurn,
      coverInitialEntry: coverInitialEntry,
      canTurn: _canTurnPage,
      preview: useSnapshots ? _previewPage : null,
      previewRun: useSnapshots ? _previewRun : null,
      land: (frame) => _landFrame(frame),
      lookAhead: 4,
      rightToLeft: _rightToLeft,
      refreshRateLimit: _refreshRateLimit,
      onPrioritize: _interruptPreview,
      canWarm: () => !controls.value && !_paletteApplying,
      onTurnAvailable: _continueHeldDrag,
      onBlockedCenterTap: () => controls.value = !controls.value,
      replayTap: (point) => native.invokeMethod<void>('tap', {'x': point.dx, 'y': point.dy}),
      replayPress: Platform.isAndroid
          ? (phase, point) => native.invokeMethod<void>('press', {
              'phase': phase, 'x': point.dx, 'y': point.dy,
            })
          : null,
      onRetainedDrag: useSnapshots
          ? (event) => _pageDrag(event, source: _ReaderDragSource.retained)
          : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: !_styleReady,
            child: Opacity(
              opacity: _styleReady ? 1 : 0,
              child: rd.ReadiumReaderWidget(
                key: _viewKey,
                publication: publication!,
                initialLocator: initialLocator,
                appContentPadding: _viewportInsets,
                shouldShowControls: controls,
                // Android forwards only unhandled Readium taps through InputListener.
                // Links, footnotes, annotations and selection handles retain their taps.
                onReaderTap: onTap,
                onReaderDrag: _pageDrag,
                onExternalLinkActivated: (href) => onAction('externalLink', href),
                onBookLinkActivated: (href) => unawaited(_followBookLink(href)),
                onFootnote: (markup) => onAction('note', markup),
                onUserNavigation: () {
                  _layoutAnchor = null;
                  _seekTicket++;
                  onUserNavigation();
                },
                selectionActions: const [
                  rd.SelectionAction(id: 'copy', title: '复制'),
                  rd.SelectionAction(id: 'bookmark', title: '书签'),
                  rd.SelectionAction(id: 'dictionary', title: '词典'),
                  rd.SelectionAction(id: 'illustrations', title: '插图'),
                ],
                allowedDefaultActions: const {},
                onImageTapped: (image) => onAction('image', image.href),
                onTextSelected: (e) {
                  selectedLocator = e.locator;
                  _seekTicket++;
                  onUserNavigation();
                },
                onSelectionAction: (e) {
                  selectedLocator = e.locator;
                  onAction(e.actionId, e.selectedText ?? '');
                },
                onDecorationInteraction: (e) {
                  if (e.group == 'wenku-annotations')
                    onAnnotation(e.decorationId);
                },
                goBackwardSemanticLabel: '上一页',
                goForwardSemanticLabel: '下一页',
                toggleShowControlsSemanticLabel: '切换阅读控件',
              ),
            ),
          ),
          if (!_styleReady && !coverInitialEntry)
            const ReaderLoadingIndicator(),
        ],
      ),
    );
  }

  @override
  void dispose() {
    if (Platform.isAndroid) FrameRateSettings.shared.removeListener(_frameRateChanged);
    _disposed = true;
    _paintedPalette.dispose();
    persist();
    unawaited(_events?.cancel());
    if (!_firstLocation.isCompleted) _firstLocation.complete();
    unawaited(
      opening.then((_) {
        final release = _lifecycle.catchError((Object _) {}).then((_) async {
          await _commands;
          if (_owner == this) {
            _owner = null;
            final identity = _sourceIdentity;
            final opened = publication;
            if (Platform.isAndroid && identity != null && opened != null) {
              try {
                await native.invokeMethod<void>('parkPublication');
                _parkPublication((books: books, identity: identity,
                  staging: _staging, publication: opened));
                _staging = null;
              } catch (_) {
                await api.closePublication();
              }
            } else {
              await api.closePublication();
            }
          }
          await _saves;
          if (_staging != null) await _staging!.delete(recursive: true);
        });
        _lifecycle = release.catchError((Object _) {});
      }),
    );
    turns.dispose();
    controls.dispose();
    progress.dispose();
    super.dispose();
  }
}
