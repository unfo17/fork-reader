import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_ui.dart';
import 'user_fonts.dart' show bookOriginalFont;
import 'readium_reader_page.dart';
import 'app_window_insets.dart';
import 'app_search_field.dart';
import 'cover_images.dart';
import 'my_page.dart';
import 'illustration_layout_page.dart';
import 'illustration_placement.dart';
import 'automatic_illustrations.dart';
import 'local_book_series.dart';
import 'local_book_batch_page.dart';
import 'app_interactions.dart';
import 'author_works_page.dart';
import 'archive_carousel.dart';
import 'book_collection_layout.dart';
import 'book_collection_mode.dart';
import 'book_shelf_preferences.dart';
import 'book_shelf_content_preferences.dart';
import 'book_shelf_content_projection.dart';
import 'book_collection_view_options.dart';
import 'book_collection_region_toolbar.dart';
import 'book_collection_grid.dart';
import 'book_grid_density.dart';
import 'book_categories.dart';
import 'bookshelf_scope.dart';
import 'book_source_badge.dart';
import 'book_search.dart';
import 'blocked_tags_controls.dart';
import 'catalog.dart';
import 'glass_dock.dart';
import 'home_navigation.dart';
import 'library_state.dart';
import 'github_reading_sync.dart';
import 'reading_activity.dart';
import 'reading_moment_cover.dart';
import 'reading_moments.dart';
import 'reading_moments_ui.dart';
import 'reading_visual_theme.dart';
import 'library_toolbar.dart';
import 'library_workspace.dart';
import 'library_reflow.dart';
import 'library_search_repository.dart';
import 'listening/controller.dart';
import 'listening/models.dart' show hasSpeechText, ListeningPhase;
import 'listening/widgets.dart';
import 'listening/reader_target.dart';
import 'local_platform.dart';
import 'local_books.dart';
import 'local_library_page.dart';
import 'local_library_preferences.dart';
import 'local_book_editor.dart';
import 'local_book_importer.dart';
import 'local_text_reference.dart';
import 'local_text_recovery.dart';
import 'native_effects.dart' show NativeGlassGroup;
import 'lan_handoff_widgets.dart';
import 'lan_reading_sync.dart';
import 'network_status.dart';
import 'novalpie_page.dart';
import 'novalpie_repository.dart';
import 'novalpie_session.dart';
import 'novel_feed_controller.dart';
import 'offline_repository.dart';
import 'offline_widgets.dart';
import 'reader_catalogue.dart';
import 'reader_chrome.dart';
import 'reader_tap_surface.dart';
import 'reader_touch_surface.dart';
import 'reader_article_boundary.dart';
import 'reader_appearance.dart';
import 'reader_handoff_navigation.dart';
import 'reader_background.dart';
import 'reader_content.dart';
import 'reader_chapter_heading.dart';
import 'reader_rich_content.dart';
import 'reader_scroll_stream.dart';
import 'discovery_filters.dart';
import 'dock_layout.dart';
import 'reader_follow_scroll.dart';
import 'reader_listening_follow.dart';
import 'reader_illustrations.dart';
import 'reader_volume_illustrations.dart';
import 'local_image_layout.dart';
import 'reader_find.dart';
import 'reader_book_find.dart';
import 'reader_annotations.dart';
import 'reader_annotation_editor.dart';
import 'reader_embedded_vertical.dart';
import 'reader_pagination.dart';
import 'reader_paged_view.dart';
import 'reader_vertical_text.dart';
import 'reader_reflow.dart';
import 'reader_turn_motion.dart';
import 'reader_selection.dart';
import 'reader_underline.dart';
import 'reader_dictionary.dart';
import 'reader_landing_highlight.dart';
import 'reader_tools.dart';
import 'reader_status.dart';
import 'reader_scroll_location.dart';
import 'reader_source_progress.dart';
import 'reader_preferences.dart';
import 'reader_text.dart';
import 'reading_history.dart';
import 'auto_novel_repository.dart';
import 'source_account_page.dart';
import 'source_extension_page.dart';
import 'source_extensions.dart';
import 'source_community.dart';
import 'auto_novel_downloads.dart';
import 'glass_choices.dart';
import 'recent_searches.dart';
import 'ui_notifiers.dart';
import 'route_identity.dart';
import 'feature_pages.dart';
import 'wenku_features.dart';
import 'review_pages.dart';
import 'wenku_reviews.dart';
import 'updates/release_notices.dart' show appDisplayName;

export 'app_ui.dart' show sectionHeader;

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.state,
    required this.repository,
    this.network,
  });
  final LibraryState state;
  final NovelRepository repository;
  final NetworkStatus? network;

  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> with TickerProviderStateMixin {
  void openShelf() {
    if (_searchOpen) _closeSearch();
    _selectTab(_navigation.destination(1));
  }

  late final _navigation = HomeNavigation(
    widget.state,
    widget.network,
    discoveryAvailable: _autoNovel != null,
    onlineAccount: _autoNovel?.discoveryAccount,
  );
  late List<int> _visibleTabs;
  final _visitedTabs = <int>{};
  AppLifecycleListener? _onlineLifecycle;
  bool _catalogStarted = false;
  static final _scrollPlatforms = TargetPlatform.values.toSet();
  late final _tabScrolls = [
    for (var i = 0; i < _dockItems.length; i++)
      ScrollController(debugLabel: 'home-tab-$i'),
  ];
  final _searchScroll = ScrollController(debugLabel: 'home-search');
  static const _dockItems = [
    GlassDockItem(CupertinoIcons.house, '发现'),
    GlassDockItem(CupertinoIcons.book, '书架', symbol: ArchiveSymbol.shelf),
    GlassDockItem(CupertinoIcons.folder, '本地'),
    GlassDockItem(CupertinoIcons.person_crop_circle, '我的'),
  ];
  late final _catalog = NovelFeedController(
    widget.repository,
    initialItems: 60,
  );
  AutoNovelRepository? get _autoNovel => switch (widget.repository) {
    OfflineNovelRepository(remote: final AutoNovelRepository source) => source,
    _ => null,
  };
  late final _searchFeed = NovelFeedController(widget.repository, search: true)
    ..searchField = _autoNovel?.searchModes.first ?? BookSearchField.title;
  LocalBookStore? get _localBooks => widget.repository is OfflineNovelRepository
      ? (widget.repository as OfflineNovelRepository).local
      : null;
  late final _shelfSearch = NovelFeedController(
    LibrarySearchRepository(
      source: widget.repository,
      state: widget.state,
      local: _localBooks,
      cachedOnly: () => _navigation.readableShelfOnly,
    ),
    search: true,
  )..searchField = BookSearchField.title;
  late final _localSearch = NovelFeedController(
    LibrarySearchRepository(
      source: widget.repository,
      state: widget.state,
      local: _localBooks,
      localOnly: true,
    ),
    search: true,
  )..searchField = BookSearchField.title;
  int _searchScope = 0;
  NovelFeedController get _activeSearch => switch (_searchScope) {
    1 => _shelfSearch,
    2 => _localSearch,
    _ => _searchFeed,
  };
  final _localLibrary = LocalLibraryController();
  List<Widget> _pageWidgets = const [];
  List<WidgetBuilder> _headers = const [];
  int _tab = 0;
  double _tabDirection = 1;
  int? _outgoingTab;
  bool _searchOpen = false;
  bool _searchMounted = false;
  bool _searchCovered = false;
  bool _searchFocusPending = false;
  final _searchText = TextEditingController();
  final _searchFocus = FocusNode(
    debugLabel: 'inline-search',
    canRequestFocus: false,
  );
  bool _searchStarted = false;
  bool? _routeCurrent;
  String _lastRecordedSearch = '';
  late final AnimationController _searchExpansion =
      AnimationController(
        vsync: this,
        duration: NovelMotion.enter,
        reverseDuration: NovelMotion.exit,
      )..addStatusListener((status) {
        if (!mounted) return;
        if (status == AnimationStatus.dismissed && !_searchOpen) {
          setState(() => _searchMounted = false);
        } else if (status == AnimationStatus.completed && _searchOpen) {
          setState(() => _searchCovered = true);
          _focusOpenedSearch();
        }
      });
  late final AnimationController _pageTransition =
      AnimationController(vsync: this, duration: NovelMotion.enter, value: 1)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _outgoingTab = null);
          }
        });

  @override
  void initState() {
    super.initState();
    _visibleTabs = _navigation.tabs;
    _tab = _navigation.destination(widget.state.startPage.index);
    _visitedTabs.add(_tab);
    _navigation.addListener(_navigationChanged);
    _autoNovel?.discoveryAccount.addListener(_onlineAccountChanged);
    if (_autoNovel?.novalPieSession != null) {
      _onlineLifecycle = AppLifecycleListener(onResume: _resumeNovalPie);
    }
    _searchText.addListener(_searchEdited);
    _searchFeed.addListener(_searchSucceeded);
    widget.state.blockedTagsChanges.addListener(_blockedTagsChanged);
    _blockedTagsChanged();
    if (widget.repository case final OfflineNovelRepository offline) {
      unawaited(offline.loadCache().catchError((Object _) {}));
    }
    final repository = widget.repository;
    final discovery = DiscoverPage(
      books: const [],
      state: widget.state,
      repository: repository,
      onSearch: _openSearch,
      showHeader: false,
      compactMainPageControls: true,
      feed: _catalog,
      onOpenConnectorCatalogue: _openConnectorCatalogue,
      onSourceChanged: () {
        if (_autoNovel case final source?) _syncSearchMode(source);
        _searchStarted = false;
        unawaited(_searchFeed.reloadSource(load: false));
      },
    );
    final settings = MyPage(
      state: widget.state,
      repository: repository,
      onOpenSourceExtensions: _autoNovel != null ? discovery.openExtensions : null,
      onOpenReadingHistory: (context) =>
          openReadingHistory(context, widget.state, repository),
      cachePageBuilder: repository is OfflineNovelRepository
          ? (_) => OfflineCachePage(
              repository: repository,
              reduceMotion: widget.state.reduceMotion,
              onOpen: (context, novel) => openDetail(
                context, novel, widget.state, repository, fromCache: true,
              ),
            )
          : null,
      showHeader: false,
    );
    final shelf = ShelfPage(
      books: const [],
      state: widget.state,
      repository: repository,
      showHeader: false,
      compactMainPageControls: true,
      onSearch: _openSearch,
      navigation: _navigation,
    );
    final local = widget.repository is OfflineNovelRepository
        ? (widget.repository as OfflineNovelRepository).local
        : null;
    final localPage = local == null
        ? null
        : LocalLibraryPage(
            books: local,
            state: widget.state,
            controller: _localLibrary,
            showHeader: false,
            compactMainPageControls: true,
            onSearch: _openSearch,
            onOpen: (page, book) => openDetail(
              page,
              book,
              widget.state,
              widget.repository,
              entry: ReadingEntry.local,
            ),
            onOpenWithCover: (page, book, tag) => openDetail(
              page,
              book,
              widget.state,
              widget.repository,
              coverHeroTag: tag,
              entry: ReadingEntry.local,
            ),
          );
    _headers = [
      discovery.buildHeader,
      shelf.buildHeader,
      localPage?.buildHeader ??
          (_) => const ArchiveMasthead(title: '本地', code: '03 / LOCAL ARCHIVE'),
      settings.buildHeader,
    ];
    _pageWidgets =
        [
              discovery,
              shelf,
              localPage ?? const Center(child: AppText('当前数据源未启用本地书库')),
              settings,
            ].indexed
            .map(
              (entry) => PrimaryScrollController(
                controller: _tabScrolls[entry.$1],
                automaticallyInheritForPlatforms: _scrollPlatforms,
                child: RepaintBoundary(child: Atmosphere(child: entry.$2)),
              ),
            )
            .toList(growable: false);
    _ensureCatalog();
  }

  void _ensureCatalog() {
    if (_tab != 0 || !_visibleTabs.contains(0)) return;
    if (_autoNovel case final source? when !source.hasBrowsableSources) return;
    if (!_catalogStarted) {
      _catalogStarted = true;
      _catalog.loadInitial();
    } else if (_catalog.items.isEmpty && _catalog.error != null) {
      _catalog.retry();
    }
  }

  void _blockedTagsChanged() {
    final source = _autoNovel;
    if (source != null) source.blockedTags = widget.state.blockedTags;
    _catalog.setBlockedTags(widget.state.blockedTags);
    _searchFeed.setBlockedTags(widget.state.blockedTags);
  }

  void _syncSearchMode(AutoNovelRepository source) {
    final modes = source.searchModes;
    _searchFeed.searchField = modes.where((mode) => mode == _searchFeed.searchField).firstOrNull ?? modes.first;
  }

  void _onlineAccountChanged() {
    final source = _autoNovel;
    if (source == null) return;
    final available = source.hasBrowsableSources;
    _syncSearchMode(source);
    _catalogStarted = available && _tab == 0 && _navigation.tabs.contains(0);
    _searchStarted = available && _searchOpen && _searchScope == 0;
    if (!available && _searchOpen && _searchScope == 0) _closeSearch();
    if (mounted && _searchMounted && _searchScope == 0) setState(() {});
    unawaited(_catalog.reloadSource(load: _catalogStarted));
    unawaited(_searchFeed.reloadSource(load: _searchStarted));
  }

  Future<void> _resumeNovalPie() async {
    final source = _autoNovel;
    if (source == null ||
        widget.network?.offline == true ||
        !source.connectorInstalled(ReadingSourceConnector.novalPie)) {
      return;
    }
    final session = source.novalPieSession;
    if (session == null || !await session.restore() || !mounted ||
        (source.selectedExtension != null || !source.catalogue.isNovalPie)) {
      return;
    }
    if (_tab == 0 && _catalog.error != null) unawaited(_catalog.retry());
    if (_searchOpen && _searchScope == 0 && _searchFeed.error != null) {
      unawaited(_searchFeed.retry());
    }
  }

  void _openConnectorCatalogue(BuildContext page, AutoNovelCatalogue catalogue) {
    final source = _autoNovel;
    if (source == null || !_visibleTabs.contains(0)) {
      showNovelFeedback(page, '当前阅读模式下无法打开「发现」');
      return;
    }
    if (_searchOpen) _closeSearch();
    source.catalogue = catalogue;
    _syncSearchMode(source);
    _catalogStarted = true;
    _searchStarted = false;
    unawaited(_catalog.reloadSource());
    unawaited(_searchFeed.reloadSource(load: false));
    Navigator.of(page).popUntil((route) => route.isFirst);
    _selectTab(0);
  }

  void _navigationChanged() {
    if (!mounted) return;
    final tabs = _navigation.tabs;
    final next = _navigation.destination(_tab);
    if (_searchOpen && !tabs.contains(_searchScope)) _closeSearch();
    setState(() {
      _visibleTabs = tabs;
    });
    if (next != _tab) _selectTab(next);
    if (_searchOpen && _searchScope == 1) {
      _shelfSearch.refresh();
    }
    _ensureCatalog();
  }

  void _routeChanged(ModalRoute<dynamic>? route) {
    final current = route?.isCurrent;
    // An obscured route can pause its expansion ticker until it returns.
    // Returning must not resume an old request to open the keyboard.
    if (current == false) {
      _searchFocusPending = false;
    } else if (current == true &&
        _routeCurrent == false &&
        _searchOpen &&
        _searchScope != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _searchOpen &&
            _searchScope != 0 &&
            _routeCurrent == true) {
          _activeSearch.refresh();
        }
      });
    }
    _routeCurrent = current;
  }

  @override
  void dispose() {
    widget.state.blockedTagsChanges.removeListener(_blockedTagsChanged);
    _onlineLifecycle?.dispose();
    _autoNovel?.discoveryAccount.removeListener(_onlineAccountChanged);
    _navigation.removeListener(_navigationChanged);
    _navigation.dispose();
    _pageTransition.dispose();
    _searchExpansion.dispose();
    _searchText.dispose();
    _searchFocus.dispose();
    _catalog.dispose();
    _searchFeed.dispose();
    _shelfSearch.dispose();
    _localSearch.dispose();
    _localLibrary.dispose();
    for (final scroll in _tabScrolls) {
      scroll.dispose();
    }
    _searchScroll.dispose();
    super.dispose();
  }

  bool get _reduceMotion =>
      widget.state.reduceMotion || MediaQuery.disableAnimationsOf(context);

  void _openSearch() {
    _searchFocus.canRequestFocus = true;
    _searchScope = _tab;
    if (_searchScope == 0 && _autoNovel != null) _syncSearchMode(_autoNovel!);
    final feed = _activeSearch;
    _searchText.value = TextEditingValue(
      text: feed.query,
      selection: TextSelection.collapsed(offset: feed.query.length),
    );
    _searchFocusPending = true;
    if (_searchScope != 0) {
      feed.refresh();
    } else if (!_searchStarted ||
        (_searchFeed.page == 0 && !_searchFeed.loading)) {
      _searchStarted = true;
      _searchFeed.loadInitial();
    }
    setState(() {
      _searchOpen = true;
      _searchMounted = true;
    });
    if (_reduceMotion) {
      _searchExpansion.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusOpenedSearch();
      });
    } else {
      _searchExpansion.forward();
    }
  }

  void _focusOpenedSearch() {
    if (!_searchFocusPending ||
        !_searchOpen ||
        _searchFocus.context == null ||
        _routeCurrent == false) {
      return;
    }
    _searchFocusPending = false;
    _searchFocus.requestFocus();
  }

  void _dismissSearchKeyboard() {
    _searchFocusPending = false;
    _searchFocus.unfocus();
  }

  void _closeSearch() {
    _dismissSearchKeyboard();
    _searchFocus.canRequestFocus = false;
    _activeSearch.cancelScheduledSearch();
    setState(() {
      _searchOpen = false;
      _searchCovered = false;
    });
    _ensureCatalog();
    if (_reduceMotion) {
      _searchExpansion.value = 0;
    } else {
      _searchExpansion.reverse();
    }
  }

  void _searchEdited() {
    if (!_searchOpen) return;
    if (!_searchText.value.composing.isCollapsed) {
      _activeSearch.cancelScheduledSearch();
      return;
    }
    _activeSearch.scheduleSearch(_searchText.text);
  }

  void _searchSucceeded() {
    if (_searchScope != 0 ||
        _searchFeed.loading ||
        _searchFeed.error != null ||
        _searchFeed.page < 1) {
      return;
    }
    final query = _searchFeed.query.trim();
    if (query == _lastRecordedSearch) return;
    _lastRecordedSearch = query;
    unawaited(
      widget.state.recordSearch(query).catchError((Object _) {
        if (_lastRecordedSearch == query) _lastRecordedSearch = '';
        if (mounted) showNovelFeedback(context, '最近搜索保存失败');
      }),
    );
  }

  void _recallSearch(String query) {
    _searchText.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _searchFeed.searchFor(query);
    _dismissSearchKeyboard();
  }

  void _scrollTabToTop(int index) {
    for (final position in _tabScrolls[index].positions.toList()) {
      if (position.pixels <= position.minScrollExtent) continue;
      if (_reduceMotion) {
        position.jumpTo(position.minScrollExtent);
      } else {
        unawaited(
          position.animateTo(
            position.minScrollExtent,
            duration: NovelMotion.enter,
            curve: NovelMotion.ease,
          ),
        );
      }
    }
  }

  void _selectTab(int index) {
    if (index == _tab || !_visibleTabs.contains(index)) return;
    if (index == 2) _localLibrary.refresh?.call();
    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion =
        widget.state.reduceMotion || MediaQuery.disableAnimationsOf(context);
    setState(() {
      if (index != _tab) {
        _tabDirection = index > _tab ? 1 : -1;
        _outgoingTab = reduceMotion ? null : _tab;
        if (reduceMotion) {
          _pageTransition.value = 1;
        } else {
          _pageTransition.forward(from: 0);
        }
      }
      _tab = index;
      _visitedTabs.add(index);
    });
    _ensureCatalog();
  }

  Widget _tabPlane(int index) {
    if (!_visitedTabs.contains(index)) {
      return SizedBox.shrink(key: ValueKey('home-tab-unvisited-$index'));
    }
    final active = index == _tab;
    final outgoing = index == _outgoingTab;
    final animation = (active || outgoing) && !_reduceMotion
        ? _pageTransition
        : const AlwaysStoppedAnimation<double>(1);
    return RetainedPane(
      key: ValueKey('home-tab-$index'),
      active: !_searchCovered && (active || outgoing),
      child: ExcludeFocus(
        excluding: !active || _searchMounted,
        child: TickerMode(
          enabled: active && !_searchCovered,
          child: HeroMode(
            enabled: active && !_searchMounted,
            child: IgnorePointer(
              ignoring: !active || _searchMounted,
              child: ExcludeSemantics(
                excluding: !active || _searchMounted,
                child: ArchivePlaneTransition(
                  key: ValueKey('home-archive-plane-$index'),
                  animation: animation,
                  kind: outgoing
                      ? ArchivePlaneKind.outgoing
                      : ArchivePlaneKind.incoming,
                  direction: _tabDirection,
                  child: ArchiveMotionScope(
                    animation: animation,
                    enabled: active && !_reduceMotion,
                    child: _pageWidgets[index],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _HomeRouteBinding(
    onChanged: _routeChanged,
    child: PrimaryScrollController(
      // The scaffold's iOS status-bar scroll action follows the visible page.
      // Search has its own position and must not also move the retained tab.
      controller: _searchMounted ? _searchScroll : _tabScrolls[_tab],
      automaticallyInheritForPlatforms: _scrollPlatforms,
      child: _buildWorkspace(context),
    ),
  );

  Widget _buildWorkspace(BuildContext context) => LibraryWorkspace(
    reduceMotion: widget.state.reduceMotion,
    child: PopScope<void>(
      canPop: !_searchMounted,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _searchMounted) _closeSearch();
      },
      child: Scaffold(
        // Search keeps its scroll viewport while the IME moves. The results
        // supply their own bottom clearance instead of rebuilding their rows.
        resizeToAvoidBottomInset: !_searchMounted,
        body: Atmosphere(
          // Each tab/search paints its own archive diagram; the shell only
          // supplies the fallback canvas during a transition.
          archiveBackdrop: false,
          child: Stack(
            children: [
              Positioned.fill(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          for (var i = 0; i < _pageWidgets.length; i++)
                            if (i != _tab && i != _outgoingTab) _tabPlane(i),
                          if (_outgoingTab case final outgoing?)
                            _tabPlane(outgoing),
                          _tabPlane(_tab),
                        ],
                      ),
                    ),
                    if (_searchMounted)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !_searchOpen,
                          child: ArchivePlaneTransition(
                            key: const ValueKey('search-archive-plane'),
                            animation: _searchExpansion,
                            child: Atmosphere(
                              child: Padding(
                                padding: EdgeInsets.only(
                                  top: _searchTabsHeight(context),
                                ),
                                child: InlineSearchResults(
                                  key: ValueKey((
                                    _searchScope,
                                    _searchScope == 0 ? _autoNovel?.discoverySource : null,
                                  )),
                                  feed: _activeSearch,
                                  state: widget.state,
                                  repository: widget.repository,
                                  onOpenBook: _dismissSearchKeyboard,
                                  allowBlockedTags: _searchScope == 0,
                                  showSources:
                                      _searchScope == 1 &&
                                      widget.state.combinedShelf,
                                  fromCache:
                                      _searchScope == 1 &&
                                      _navigation.readableShelfOnly,
                                  entry: switch (_searchScope) {
                                    1 => ReadingEntry.shelf,
                                    2 => ReadingEntry.local,
                                    _ => ReadingEntry.discovery,
                                  },
                                  onRecall: _searchScope == 0
                                      ? _recallSearch
                                      : null,
                                  emptyQueryTitle: switch (_searchScope) {
                                    1 => '书架中的书籍',
                                    2 => '本地书籍',
                                    _ => '你可能会喜欢',
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      key: const ValueKey('home-pinned-header'),
                      top: 0,
                      left: 0,
                      right: 0,
                      child: FrostedHeader(
                        extraHeight: _searchMounted
                            ? _searchTabsHeight(context)
                            : 0,
                        child: _searchMounted
                            ? Column(
                                children: [
                                  SizedBox(
                                    height: FrostedHeader.toolbarHeight,
                                    child: _expandedSearchHeader(context),
                                  ),
                                  if (_showSearchTabs)
                                    SizedBox(
                                      height: _searchTabsHeight(context),
                                      child: _searchTabs(context),
                                    ),
                                ],
                              )
                            : ArchiveMotionScope(
                                animation: _pageTransition,
                                enabled: !_reduceMotion,
                                child: Row(
                                  children: [
                                    Expanded(child: _headers[_tab](context)),
                                    if (ListeningScope.maybeOf(context)
                                        case final listening?)
                                      SelectedValueBuilder<
                                        ListeningSnapshot,
                                        Novel?
                                      >(
                                        listenable: listening.snapshot,
                                        select: (session) => session.active
                                            ? session.novel
                                            : null,
                                        builder: (context, novel, _) =>
                                            novel == null
                                            ? const SizedBox.shrink()
                                            : Padding(
                                                padding: const EdgeInsets.only(
                                                  left: 4,
                                                ),
                                                child: GlassIconButton(
                                                  key: const ValueKey(
                                                    'home-listening-entry',
                                                  ),
                                                  icon:
                                                      CupertinoIcons.headphones,
                                                  label:
                                                      '正在听书 · ${novel.title}',
                                                  onPressed: () {
                                                    // This button does not rebuild at clip boundaries;
                                                    // opening the panel still uses the live cursor.
                                                    final session = listening
                                                        .snapshot
                                                        .value;
                                                    if (session.novel == null ||
                                                        !session.active) {
                                                      return;
                                                    }
                                                    showListeningPanel(
                                                      context,
                                                      controller: listening,
                                                      novel: session.novel!,
                                                      chapter: session.chapter,
                                                      paragraph:
                                                          session
                                                              .current
                                                              ?.paragraph ??
                                                          0,
                                                      reduceMotion: widget
                                                          .state
                                                          .reduceMotion,
                                                      onOpenReader: (target) =>
                                                          pushNovelPage<void>(
                                                            context,
                                                            ReaderPage(
                                                              novel:
                                                                  target.novel,
                                                              state:
                                                                  widget.state,
                                                              repository: widget
                                                                  .repository,
                                                              initialChapter:
                                                                  target
                                                                      .position
                                                                      .chapter,
                                                              initialPosition:
                                                                  target
                                                                      .position,
                                                            ),
                                                            reduceMotion: widget
                                                                .state
                                                                .reduceMotion,
                                                          ),
                                                    );
                                                  },
                                                ),
                                              ),
                                      ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              const Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: DockUnderlay(),
              ),
              AnimatedBuilder(
                animation: _searchExpansion,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      22 + MediaQuery.viewPaddingOf(context).left,
                      0,
                      22 + MediaQuery.viewPaddingOf(context).right,
                      DockLayout.bottomPaddingOf(context, viewPadding: true),
                    ),
                    child: LibraryReflowPart(
                      child: GlassDock(
                        key: const ValueKey('liquid-dock'),
                        selectedIndex: _visibleTabs.indexOf(_tab),
                        reduceMotion: widget.state.reduceMotion,
                        onSelected: (slot) => _selectTab(_visibleTabs[slot]),
                        onReselected: (slot) =>
                            _scrollTabToTop(_visibleTabs[slot]),
                        items: [
                          for (final page in _visibleTabs) _dockItems[page],
                        ],
                      ),
                    ),
                  ),
                ),
                builder: (context, child) => IgnorePointer(
                  ignoring: _searchMounted,
                  child: ExcludeSemantics(
                    excluding: _searchMounted,
                    child: Opacity(
                      opacity: 1 - _searchExpansion.value,
                      child: child,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _expandedSearchHeader(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: _searchExpansion,
      child: _searchField(context),
      builder: (context, child) {
        final t = _searchExpansion.value;
        final expansion = NovelMotion.ease.transform(t);
        final wobble = _reduceMotion ? 0.0 : NovelMotion.jelly(t);
        final width = 46 + (constraints.maxWidth - 46) * expansion;
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            ExcludeSemantics(
              child: Opacity(
                opacity: 1 - expansion,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ArchiveMasthead(
                    title: switch (_searchScope) {
                      1 => '书架',
                      2 => '本地',
                      _ => appDisplayName,
                    },
                    code: switch (_searchScope) {
                      1 => '02 / PERSONAL ARCHIVE',
                      2 => '03 / LOCAL ARCHIVE',
                      _ => _autoNovel == null
                          ? 'WENKU8 / READING ARCHIVE'
                          : _autoNovel!.discoveryTitle,
                    },
                    brand: _searchScope == 0,
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Transform(
                key: const ValueKey('search-jelly-transform'),
                alignment: Alignment.centerRight,
                transform: Matrix4.diagonal3Values(
                  1 + .026 * wobble,
                  1 - .042 * wobble,
                  1,
                ),
                child: IgnorePointer(
                  ignoring: !_searchOpen || t < .4,
                  child: LiquidGlass(
                    key: const ValueKey('expanded-search-bar'),
                    radius: 24 - expansion,
                    elevated: false,
                    activation: wobble.abs() * .35,
                    touchPosition: .94,
                    child: SizedBox(
                      width: width,
                      height: 46,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24 - expansion),
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: constraints.maxWidth,
                          maxWidth: constraints.maxWidth,
                          minHeight: 46,
                          maxHeight: 46,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _searchField(BuildContext context) => Row(
    children: [
      const SizedBox(
        width: 44,
        child: ArchiveIcon(CupertinoIcons.search, size: 19),
      ),
      Expanded(
        child: AppSearchField(
          inputKey: const ValueKey('expanded-search-input'),
          embedded: true,
          showLeading: false,
          hint: _activeSearch.searchField.hint,
          controller: _searchText,
          focusNode: _searchFocus,
          onSubmitted: (query) {
            _activeSearch.searchFor(query);
            _dismissSearchKeyboard();
          },
        ),
      ),
      if (_autoNovel case final source? when _searchScope == 0 && source.searchSources.length > 1)
        SizedBox(
          width: 44,
          height: 44,
          child: ArchiveIconButton(
            key: const ValueKey('online-search-source'),
            icon: const ArchiveIcon(CupertinoIcons.globe, size: 19),
            tooltip: '搜索书源 · ${source.searchSources[source.searchSource] ?? '搜索书源'}',
            onPressed: () => _chooseSearchSource(source),
          ),
        ),
      SizedBox(
        width: 46,
        height: 46,
        child: ArchiveIconButton(
          key: const ValueKey('inline-search-close'),
          tooltip: '收起搜索',
          onPressed: _closeSearch,
          icon: const ArchiveIcon(CupertinoIcons.xmark, size: 17),
        ),
      ),
    ],
  );

  List<BookSearchField> get _visibleFields => _searchScope == 0 && _autoNovel != null
      ? _autoNovel!.searchModes
      : const [BookSearchField.title, BookSearchField.author, BookSearchField.tags, BookSearchField.id];
  bool get _showSearchTabs => _visibleFields.length > 1;

  double _searchTabsHeight(BuildContext context) => !_showSearchTabs ? 0 :
      math.max(48, MediaQuery.textScalerOf(context).scale(14) * 1.4 + 12) + 16;

  Widget _searchTabs(BuildContext context) {
    final fields = _visibleFields;
    final online = _searchScope == 0 && _autoNovel != null;
    String label(BookSearchField field) => !online && field == BookSearchField.id ? 'ID' : field.label;
    final tabs = AppControls.segments<BookSearchField>(
      context,
      key: const ValueKey('home-search-tabs'),
      groupValue: _activeSearch.searchField,
      children: {for (final field in fields) field: Text(appText(context, label(field)))},
      onValueChanged: (field) {
        if (field != null) _selectSearchField(field);
      },
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(builder: (context, constraints) {
        final length = fields.map((f) => label(f).runes.length).reduce(math.max);
        final width = fields.length.toDouble() * math.max(60.0, MediaQuery.textScalerOf(context).scale(14) * length + 24);
        if (width <= constraints.maxWidth) return tabs;
        return SingleChildScrollView(
          key: ValueKey(fields.map((f) => f.name).join(',')),
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: width, child: tabs),
        );
      }),
    );
  }

  Future<void> _selectSearchField(BookSearchField field) async {
    if (_activeSearch.searchField == field) return;
    _dismissSearchKeyboard();
    final pending = _activeSearch.selectSearchField(field);
    setState(() {});
    await pending;
  }

  Future<void> _chooseSearchSource(AutoNovelRepository source) async {
    _dismissSearchKeyboard();
    final selected = await showJellySheet<Object>(
      context: context,
      reduceMotion: _reduceMotion,
      builder: (sheet) => Padding(
        padding: const EdgeInsets.all(24),
        child: GlassChoiceGroup<Object>(
          name: 'online-search-source',
          label: '搜索书源',
          value: source.searchSource,
          options: source.searchSources,
          onChanged: (entry) => Navigator.pop(sheet, entry),
        ),
      ),
    );
    if (!mounted || selected == null || selected == source.searchSource ||
        !source.selectDiscoverySource(selected)) return;
    _syncSearchMode(source);
    _catalogStarted = false;
    _searchStarted = true;
    setState(() {});
    unawaited(_catalog.reloadSource(load: false));
    await _searchFeed.reloadSource();
  }
}

/// Route focus only changes search lifecycle bookkeeping. Keep that inherited
/// dependency out of the home shell's retained workspace and layout builders.
class _HomeRouteBinding extends StatefulWidget {
  const _HomeRouteBinding({required this.onChanged, required this.child});
  final ValueChanged<ModalRoute<dynamic>?> onChanged;
  final Widget child;

  @override
  State<_HomeRouteBinding> createState() => _HomeRouteBindingState();
}

class _HomeRouteBindingState extends State<_HomeRouteBinding> {
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    widget.onChanged(_route);
  }

  @override
  Widget build(BuildContext context) =>
      RouteIdentity(route: _route, child: widget.child);
}

class DiscoverPage extends StatelessWidget {
  const DiscoverPage({
    super.key,
    required this.books,
    required this.state,
    required this.repository,
    required this.onSearch,
    this.showHeader = true,
    this.compactMainPageControls = false,
    this.feed,
    this.categoryTitle,
    this.onChooseCategory,
    this.onSourceChanged,
    this.onOpenConnectorCatalogue,
  });
  final List<Novel> books;
  final LibraryState state;
  final NovelRepository repository;
  final VoidCallback onSearch;
  final bool showHeader;
  final bool compactMainPageControls;
  final NovelFeedController? feed;
  final String? categoryTitle;
  final void Function(BuildContext context)? onChooseCategory;
  final VoidCallback? onSourceChanged;
  final void Function(BuildContext, AutoNovelCatalogue)? onOpenConnectorCatalogue;
  AutoNovelRepository? get _autoNovel => switch (repository) {
    OfflineNovelRepository(remote: final AutoNovelRepository source) => source,
    _ => null,
  };

  void _openExtensionBook(BuildContext context, Novel book) =>
      openDetail(context, book, state, repository);

  void openExtensions(BuildContext context) {
    if (_autoNovel case final source?) {
      openSourceExtensions(
        context, source.extensions, onOpen: _openExtensionBook,
        onOpenConnector: _openConnector,
        reduceMotion: state.reduceMotion,
      );
    }
  }

  void _openConnector(BuildContext context, InstalledSourceExtension entry) {
    final source = _autoNovel;
    if (source == null || source.accountFor(entry) == null) {
      showNovelFeedback(context, '当前平台无法打开此书源');
      return;
    }
    if (entry.connector != null && source.accountFor(entry)?.value != null) {
      final root = source.catalogues.where((item) => item.name == entry.catalogues.first).firstOrNull;
      if (root != null) onOpenConnectorCatalogue?.call(context, root);
      return;
    }
    unawaited(openSourceAccount(
      context, source, entry, reduceMotion: state.reduceMotion,
    ));
  }

  Widget buildHeader(BuildContext context) => Row(
    children: [
      Expanded(
        child: switch (_autoNovel) {
          final source? => ListenableBuilder(
            listenable: Listenable.merge([source.catalogueChanges, source.discoveryAccount]),
            builder: (context, _) => ArchiveMasthead(
              title: appDisplayName,
              code: source.discoveryTitle,
              brand: true,
            ),
          ),
          null => const ArchiveMasthead(
            title: appDisplayName,
            code: 'WENKU8 / READING ARCHIVE',
            brand: true,
          ),
        },
      ),
      if (_autoNovel != null)
        GlassIconButton(
          icon: CupertinoIcons.square_stack_3d_up,
          label: '书源扩展',
          onPressed: () => openExtensions(context),
        ),
      if (_autoNovel?.hasBrowsableSources != false)
        GlassIconButton(
          icon: CupertinoIcons.search,
          label: '搜索',
          onPressed: onSearch,
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => ActiveListenableBuilder(
    listenable: Listenable.merge([state.discoveryViewChanges, ?feed]),
    builder: (context) => LoadedContentSequence(
      generation: feed?.resultReplacesRetained == true
          ? null
          : feed?.resultRevision,
      firstIndex: (feed?.resultStartIndex ?? 0) == 0
          ? 0
          : feed!.resultStartIndex + 2,
      child: _buildContent(context, feed?.items ?? books),
    ),
  );

  Widget _buildContent(BuildContext context, List<Novel> books) {
    if (_autoNovel case final source? when !source.hasBrowsableSources) {
      return GlassHeaderLayout(
        showHeader: showHeader,
        header: buildHeader(context),
        body: ListView(
          padding: featurePadding(context),
          children: [
            InstalledSourceList(
              extensions: source.extensions,
              reduceMotion: state.reduceMotion,
              onOpen: _openExtensionBook,
              onOpenConnector: _openConnector,
            ),
          ],
        ),
      );
    }
    final mode = state.discoveryViewMode;
    final grid = mode.isGrid;
    // Discovery deliberately has one source for both the featured shelf and
    // index. Legacy independent preferences remain stored but are not consumed.
    final featured = books;
    final featuredCount = mode.hasShelf
        ? state.discoveryShelfPreferences.featuredCount(books.length)
        : 0;
    final rowOffset = featuredCount;
    final blockedAll = books.isEmpty && (feed?.blockedItemCount ?? 0) > 0;
    final returnToLatest =
        feed != null &&
            (feed!.tags.isNotEmpty ||
                feed!.publication != null ||
                feed!.sort != NovelSort.lastUpdate)
        ? GlassTextButton(
            key: const ValueKey('discover-return-to-latest'),
            onPressed: () => feed!.selectSort(NovelSort.lastUpdate),
            child: const AppText('返回最近更新'),
          )
        : null;
    Widget body;
    if (books.isEmpty &&
        featuredCount == 0 &&
        feed?.loading == true &&
        feed?.hasLoaded != true) {
      body = LibrarySkeleton(
        featured: mode.hasShelf,
        grid: grid,
        gridDensity: state.discoveryGridDensity,
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _categoryHeader(context),
            if (feed?.tagProgressLabel case final progress?) ...[
              const SizedBox(height: 12),
              AppText(progress, style: const TextStyle(fontSize: 13)),
            ],
            if (returnToLatest != null) ...[
              const SizedBox(height: 8),
              returnToLatest,
            ],
          ],
        ),
      );
    } else if (books.isEmpty && featuredCount == 0 && feed?.error != null) {
      body = Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              MediaQuery.paddingOf(context).top +
                  FrostedHeader.toolbarHeight +
                  20,
              24,
              0,
            ),
            child: _categoryHeader(context),
          ),
          Expanded(
            child: ContentNotice(
              icon: CupertinoIcons.wifi_exclamationmark,
              title: '书籍加载失败',
              message: feed!.failureMessage,
              onRetry: feed!.retry,
              secondaryAction: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?returnToLatest,
                  if (feed?.publication != null &&
                      WenkuFeaturesScope.maybeOf(context) != null)
                    GlassTextButton(
                      onPressed: () => pushNovelPage<void>(
                        context,
                        WenkuAccountPage(
                          account: WenkuFeaturesScope.maybeOf(context)!.account,
                          state: state,
                          repository: repository,
                        ),
                        reduceMotion: state.reduceMotion,
                      ),
                      child: const AppText('查看账号连接'),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.vertical &&
              books.isNotEmpty &&
              feed?.loading == false &&
              feed?.hasMore == true &&
              feed?.error == null &&
              notification.metrics.extentAfter <
                  math.max(800, notification.metrics.viewportDimension * 1.5)) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => feed?.loadMore(),
            );
          }
          return false;
        },
        child: KeyedSubtree(
          key: ValueKey((
            feed?.sort,
            feed?.tags.join('|'),
            feed?.publication?.id,
            mode,
          )),
          child: CustomScrollView(
            key: const PageStorageKey('discover'),
            clipBehavior: LibraryReflowScope.clipOf(context),
            physics: const AlwaysScrollableScrollPhysics(),
            cacheExtent: BookCollectionLayout.cacheExtentFor(
              MediaQuery.sizeOf(context).width - 48,
              grid: grid,
            ),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  MediaQuery.paddingOf(context).top +
                      FrostedHeader.toolbarHeight +
                      20,
                  24,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _categoryHeader(context),
                      const SizedBox(height: 14),
                      if (featuredCount > 0) ...[
                        ArchiveFileCarousel(
                          key: ValueKey((
                            'archive-files',
                            mode,
                            feed,
                            _autoNovel?.catalogue,
                            feed?.sort,
                            feed?.publication,
                            feed?.tags.join(','),
                          )),
                          books: featured,
                          maximumBooks:
                              state.discoveryShelfPreferences.maximumBooks,
                          loadMore: feed?.hasMore == true && feed?.error == null
                              ? (_) => feed!.loadMore()
                              : null,
                          library: state,
                          repeatFill:
                              state.discoveryShelfPreferences.repeatFill,
                          progressiveLoad:
                              state.discoveryShelfPreferences.progressiveLoad,
                          reduceMotion: state.reduceMotion,
                          animateEntrance: true,
                          onOpen: (book, tag) => openDetail(
                            context,
                            book,
                            state,
                            repository,
                            coverHeroTag: tag,
                          ),
                        ),
                      ],
                      if (featuredCount > 0 && books.length > rowOffset) ...[
                        const SizedBox(height: 28),
                        sectionHeader(context, '更多书籍', ''),
                        const SizedBox(height: 12),
                      ],
                      if (blockedAll)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 48),
                          child: Column(
                            children: [
                              const AppText('当前已加载的书籍均被标签屏蔽'),
                              const SizedBox(height: 8),
                              BlockedTagsButton(
                                key: const ValueKey(
                                  'discover-blocked-tags-manage',
                                ),
                                state: state,
                                feed: feed!,
                                label: '管理屏蔽标签',
                              ),
                              if (feed!.loading)
                                const AppText('正在加载…')
                              else if (feed!.hasMore)
                                GlassTextButton(
                                  key: const ValueKey(
                                    'discover-blocked-tags-more',
                                  ),
                                  onPressed: feed!.loadMore,
                                  child: const AppText('继续加载'),
                                ),
                            ],
                          ),
                        )
                      else if (books.isEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(vertical: 90),
                          child: Center(
                            child: AppText(
                              feed?.loading == true
                                  ? '正在加载发现书目…'
                                  : feed?.error != null
                                  ? feed!.failureMessage
                                  : _autoNovel?.catalogue.rankProvider != null
                                  ? '官网暂未返回此榜单的数据，可切换周期重试'
                                  : _autoNovel?.catalogue.isFavorites == true ||
                                        _autoNovel?.selectedExtension == null &&
                                        _autoNovel?.catalogue == AutoNovelCatalogue.novalPieFavorites
                                  ? '此收藏夹暂无书籍'
                                  : '暂无书籍',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                sliver: BookCollectionSliver(
                  grid: grid,
                  gridDensity: state.discoveryGridDensity,
                  gridBottomInset: DockLayout.scrollPaddingOf(context),
                  itemCount: books.length - rowOffset,
                  itemBuilder: (context, index) {
                    final book = books[index + rowOffset];
                    return LoadedContentItem(
                      key: ValueKey(book.id),
                      index: index + rowOffset + 2,
                      placeholder: grid
                          ? const BookGridSkeleton()
                          : const BookRowSkeleton(),
                      child: grid
                          ? BookGridTile(
                              book: book,
                              trailing: const SizedBox.shrink(),
                              coverHeroTag: CoverHeroTag(context, book.id),
                              onTap: () => openDetail(
                                context,
                                book,
                                state,
                                repository,
                                coverHeroTag: CoverHeroTag(context, book.id),
                              ),
                            )
                          : NovelRow(
                              novel: book,
                              coverHeroTag: CoverHeroTag(context, book.id),
                              onTap: () => openDetail(
                                context,
                                book,
                                state,
                                repository,
                                coverHeroTag: CoverHeroTag(context, book.id),
                              ),
                            ),
                    );
                  },
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: DockLayout.scrollPaddingOf(context),
                ),
                sliver: SliverToBoxAdapter(
                  child: feed == null || blockedAll
                      ? const SizedBox.shrink()
                      : FeedFooter(
                          feed: feed!,
                          grid: grid,
                          gridDensity: state.discoveryGridDensity,
                        ),
                ),
              ),
            ],
          ),
        ),
      );
      if (feed != null) {
        body = FeedRefresh(feed: feed!, child: body);
      }
    }
    return GlassHeaderLayout(
      showHeader: showHeader,
      header: buildHeader(context),
      body: CompactMainPageControls(
        enabled: compactMainPageControls,
        child: body,
      ),
    );
  }

  String get _lowerCategory =>
      _autoNovel?.selectedSection ??
      _autoNovel?.selectedExtension?.catalogLabel ??
      _autoNovel?.catalogue.label ??
      categoryTitle ??
      feed?.publication?.name ??
      (feed?.tags.isNotEmpty == true
          ? feed!.tags.join(' · ')
          : feed?.sort.label) ??
      '最近更新';

  Widget _categoryHeader(BuildContext context, {int? count}) =>
      BookCollectionRegionToolbar(
        title: '发现',
        category: _lowerCategory,
        count: count ?? (feed?.items ?? books).length,
        categoryKey: const ValueKey('discover-category'),
        filterKey: const ValueKey('discover-filter'),
        viewKey: const ValueKey('discover-view'),
        onCategory: onChooseCategory != null
            ? () => onChooseCategory!(context)
            : _autoNovel != null && feed != null
            ? () => _chooseSource(context, _autoNovel!)
            : feed == null
            ? null
            : () => _chooseSort(context),
        onFilter: onChooseCategory != null
            ? () => onChooseCategory!(context)
            : _autoNovel != null && _autoNovel!.discoveryFilters.isNotEmpty
            ? () => _sourceFilters(context, _autoNovel!)
            : _autoNovel != null && _autoNovel!.selectedExtension == null &&
                  !_autoNovel!.catalogue.isNovalPie &&
                  _autoNovel!.catalogue != AutoNovelCatalogue.web
            ? () => _chooseCatalogueOptions(context, _autoNovel!, _autoNovel!.catalogue)
            : feed == null
            ? null
            : () => _chooseSort(context),
        onView: () => _chooseView(context),
        loading: feed?.loading == true && feed?.hasLoaded != true,
      );

  Future<void> _sourceFilters(BuildContext context, AutoNovelRepository source) async {
    final filters = source.discoveryFilters;
    final selected = await showJellySheet<Map<String, String>>(
      context: context,
      reduceMotion: state.reduceMotion,
      maxHeight: MediaQuery.sizeOf(context).height * .7,
      builder: (sheet) {
        final values = {for (final filter in filters) filter.parameter: filter.selected};
        return StatefulBuilder(builder: (context, update) => SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final filter in filters)
              GlassChoiceGroup<String>(
                name: 'source-filter-${filter.parameter}',
                label: filter.name,
                value: values[filter.parameter]!,
                options: filter.options,
                onChanged: (value) => update(() => values[filter.parameter] = value),
              ),
            GlassTextButton(
              onPressed: () => Navigator.pop(sheet, values),
              child: const AppText('应用筛选'),
            ),
            GlassTextButton(
              onPressed: () => Navigator.pop(sheet, <String, String>{}),
              child: const AppText('更多筛选'),
            ),
          ]),
        ));
      },
    );
    if (!context.mounted || selected == null || !identical(filters, source.discoveryFilters)) return;
    if (selected.isEmpty) return _chooseSort(context);
    for (final filter in filters) {
      filter.selected = selected[filter.parameter]!;
    }
    await feed!.reloadSource();
  }

  Future<void> _chooseSource(
    BuildContext context,
    AutoNovelRepository source,
  ) async {
    final groups = source.discoveryGroups.toList();
    final selected = await showJellySheet<Object>(
      context: context,
      reduceMotion: state.reduceMotion,
      maxHeight: MediaQuery.sizeOf(context).height * .7,
      builder: (sheet) => SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppText('在线书源', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            for (final group in groups)
              if (group.options.isNotEmpty)
                GlassChoiceGroup<Object>(
                  name: 'auto-novel-catalogue-${group.name}',
                  label: group.name,
                  value: source.discoverySource,
                  options: group.options,
                  onChanged: (value) => Navigator.pop(sheet, value),
                ),
          ],
        ),
      ),
    );
    if (!context.mounted || selected == null) return;
    if (selected is InstalledSourceExtension) {
      await openSourceAccount(context, source, selected, reduceMotion: state.reduceMotion);
      return;
    }
    if (selected is SourceSection) {
      final entry = source.extensions.installedById(selected.id);
      if (entry == null) return;
      if (entry.sections[selected.section]?.requiresLogin == true && source.accountFor(entry)?.value == null) {
        await openSourceAccount(context, source, entry, reduceMotion: state.reduceMotion);
        if (!context.mounted || source.accountFor(entry)?.value == null) return;
      }
    }
    if (selected is! AutoNovelCatalogue) {
      if (selected != source.discoverySource && source.selectDiscoverySource(selected)) {
        onSourceChanged?.call();
        await feed!.reloadSource();
      }
      return;
    }
    if (selected == source.discoverySource) {
      if (!selected.isNovalPie && selected != AutoNovelCatalogue.web) {
        await _chooseCatalogueOptions(context, source, selected);
      }
      return;
    }
    if (selected.isFavorites || selected.rankProvider != null) {
      await _chooseCatalogueOptions(context, source, selected);
    } else {
      await _setCatalogue(source, selected);
    }
  }

  Future<void> _setCatalogue(AutoNovelRepository source, AutoNovelCatalogue selected) async {
    if (!source.selectDiscoverySource(selected)) return;
    onSourceChanged?.call();
    await feed!.reloadSource();
  }

  Future<void> _chooseCatalogueOptions(
    BuildContext context,
    AutoNovelRepository source,
    AutoNovelCatalogue selected,
  ) async {
    if (feed == null) return;
    if (selected.isFavorites) {
      try {
        final folders = await source.favoriteFolders(wenku: !selected.isWeb);
        if (!context.mounted) return;
        final folder = await _catalogueChoice<String>(
          context,
          title: '官网收藏夹',
          value: source.favoredFolder,
          options: {'all': '全部收藏', for (final folder in folders) folder.id: folder.title},
        );
        if (folder == null || !context.mounted) return;
        source.favoredFolder = folder;
      } catch (error) {
        if (context.mounted) {
          showNovelFeedback(
            context,
            error is FormatException
                ? error.message.toString()
                : '官网收藏夹加载失败，请重试',
          );
        }
        return;
      }
    } else if (selected.rankProvider != null) {
      final period = await _catalogueChoice<String>(
        context,
        title: '榜单周期',
        value: source.rankPeriod,
        options: {
          for (final period in selected.periods)
            period: period,
        },
      );
      if (period == null || !context.mounted) return;
      source.rankPeriod = period;
    } else {
      final level = await _catalogueChoice<int>(
        context,
        title: '文库分类',
        value: source.wenkuLevel,
        options: const {0: '全部小说', 1: '轻小说', 2: '轻文学', 3: '文学', 4: '非小说'},
      );
      if (level == null || !context.mounted) return;
      source.wenkuLevel = level;
    }
    await _setCatalogue(source, selected);
  }

  Future<T?> _catalogueChoice<T>(
    BuildContext context, {
    required String title,
    required T value,
    required Map<T, String> options,
  }) => showJellySheet<T>(
    context: context,
    reduceMotion: state.reduceMotion,
    maxHeight: MediaQuery.sizeOf(context).height * .7,
    builder: (sheet) => SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: GlassChoiceGroup<T>(
        name: 'auto-novel-options',
        label: title,
        value: value,
        options: options,
        onChanged: (value) => Navigator.pop(sheet, value),
      ),
    ),
  );

  Future<void> _chooseSort(BuildContext context) async {
    final features = WenkuFeaturesScope.maybeOf(context);
    final selected = await showJellySheet<DiscoverySelection>(
      context: context,
      reduceMotion: state.reduceMotion,
      heightFactor: .75,
      builder: (_) => DiscoveryFilters(
        sort: feed!.sort,
        books: feed!.allItems,
        selectedTags: feed!.tags.toSet(),
        availableTags: feed!.tagSuggestions,
        sortOptions: _autoNovel?.sorts ?? NovelSort.values,
        publicationCatalog: features?.publications,
        selectedPublication: feed!.publication,
        preparePublications: features?.account.initialize,
        blockedTags: state.blockedTags,
        onBlockedTagsChanged: (tags) async {
          await state.setBlockedTags(tags);
          feed!.setBlockedTags(state.blockedTags);
        },
      ),
    );
    if (!context.mounted || selected == null) return;
    if (selected.publication case final publication?) {
      if (features == null) return;
      await features.account.initialize();
      if (!context.mounted) return;
      await feed!.selectPublication(
        publication,
        catalog: features.publications,
      );
    }
    if (selected.sort case final sort?) await feed!.selectSort(sort);
    if (selected.tags case final tags?) await feed!.selectTags(tags);
  }

  Future<void> _chooseView(BuildContext context) => showJellySheet<void>(
    context: context,
    reduceMotion: state.reduceMotion,
    heightFactor: .82,
    builder: (_) => AnimatedBuilder(
      animation: state.discoveryViewChanges,
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: BookCollectionViewOptions(
          mode: state.discoveryViewMode,
          gridDensity: state.discoveryGridDensity,
          shelfPreferences: state.discoveryShelfPreferences,
          reduceMotion: state.reduceMotion,
          onShelfPreferencesChanged: (value) =>
              _saveView(context, shelfPreferences: value),
          onModeChanged: (mode) => _saveView(context, mode: mode),
          onGridDensityChanged: (value) => _saveView(context, density: value),
        ),
      ),
    ),
  );

  Future<void> _saveView(
    BuildContext context, {
    BookCollectionMode? mode,
    BookGridDensity? density,
    BookShelfPreferences? shelfPreferences,
  }) async {
    try {
      await state.setDiscoveryView(
        mode: mode,
        gridDensity: density,
        shelfPreferences: shelfPreferences,
      );
    } catch (_) {
      if (context.mounted) showNovelFeedback(context, '视图偏好保存失败，请重试');
    }
  }
}

/// Refresh keeps the resolved view mounted. Only a thin progress line appears
/// below the header; existing books never return to loading placeholders.
class FeedRefresh extends StatelessWidget {
  const FeedRefresh({super.key, required this.feed, required this.child});
  final NovelFeedController feed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: RefreshIndicator.noSpinner(
          onStatusChange: (status) {
            if (status == RefreshIndicatorStatus.armed) {
              AppHaptics.play(context, HapticCue.selection);
            }
          },
          onRefresh: () async {
            await feed.refresh();
            if (context.mounted) {
              AppHaptics.play(
                context,
                feed.refreshFailed ? HapticCue.error : HapticCue.success,
              );
            }
          },
          child: child,
        ),
      ),
      if (feed.refreshing)
        Positioned(
          top:
              MediaQuery.paddingOf(context).top +
              FrostedHeader.toolbarHeight +
              6,
          left: 24,
          right: 24,
          height: 8,
          child: IgnorePointer(
            child: const RefreshProgress(
              key: ValueKey('feed-refresh-progress'),
              label: '正在刷新书籍',
            ),
          ),
        ),
    ],
  );
}

/// Keeps pagination placeholders in the same layout as the visible books.
class FeedFooter extends StatelessWidget {
  const FeedFooter({
    super.key,
    required this.feed,
    this.horizontalPadding = 24,
    this.grid = false,
    this.gridDensity = const BookGridDensity.auto(),
  });
  final NovelFeedController feed;
  final double horizontalPadding;
  final bool grid;
  final BookGridDensity gridDensity;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: 20, horizontal: horizontalPadding),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (feed.loading && !feed.refreshing) ...[
          if (feed.tagProgressLabel case final progress?) ...[
            AppText(
              progress,
              key: const ValueKey('tag-search-progress'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
          ],
          BookCollectionSkeleton(
            rows: 2,
            label: '正在加载更多书籍',
            grid: grid,
            gridDensity: gridDensity,
          ),
        ] else if (feed.error != null) ...[
          AppText(
            feed.refreshFailed
                ? '刷新失败，已保留原列表'
                : feed.hasLoaded
                ? '加载下一页失败'
                : '搜索尚未完成，已保留找到的书籍',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
          GlassTextButton(onPressed: feed.retry, child: const AppText('重试')),
        ] else if (feed.hasMore)
          GlassTextButton(
            onPressed: feed.loadMore,
            child: const AppText('加载更多'),
          )
        else if (feed.items.isNotEmpty)
          AppText(
            feed.searchNotice == null ? '已经到底了' : '已显示当前可用结果',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
      ],
    ),
  );
}

bool _needsCloudBook(NovelRepository repository, LibraryState state,int id){
  final record=state.cloudRecord(id);
  if(record==null || repository is! OfflineNovelRepository)return false;
  if(isLocalBook(id))return repository.local?.contains(id)!=true;
  final remote=repository.remote;
  return remote is AutoNovelRepository && record['ref'] is Map && remote.extensions.installedById(record['ref']['source'])==null;
}

void openDetail(
  BuildContext context,
  Novel novel,
  LibraryState state,
  NovelRepository repository, {
  Object? coverHeroTag,
  bool fromCache = false,
  bool forceDetails = false,
  ReadingEntry entry = ReadingEntry.discovery,
}) {
  final local = isLocalBook(novel.id);
  final missing=_needsCloudBook(repository,state,novel.id);
  final cached = fromCache && !local && !missing &&
      (!state.cloudBooks.containsKey(novel.id) || repository is OfflineNovelRepository && repository.offline);
  final remote = repository is OfflineNovelRepository
      ? repository.remote
      : null;
  final volumeOnly = remote is AutoNovelRepository && remote.isWenku(novel.id);
  if (!missing && state.directReadingOn(entry) && !forceDetails && !volumeOnly) {
    unawaited(
      pushNovelPage<void>(
        context,
        ReaderLoaderPage(
          novel: novel,
          state: state,
          repository: repository,
          fromCache: cached,
        ),
        reduceMotion: state.reduceMotion,
        slot: ('reader-entry', novel.id),
      ),
    );
    return;
  }
  if (LibraryWorkspace.open(
    context,
    novel.id,
    (_) => cached
        ? DetailPage(
            novel: novel,
            state: state,
            repository: repository,
            fromCache: true,
          )
        : DetailLoaderPage(novel: novel, state: state, repository: repository),
  )) {
    return;
  }
  unawaited(
    pushNovelPage<void>(
      context,
      cached
          ? DetailPage(
              novel: novel,
              state: state,
              repository: repository,
              fromCache: true,
              coverHeroTag: coverHeroTag,
            )
          : DetailLoaderPage(
              novel: novel,
              state: state,
              repository: repository,
              coverHeroTag: coverHeroTag,
            ),
      reduceMotion: state.reduceMotion,
      paperFlight: coverHeroTag != null,
      slot: 'detail',
      explorationKey: ('book', novel.id),
    ),
  );
}

/// One destination owns directory loading and reading, so Back never exposes
/// a transient loading route or a details page that the user chose to skip.
class ReaderLoaderPage extends StatefulWidget {
  const ReaderLoaderPage({
    super.key,
    required this.novel,
    required this.state,
    required this.repository,
    this.fromCache = false,
  });
  final Novel novel;
  final LibraryState state;
  final NovelRepository repository;
  final bool fromCache;
  @override
  State<ReaderLoaderPage> createState() => _ReaderLoaderPageState();
}

class _ReaderLoaderPageState extends State<ReaderLoaderPage> {
  ReaderPreferences get _readerPreferences =>
      widget.state.readerPreferencesFor(widget.novel.id);
  late Future<Novel> _book = _load();
  Future<Novel> _load() async {
    Novel? book;
    if (widget.repository case final OfflineNovelRepository offline) {
      if (widget.fromCache || offline.offline) {
        if (!isLocalBook(widget.novel.id)) await offline.loadCache();
        book = await offline.cachedBook(widget.novel.id);
      }
    }
    book ??= (await widget.repository.detail(
      widget.novel,
    )).withChapters(await widget.repository.chapters(widget.novel.id));
    if (book.tags.isEmpty && widget.novel.tags.isNotEmpty) {
      book = book.withGenre(widget.novel.genre);
    }
    if (book.chapters.isEmpty) throw const FormatException('本书暂无可阅读的章节');
    await widget.state.rememberNovel(book);
    return book;
  }

  @override
  Widget build(BuildContext context) => _needsCloudBook(widget.repository,widget.state,widget.novel.id)
      ? DetailLoaderPage(novel:widget.novel,state:widget.state,repository:widget.repository)
      : FutureBuilder<Novel>(
    future: _book,
    builder: (context, snapshot) {
      if (snapshot.data case final book?) {
        var chapter = widget.state.chapterForNovel(book);
        if (widget.repository case final OfflineNovelRepository offline) {
          if ((widget.fromCache || offline.offline) &&
              !isLocalBook(book.id) &&
              offline.cache
                      .book(book.id)
                      ?.chapterBytes
                      .containsKey(book.chapters[chapter].id) !=
                  true) {
            final cached = book.chapters.indexWhere(
              (c) =>
                  offline.cache.book(book.id)?.chapterBytes.containsKey(c.id) ==
                  true,
            );
            if (cached >= 0) chapter = cached;
          }
        }
        return ReaderPage(
          novel: book,
          state: widget.state,
          repository: widget.repository,
          initialChapter: chapter,
          directEntry: true,
          animateEntry: true,
        );
      }
      final preferences = _readerPreferences;
      final chromeVisible = widget.state.readerChromeVisible;
      return ReaderAppearance(
        state: widget.state,
        bookId: widget.novel.id,
        child: Scaffold(
          body: Atmosphere(
            archiveBackdrop: false,
            child: GlassHeaderLayout(
              showHeader: chromeVisible || snapshot.hasError,
              header: ArchiveHeaderBar(
                leading: GlassIconButton(
                  icon: CupertinoIcons.back,
                  label: '返回',
                  onPressed: () => Navigator.pop(context),
                ),
                title: ArchiveRouteTitle(
                  title: widget.novel.title,
                  code: 'READ / OPEN',
                ),
              ),
              body: snapshot.hasError
                  ? ContentNotice(
                      icon: CupertinoIcons.exclamationmark_triangle,
                      title: '暂时无法打开本书',
                      message: snapshot.error is FormatException
                          ? (snapshot.error as FormatException).message
                          : '请检查网络或本机缓存后重试',
                      onRetry: () => setState(() => _book = _load()),
                    )
                  : !isLocalBook(widget.novel.id)
                  ? const ReaderLoadingIndicator()
                  : SafeArea(
                      top:
                          !(preferences.hideSystemStatus &&
                              preferences.mode == ReaderMode.scroll),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          preferences.leftMargin,
                          preferences.marginTop +
                              (chromeVisible
                                  ? FrostedHeader.toolbarHeight + 16
                                  : 16),
                          preferences.rightMargin,
                          preferences.marginBottom + 24,
                        ),
                        child: ReaderSkeleton(
                          vertical:
                              _readerPreferences.mode == ReaderMode.vertical,
                          expand: _readerPreferences.mode.paginated,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      );
    },
  );
}

void openReadingHistory(
  BuildContext context,
  LibraryState state,
  NovelRepository repository,
) => unawaited(
  pushNovelPage<void>(
    context,
    ReadingHistoryPage(
      state: state,
      repository: repository,
      onOpen: (pageContext, id, book) => openDetail(
        pageContext,
        book ??
            Novel(
              id: id,
              title: '书籍 $id',
              author: '',
              genre: '',
              summary: '',
              colors: const [Color(0xFF202020), Color(0xFF333333)],
            ),
        state,
        repository,
      ),
    ),
    reduceMotion: state.reduceMotion,
  ),
);

class NovelRow extends StatelessWidget {
  const NovelRow({
    super.key,
    required this.novel,
    required this.onTap,
    this.trailing,
    this.coverHeroTag,
    this.sourceLabel,
  });
  final Novel novel;
  final VoidCallback onTap;
  final Widget? trailing;
  final Object? coverHeroTag;
  final String? sourceLabel;

  @override
  Widget build(BuildContext context) => JellyTapSurface(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Row(
        children: [
          Stack(
            children: [
              Semantics(
                label: novel.title,
                image: true,
                child: NovelCover(
                  novel,
                  width: 56,
                  height: 76,
                  heroTag: coverHeroTag,
                ),
              ),
              if (sourceLabel != null)
                Positioned(
                  top: 3,
                  right: 3,
                  child: BookSourceBadge(sourceLabel!),
                ),
            ],
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ArchiveCode(ArchiveDesign.fileCode(novel.id)),
                const SizedBox(height: 4),
                AppText(
                  novel.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 7),
                AppText(
                  novel.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          trailing ?? const ArchiveIcon(CupertinoIcons.chevron_right, size: 15),
        ],
      ),
    ),
  );
}

class ShelfPage extends StatefulWidget {
  const ShelfPage({
    super.key,
    required this.books,
    required this.state,
    required this.repository,
    this.showHeader = true,
    this.compactMainPageControls = false,
    this.onSearch,
    this.navigation,
  });
  final List<Novel> books;
  final LibraryState state;
  final NovelRepository repository;
  final bool showHeader;
  final bool compactMainPageControls;
  final VoidCallback? onSearch;
  final HomeNavigation? navigation;

  Widget buildHeader(BuildContext context, {VoidCallback? search}) =>
      AnimatedBuilder(
        animation: state.navigationChanges,
        builder: (context, _) => Row(
          children: [
            Expanded(
              child: const ArchiveMasthead(
                title: '书架',
                code: '02 / PERSONAL ARCHIVE',
              ),
            ),
            GlassIconButton(
              icon: CupertinoIcons.clock,
              label: '阅读历史',
              onPressed: () => openReadingHistory(context, state, repository),
            ),
            if (state.combinedShelf && repository is OfflineNovelRepository)
              if ((repository as OfflineNovelRepository).local
                  case final local?)
                LocalBookImportButton(
                  books: local,
                  library: state,
                  onManage: () =>
                      openLocalLibrary(context, local, state, repository),
                ),
            GlassIconButton(
              key: const ValueKey('shelf-search-entry'),
              icon: CupertinoIcons.search,
              label: '搜索书架',
              onPressed: onSearch ?? search,
            ),
          ],
        ),
      );

  @override
  State<ShelfPage> createState() => _ShelfPageState();
}

enum _ShelfSort { recentRead, recentAdded, title, unimported }

class _ShelfPageState extends State<ShelfPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _modeTransition;
  final _gridViewport = ValueNotifier<BookGridViewport?>(null);
  late bool _lastCacheOnly;
  final _cacheAvailability = ValueNotifier(0);
  Set<int> _availableIds = const {};
  bool _cacheLoaded = false, _cacheFailed = false;
  OfflineNovelRepository? get _offline =>
      widget.repository is OfflineNovelRepository
      ? widget.repository as OfflineNovelRepository
      : null;
  bool get _cacheOnly =>
      widget.navigation?.readableShelfOnly ??
      (state.localReaderMode ||
          (state.adaptWhenOffline && _offline?.offline == true));
  bool _lastCombined = false;
  final Map<int, Future<Novel?>> _requests = {};
  late Map<int, Novel> _bookIndex;
  ({Set<int> all, List<int> saved, List<int> featured})? _projection;
  Map<String, String>? _shelfCategoryCache;
  String? _projectionQuery;
  String? _previewKey;
  Object? _previewScope;
  int _previewLimit = 0;
  Future<List<Novel>>? _previewRequest;
  final _query = TextEditingController();
  bool _standaloneSearch = false;
  bool get _hasUnimported => hasUnimportedBooks(state, _offline);
  String get _sourceFilter => effectiveShelfSource(state.shelfSourceFilter, _hasUnimported);
  Map<String,String> get _sourceOptions => {
    if (state.combinedShelf || _hasUnimported) 'all': '全部来源',
    if (state.combinedShelf) ...{'local':'本地导入','cached':'已缓存'},
    if (_hasUnimported) 'unimported':'未导入',
  };
  _ShelfSort get _sort => state.shelfSort == 'unimported' && !_hasUnimported
      ? _ShelfSort.recentRead :
      _ShelfSort.values.firstWhere((sort) => sort.name == state.shelfSort);
  LibraryState get state => widget.state;
  late final _changes = Listenable.merge([
    state,
    state.historyChanges,
    state.shelfViewChanges,
    if (widget.navigation != null) widget.navigation!,
    _cacheAvailability,
    state.organization,
    if (_offline?.local != null) _offline!.local!,
  ]);

  @override
  void initState() {
    super.initState();
    _bookIndex = {for (final book in widget.books) book.id: book};
    _changes.addListener(_invalidateProjection);
    _modeTransition = AnimationController(
      vsync: this,
      duration: NovelMotion.enter,
      value: 1,
    );
    _lastCacheOnly = _cacheOnly;
    _lastCombined = state.combinedShelf;
    _offline?.addListener(_offlineCacheChanged);
    widget.navigation?.addListener(_modeChanged);
    state.navigationChanges.addListener(_modeChanged);
    if (state.combinedShelf && _offline != null) {
      unawaited(_offline!.loadCache().catchError((Object _) {}));
    }
  }

  @override
  void didUpdateWidget(ShelfPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bookIndex = {for (final book in widget.books) book.id: book};
    _invalidateProjection();
  }

  void _invalidateProjection() {
    _projection = null;
    _shelfCategoryCache = null;
  }

  void _modeChanged() {
    if (_lastCacheOnly == _cacheOnly && _lastCombined == state.combinedShelf) {
      return;
    }
    _lastCacheOnly = _cacheOnly;
    _lastCombined = state.combinedShelf;
    if (state.combinedShelf && _offline?.cache.loaded == false) {
      unawaited(_offline!.loadCache().catchError((Object _) {}));
    }
    if (state.effectiveReduceMotion ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _modeTransition.value = 1;
    } else {
      _modeTransition.forward(from: 0);
    }
  }

  Widget _modeMotion(int index, Widget child) => AnimatedBuilder(
    animation: _modeTransition,
    child: child,
    builder: (context, child) {
      final delay = (index * .07).clamp(0.0, .24);
      final progress = Curves.easeOutCubic.transform(
        ((_modeTransition.value - delay) / (1 - delay)).clamp(0.0, 1.0),
      );
      return Transform.translate(
        offset: Offset(-8, 10) * (1 - progress),
        child: child,
      );
    },
  );

  void _offlineCacheChanged() {
    if (!_cacheOnly && !state.combinedShelf) return;
    final source = _offline!;
    final ids = {
      for (final book in source.cache.books)
        if (book.cachedCount > 0) book.novel.id,
    };
    final loaded = source.cache.loaded;
    final failed = source.cacheError != null;
    if (setEquals(ids, _availableIds) &&
        loaded == _cacheLoaded &&
        failed == _cacheFailed) {
      return;
    }
    _availableIds = ids;
    _cacheLoaded = loaded;
    _cacheFailed = failed;
    _cacheAvailability.value++;
  }

  @override
  void dispose() {
    _changes.removeListener(_invalidateProjection);
    widget.navigation?.removeListener(_modeChanged);
    state.navigationChanges.removeListener(_modeChanged);
    _modeTransition.dispose();
    _offline?.removeListener(_offlineCacheChanged);
    _cacheAvailability.dispose();
    _gridViewport.dispose();
    _query.dispose();
    super.dispose();
  }

  bool _matches(int id, String term) {
    if (_cacheOnly && _offline?.availableOffline(id) != true && !state.cloudBooks.containsKey(id)) return false;
    final book = _known(id);
    if (!bookshelfMatchesCategory(id, state, book: book)) return false;
    if (term.isNotEmpty &&
        !'$id ${book?.title ?? ''} ${book?.author ?? ''}'
            .toLowerCase()
            .contains(term)) {
      return false;
    }
    final read = state.hasRead(id);
    final finished = book != null && state.finishedReading(book);
    return switch (state.shelfFilter) {
      'unread' => !read,
      'reading' => read && !finished,
      'finished' => finished,
      _ => true,
    };
  }

  Novel? _known(int id) {
    final local = _offline?.local?.book(id);
    if (local != null) return local;
    if (_cacheOnly || state.combinedShelf) {
      final cached = _offline?.cache.book(id)?.novel;
      if (cached != null) return cached;
    }
    final cached = state.cachedNovel(id);
    if (cached != null) return cached;
    return _bookIndex[id];
  }

  Future<Novel?> _resolve(int id) async {
    final book = await widget.repository.find(id);
    if (book != null) await state.rememberNovel(book);
    return book;
  }

  Future<List<Novel>> _resolvePreview(List<int> ids) async {
    final resolved = <int, Novel>{};
    var cursor = 0;
    Future<void> next() async {
      while (cursor < ids.length) {
        final id = ids[cursor++];
        try {
          final book =
              _known(id) ?? await _requests.putIfAbsent(id, () => _resolve(id));
          if (book != null) resolved[id] = book;
        } catch (_) {
          // Failed books keep the existing retry/remove actions in the list.
        }
      }
    }

    await Future.wait(List.generate(ids.length.clamp(0, 4), (_) => next()));
    return [
      for (final id in ids)
        if (resolved[id] != null) resolved[id]!,
    ];
  }

  Widget _preview(List<int> ids) {
    final scope = (
      _cacheOnly,
      state.combinedShelf,
      state.shelfContent.followCollection
          ? (
              state.shelfSort,
              state.shelfFilter,
              _sourceFilter,
              state.organization.shelfSelected,
              _query.text,
            )
          : (state.shelfContent.record, _shelfContentCategory),
    );
    final preferences = state.shelfPreferences;
    final limit = preferences.progressiveLoad
        ? BookShelfPreferences.lookAhead + 1
        : preferences.maximumBooks;
    if (_previewScope != scope) {
      _previewScope = scope;
      _previewLimit = limit;
      _previewKey = null;
    }
    final pending = ids
        .take(
          preferences.progressiveLoad ? math.max(limit, _previewLimit) : limit,
        )
        .toList(growable: false);
    final known = {
      for (final id in pending)
        if (_known(id) case final book?) id: book,
    };
    final ready = known.length == pending.length;
    final key = pending.join(',');
    if (!ready && _previewKey != key) {
      _previewKey = key;
      _previewRequest = _resolvePreview(
        pending.where((id) => !known.containsKey(id)).toList(),
      );
    }
    return FutureBuilder<List<Novel>>(
      key: ValueKey(('shelf-preview-state', scope)),
      future: ready ? null : _previewRequest,
      builder: (context, snapshot) {
        final resolved = {
          for (final book in snapshot.data ?? const <Novel>[]) book.id: book,
          ...known,
        };
        final books = [
          for (final id in pending)
            if (resolved[id] case final book?) book,
        ];
        final waiting =
            !ready && snapshot.connectionState != ConnectionState.done;
        if (books.isNotEmpty) {
          return ArchiveFileCarousel(
            key: const ValueKey('bookshelf-preview'),
            books: books,
            maximumBooks: preferences.maximumBooks,
            loadMore: pending.length < ids.length || waiting
                ? (requiredCount) async {
                    if (waiting) await _previewRequest;
                    final wanted = math.min(
                      ids.length,
                      requiredCount + pending.length - books.length,
                    );
                    if (wanted > _previewLimit &&
                        mounted &&
                        _previewScope == scope) {
                      setState(() => _previewLimit = wanted);
                    }
                  }
                : null,
            library: state,
            entry: ReadingEntry.shelf,
            reduceMotion: state.reduceMotion,
            animateEntrance: true,
            repeatFill: state.shelfPreferences.repeatFill,
            progressiveLoad: preferences.progressiveLoad,
            sourceLabel: state.combinedShelf
                ? (book) => bookshelfSource(book.id, _offline)
                : null,
            onOpen: (book, tag) => openDetail(
              context,
              book,
              state,
              widget.repository,
              coverHeroTag: tag,
              fromCache: _cacheOnly,
              entry: ReadingEntry.shelf,
            ),
          );
        }
        if (waiting) {
          return const ArchiveShelfSkeleton();
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Column(
            children: [
              const AppText('立体书架暂未载入，下方列表仍可整理书籍。'),
              const SizedBox(height: 12),
              GlassTextButton(
                onPressed: () => setState(() {
                  for (final id in pending) {
                    if (_known(id) == null) _requests.remove(id);
                  }
                  _previewKey = null;
                }),
                child: const AppText('重新载入'),
              ),
            ],
          ),
        );
      },
    );
  }

  ({Set<int> all, List<int> saved, List<int> featured}) _projectBooks() {
    final query = _query.text.trim().toLowerCase();
    if (_projection != null && _projectionQuery == query) return _projection!;
    final all = bookshelfIds(
      state,
      _offline,
      readableOnly: _cacheOnly,
      filterCategory: false,
    );
    final saved = all.where((id) => _matches(id, query)).toList();
    final sort = _sort;
    // Resolve sort keys once. In a large shelf, comparators otherwise repeat
    // source lookups O(n log n) times and previously scanned widget.books too.
    final added = <int, int>{};
    int addedAt(int id) => added[id] ??= _addedAt(id);
    final missing = sort == _ShelfSort.unimported
        ? saved.where((id) => unimportedBook(id, state, _offline)).toSet()
        : const <int>{};
    final read = sort == _ShelfSort.unimported || sort == _ShelfSort.recentRead
        ? {for (final id in saved) id: state.lastReadAt(id)}
        : const <int, int>{};
    final titles = sort == _ShelfSort.title
        ? {for (final id in saved) id: _known(id)?.title ?? '$id'}
        : const <int, String>{};
    saved.sort((a, b) {
      if (missing.contains(a) != missing.contains(b)) return missing.contains(a) ? -1 : 1;
      final result = switch (sort) {
        _ShelfSort.unimported || _ShelfSort.recentRead => read[b]!.compareTo(read[a]!),
        _ShelfSort.recentAdded => addedAt(b).compareTo(addedAt(a)),
        _ShelfSort.title => titles[a]!.compareTo(titles[b]!),
      };
      if (result != 0) return result;
      final order = addedAt(b).compareTo(addedAt(a));
      return order != 0 ? order : a.compareTo(b);
    });
    final content = state.shelfContent;
    final contentCategory = content.followCollection
        ? '_all'
        : _shelfContentCategory;
    final contentSource = effectiveShelfSource(content.source, _hasUnimported);
    final featured = content.followCollection
        ? saved
        : bookshelfIds(
                state,
                _offline,
                readableOnly: _cacheOnly,
                filterSource: false,
                filterCategory: false,
              )
              .where(
                (id) =>
                    bookshelfMatchesSource(
                      id,
                      state,
                      _offline,
                      source: contentSource,
                    ) &&
                    bookshelfMatchesCategory(
                      id,
                      state,
                      book: _known(id),
                      category: contentCategory,
                    ) &&
                    shelfContentMatchesReading(
                      id,
                      _known(id),
                      state,
                      content.readingFilter,
                    ),
              )
              .toList();
    if (!content.followCollection) {
      sortShelfContentIds(
        featured,
        content.sort,
        isUnimported: (id) => unimportedBook(id, state, _offline),
        readAt: state.lastReadAt,
        addedAt: _addedAt,
        title: (id) => _known(id)?.title ?? '$id',
      );
    }
    _projectionQuery = query;
    return _projection = (all: all, saved: saved, featured: featured);
  }

  Map<String, String> get _shelfContentCategories =>
      _shelfCategoryCache ??= _buildShelfContentCategories();

  Map<String, String> _buildShelfContentCategories() {
    final organization = state.organization;
    final authors =
        bookshelfIds(
              state,
              _offline,
              readableOnly: _cacheOnly,
              filterSource: false,
              filterCategory: false,
            )
            .map(_known)
            .whereType<Novel>()
            .map((book) => LocalLibraryPreferences.authorName(book.author))
            .toSet()
            .toList()
          ..sort();
    return {
      LocalLibraryPreferences.all: '全部书籍',
      LocalLibraryPreferences.unfiled: '未分类',
      ...organization.groups,
      for (final author in authors)
        LocalLibraryPreferences.authorCategory(author): '作者 · $author',
      if (shelfContentDynamicCategoryLabel(state.shelfContent.category)
          case final label?)
        if (!authors.any(
          (author) =>
              LocalLibraryPreferences.authorCategory(author) ==
              state.shelfContent.category,
        ))
          state.shelfContent.category: '$label（暂无匹配）',
    };
  }

  String get _shelfContentCategory =>
      _shelfContentCategories.containsKey(state.shelfContent.category)
      ? state.shelfContent.category
      : LocalLibraryPreferences.all;

  int _addedAt(int id) => isLocalBook(id)
      ? (_offline?.local?.contains(id) == true ? _offline!.local!.importedAt(id) : state.cloudBooks[id]?['added'] ?? 0)
      : state.addedAt(id);

  @override
  Widget build(BuildContext context) => ActiveListenableBuilder(
    listenable: _changes,
    builder: (context) {
      final (:all, :saved, :featured) = _projectBooks();
      final hasLocalBooks = _offline?.local?.books.isNotEmpty ?? false;
      final cacheLoading =
          !hasLocalBooks &&
          (_cacheOnly || state.combinedShelf) &&
          _offline?.cache.loaded == false &&
          _offline?.cacheError == null;
      final featuredCount = state.shelfViewMode.hasShelf
          ? state.shelfPreferences.featuredCount(featured.length)
          : 0;
      final showPreview = featuredCount > 0;
      final grid = state.shelfViewMode.isGrid;
      final previewRows = state.shelfViewMode.hasShelf ? 2 : 0;
      return GlassHeaderLayout(
        showHeader: widget.showHeader,
        header: widget.onSearch != null || state.combinedShelf
            ? widget.buildHeader(
                context,
                search: () =>
                    setState(() => _standaloneSearch = !_standaloneSearch),
              )
            : Row(
                children: [
                  const Expanded(
                    child: ArchiveMasthead(
                      title: '书架',
                      code: '02 / PERSONAL ARCHIVE',
                    ),
                  ),
                  GlassIconButton(
                    icon: CupertinoIcons.search,
                    label: '搜索书架',
                    onPressed: () =>
                        setState(() => _standaloneSearch = !_standaloneSearch),
                  ),
                ],
              ),
        body: CompactMainPageControls(
          enabled: widget.compactMainPageControls,
          child: cacheLoading
              ? LibrarySkeleton(
                  featured: state.shelfViewMode.hasShelf,
                  grid: grid,
                  gridDensity: state.shelfGridDensity,
                )
              : !hasLocalBooks &&
                    _cacheOnly &&
                    _offline?.cache.loaded == false &&
                    _offline?.cacheError != null
              ? ContentNotice(
                  icon: CupertinoIcons.exclamationmark_triangle,
                  title: '离线书库暂未载入',
                  message: '缓存目录读取失败，请重试',
                  onRetry: () =>
                      _offline!.loadCache().catchError((Object _) {}),
                )
              : BookCollectionView.builder(
                  key: const PageStorageKey('shelf'),
                  shareRowGlass: !grid,
                  grid: grid,
                  gridDensity: state.shelfGridDensity,
                  onGridViewport: (v) => _gridViewport.value = v,
                  leadingCount: 1 + previewRows,
                  padding: EdgeInsets.fromLTRB(
                    24,
                    MediaQuery.paddingOf(context).top +
                        FrostedHeader.toolbarHeight +
                        20,
                    24,
                    DockLayout.scrollPaddingOf(context),
                  ),
                  itemCount:
                      (saved.isEmpty ? 1 : saved.length) + 1 + previewRows,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 22),
                        child: state.shelfViewMode.hasShelf
                            ? BookCollectionRegionToolbar(
                                title: '立体书架',
                                category: state.shelfContent.followCollection
                                    ? state.organization.nameOf(
                                        state.organization.shelfSelected,
                                      )
                                    : _shelfContentCategories[_shelfContentCategory] ??
                                          '全部书籍',
                                count: featured.length,
                                categoryKey: const ValueKey(
                                  'shelf-upper-category',
                                ),
                                filterKey: const ValueKey('shelf-upper-filter'),
                                viewKey: const ValueKey('shelf-upper-view'),
                                onCategory: _upperShelfCategories,
                                onFilter: _upperShelfFilters,
                                onView: () => _viewOptions(
                                  target: BookCollectionViewTarget.shelf,
                                ),
                              )
                            : _lowerShelfToolbar(saved.length),
                      );
                    }
                    if (saved.isEmpty && index == 1 + previewRows) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 90),
                        child: Column(
                          children: [
                            ArchiveIcon.symbol(
                              ArchiveSymbol.shelf,
                              key: const ValueKey('empty-shelf-icon'),
                              ambient: true,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                              size: 34,
                            ),
                            const SizedBox(height: 18),
                            AppText(
                              all.isNotEmpty ||
                                      (state.combinedShelf || _hasUnimported) &&
                                          _sourceFilter != 'all'
                                  ? '没有符合条件的书'
                                  : _cacheOnly
                                  ? '没有可离线阅读的书'
                                  : state.shelf.isEmpty
                                  ? '书架还空着'
                                  : '没有符合条件的书',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            AppText(
                              _cacheOnly
                                  ? state.combinedShelf
                                        ? '已缓存的收藏和本地导入书籍会显示在这里'
                                        : '已缓存正文的收藏会显示在这里，本地导入请到「本地」阅读'
                                  : state.combinedShelf && all.isEmpty
                                  ? '收藏喜欢的书，或点击右上角 ＋ 导入书籍'
                                  : state.shelf.isEmpty
                                  ? '在发现页收藏喜欢的书'
                                  : '试试其他关键词或切回全部',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    if (previewRows > 0 && index == 1) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: showPreview
                            ? _preview(featured)
                            : AppText(
                                featured.isEmpty
                                    ? '立体书架暂无符合条件的书籍'
                                    : '当前范围共 ${featured.length} 本，达到 ${state.shelfPreferences.minimumBooks} 本时显示立体书架。',
                                style: const TextStyle(fontSize: 13),
                              ),
                      );
                    }
                    if (previewRows > 0 && index == 2) {
                      return Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: _lowerShelfToolbar(saved.length),
                      );
                    }
                    final rowIndex = index - 1 - previewRows;
                    final id = saved[rowIndex];
                    final book = _known(id);
                    return FutureBuilder<Novel?>(
                      key: ValueKey('shelf-resolve-$id'),
                      initialData: book,
                      future: book == null
                          ? _requests.putIfAbsent(id, () => _resolve(id))
                          : _requests[id],
                      builder: (context, snapshot) {
                        final resolved = book ?? snapshot.data;
                        final pending =
                            snapshot.connectionState != ConnectionState.done;
                        return _modeMotion(
                          rowIndex,
                          LoadedContentSequence(
                            generation: resolved?.id,
                            child: resolved != null
                                ? LoadedContentItem(
                                    index: rowIndex,
                                    placeholder: grid
                                        ? const BookGridSkeleton()
                                        : const BookRowSkeleton(),
                                    child: grid
                                        ? _gridRow(context, resolved)
                                        : _row(context, resolved),
                                  )
                                : _unresolvedRow(
                                    id,
                                    pending: pending,
                                    grid: grid,
                                  ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      );
    },
  );

  Widget _lowerShelfToolbar(int count) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BookCollectionRegionToolbar(
        title: state.shelfViewMode.isGrid ? '图书宫格' : '图书列表',
        category: state.organization.nameOf(state.organization.shelfSelected),
        count: count,
        categoryKey: const ValueKey('shelf-category'),
        filterKey: const ValueKey('shelf-filter'),
        viewKey: const ValueKey('shelf-view'),
        activeFilters:
            (state.shelfFilter == 'all' ? 0 : 1) +
            ((state.combinedShelf || _hasUnimported) && _sourceFilter != 'all' ? 1 : 0),
        onCategory: _lowerShelfCategories,
        onFilter: _libraryOptions,
        onView: () => _viewOptions(target: BookCollectionViewTarget.collection),
      ),
      if (_standaloneSearch) ...[
        const SizedBox(height: 12),
        AppSearchField(
          inputKey: const ValueKey('shelf-search'),
          controller: _query,
          hint: '在下方书目中查找书名、作者或 ID',
          onChanged: (_) => setState(() {}),
        ),
      ],
    ],
  );

  Future<void> _lowerShelfCategories() {
    final ids = bookshelfIds(
      state,
      _offline,
      filterSource: false,
      filterCategory: false,
    );
    final known = [for (final id in ids) ?_known(id)];
    return showBookCategories(
      context,
      state.organization,
      shelf: true,
      books: known,
      unknownAuthorCount: ids.length - known.length,
      reduceMotion: state.reduceMotion,
    );
  }

  Future<void> _upperShelfCategories() async {
    final chosen = await chooseBookCollectionRegionCategory(
      context,
      options: _shelfContentCategories,
      selected: state.shelfContent.followCollection
          ? state.organization.shelfSelected
          : _shelfContentCategory,
      reduceMotion: state.reduceMotion,
    );
    if (chosen != null && mounted) {
      await _saveShelfContent(
        state.shelfContent.copyWith(followCollection: false, category: chosen),
      );
    }
  }

  Future<void> _upperShelfFilters() => showJellySheet<void>(
    context: context,
    reduceMotion: state.reduceMotion,
    heightFactor: .78,
    builder: (_) => AnimatedBuilder(
      animation: Listenable.merge([state.shelfViewChanges, state.organization]),
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: BookShelfContentOptions(
          value: state.shelfContent,
          onChanged: _saveShelfContent,
          categoryOptions: _shelfContentCategories,
          sourceOptions: _sourceOptions,
          hint: '只调整立体书架，下方列表保留自己的分类、筛选和排序。',
          reduceMotion: state.reduceMotion,
        ),
      ),
    ),
  );

  Widget _unresolvedRow(int id, {required bool pending, required bool grid}) {
    if (pending) {
      return grid
          ? BookGridSkeleton(label: '正在载入书籍 $id')
          : BookRowSkeleton(label: '正在载入书籍 $id');
    }
    void retry() {
      setState(() {
        _requests[id] = _resolve(id);
      });
    }

    final action = GlassMenuAnchor(
      child: Builder(
        builder: (buttonContext) => grid
            ? GlassIconButton.custom(
                label: '书籍 $id 书架操作',
                onPressed: () => _bookMenu(buttonContext, id),
                liveGlass: false,
                transparent: true,
                child: const ArchiveIcon(CupertinoIcons.ellipsis, size: 18),
              )
            : GlassIconButton(
                icon: CupertinoIcons.ellipsis,
                label: '书籍 $id 书架操作',
                onPressed: () => _bookMenu(buttonContext, id),
              ),
      ),
    );
    if (grid) {
      return BookGridFailure(id: id, onRetry: retry, trailing: action);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Row(
        children: [
          const ArchiveIcon(CupertinoIcons.book, size: 26),
          const SizedBox(width: 15),
          Expanded(child: AppText('书籍 $id 暂未载入')),
          GlassTextButton(onPressed: retry, child: const AppText('重试')),
          action,
        ],
      ),
    );
  }

  String _progressLabel(Novel book) => !state.hasRead(book.id)
      ? '未读'
      : state.finishedReading(book)
      ? '已读完'
      : (book.chapters.isNotEmpty || book.chapterCount > 0)
      ? '${(book.chapters.isEmpty ? state.displayChapterFor(book.id) : state.chapterForNovel(book)) + 1}/${book.chapters.isNotEmpty ? book.chapters.length : book.chapterCount}'
      : '第 ${state.displayChapterFor(book.id) + 1} 章';

  Widget _gridRow(BuildContext context, Novel book) => BookGridTile(
    key: ValueKey('shelf-grid-book-${book.id}'),
    book: book,
    sourceLabel: state.combinedShelf || unimportedBook(book.id, state, _offline)
        ? bookshelfSource(book.id, _offline)
        : null,
    coverHeroTag: CoverHeroTag(this, book.id),
    progress: _progressLabel(book),
    onTap: () => openDetail(
      context,
      book,
      state,
      widget.repository,
      coverHeroTag: CoverHeroTag(this, book.id),
      fromCache: _cacheOnly,
      entry: ReadingEntry.shelf,
    ),
    trailing: GlassMenuAnchor(
      child: Builder(
        builder: (buttonContext) => GlassIconButton.custom(
          label: '${book.title}书架操作',
          onPressed: () => _bookMenu(buttonContext, book.id, book: book),
          liveGlass: false,
          transparent: true,
          child: const ArchiveIcon(CupertinoIcons.ellipsis, size: 18),
        ),
      ),
    ),
  );

  Widget _row(BuildContext context, Novel book) => NovelRow(
    key: ValueKey('shelf-book-${book.id}'),
    novel: book,
    sourceLabel: state.combinedShelf || unimportedBook(book.id, state, _offline)
        ? bookshelfSource(book.id, _offline)
        : null,
    coverHeroTag: CoverHeroTag(this, book.id),
    onTap: () => openDetail(
      context,
      book,
      state,
      widget.repository,
      coverHeroTag: CoverHeroTag(this, book.id),
      fromCache: _cacheOnly,
      entry: ReadingEntry.shelf,
    ),
    trailing: SizedBox(
      width: 74,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassMenuAnchor(
            child: Builder(
              builder: (buttonContext) => GlassIconButton(
                icon: CupertinoIcons.ellipsis,
                label: '${book.title}书架操作',
                onPressed: () => _bookMenu(buttonContext, book.id, book: book),
              ),
            ),
          ),
          AppText(
            _progressLabel(book),
            style: TextStyle(
              fontSize: 10,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _libraryOptions() => showJellySheet<void>(
    context: context,
    reduceMotion: state.reduceMotion,
    heightFactor: .78,
    builder: (_) => AnimatedBuilder(
      animation: Listenable.merge([state.shelfViewChanges, _gridViewport]),
      builder: (context, _) {
        void save({
          String? layout,
          String? filter,
          String? source,
          String? sort,
          BookGridDensity? gridDensity,
        }) {
          unawaited(
            state
                .setShelfView(
                  layout: layout,
                  filter: filter,
                  source: source,
                  sort: sort,
                  gridDensity: gridDensity,
                )
                .catchError((Object _) {
                  if (mounted) showNovelFeedback(this.context, '书架偏好保存失败，请重试');
                }),
          );
        }

        return LibraryViewOptions(
          showView: false,
          shelf: state.shelfLayout == 'shelf',
          layout: state.shelfLayout,
          onLayout: (v) => save(layout: v),
          gridDensity: state.shelfGridDensity,
          gridViewport: _gridViewport.value,
          onGridDensity: (v) => save(gridDensity: v),
          reading: state.shelfFilter,
          sort: _sort.name,
          hasUnimported: _hasUnimported,
          combined: state.combinedShelf,
          source: state.combinedShelf || _hasUnimported ? _sourceFilter : null,
          onView: (v) => save(layout: v ? 'shelf' : 'list'),
          onReading: (v) => save(filter: v),
          onSource: (v) => save(source: v),
          onSort: (v) => save(sort: v),
          footer:
              state.combinedShelf && _offline?.local?.books.isNotEmpty == true
              ? GlassTextButton(
                  key: const ValueKey('shelf-manage-local'),
                  onPressed: () => openLocalBookBatch(
                    context,
                    books: _offline!.local!,
                    library: state,
                  ),
                  child: const AppText('批量整理本地书'),
                )
              : null,
        );
      },
    ),
  );

  Future<void> _viewOptions({
    BookCollectionViewTarget target = BookCollectionViewTarget.all,
  }) async {
    var all = false;
    await showJellySheet<void>(
      context: context,
      reduceMotion: state.reduceMotion,
      heightFactor: .82,
      builder: (sheet) => AnimatedBuilder(
        animation: Listenable.merge([state.shelfViewChanges, _gridViewport]),
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: BookCollectionViewOptions(
            target: target,
            onShowLayoutOptions: () {
              all = true;
              Navigator.pop(sheet);
            },
            mode: state.shelfViewMode,
            gridDensity: state.shelfGridDensity,
            gridViewport: _gridViewport.value,
            shelfPreferences: state.shelfPreferences,
            shelfContent: state.shelfContent,
            shelfCategoryOptions: _shelfContentCategories,
            shelfSourceOptions: _sourceOptions,
            shelfContentHint: '仅调整上方立体书架；下方继续使用页面上的分类、筛选和排序。',
            reduceMotion: state.reduceMotion,
            onShelfPreferencesChanged: (preferences) =>
                _saveShelfView(shelfPreferences: preferences),
            onModeChanged: (mode) => _saveShelfView(mode: mode),
            onGridDensityChanged: (density) => _saveShelfView(density: density),
          ),
        ),
      ),
    );
    if (all && mounted) await _viewOptions();
  }

  Future<void> _saveShelfContent(BookShelfContentPreferences value) async {
    try {
      await state.setShelfContent(value);
    } catch (_) {
      if (mounted) showNovelFeedback(context, '立体书架偏好保存失败，请重试');
    }
  }

  Future<void> _saveShelfView({
    BookCollectionMode? mode,
    BookGridDensity? density,
    BookShelfPreferences? shelfPreferences,
  }) async {
    try {
      await state.setShelfView(
        mode: mode,
        gridDensity: density,
        shelfPreferences: shelfPreferences,
      );
    } catch (_) {
      if (mounted) showNovelFeedback(context, '视图偏好保存失败，请重试');
    }
  }

  Future<void> _bookMenu(BuildContext context, int id, {Novel? book}) async {
    final local = isLocalBook(id) ? _offline?.local : null;
    final localBook = local?.book(id);
    if (local != null && localBook != null) {
      await showLocalBookActions(
        context,
        pageContext: this.context,
        book: localBook,
        books: local,
        library: state,
      );
      return;
    }
    final action = await showGlassMenu<String>(
      context: context,
      reduceMotion: state.reduceMotion,
      builder: (menuContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassMenuItem(
            label: '移至分类',
            onPressed: () => Navigator.pop(menuContext, 'category'),
          ),
          if (isLocalBook(id))
            GlassMenuItem(
              order: 1,
              label: '续读',
              onPressed: () => Navigator.pop(menuContext, 'request'),
            )
          else GlassMenuItem(
            order: 1,
            label: !state.contains(id) ? '加入收藏书架' : '移出书架',
            onPressed: () => Navigator.pop(
              menuContext,
              state.contains(id) ? 'remove' : 'add',
            ),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'request') {
      final snapshot = book ?? state.cachedNovel(id);
      if (snapshot != null) openDetail(this.context, snapshot, state, widget.repository, forceDetails: true);
      return;
    }
    if (action == 'add') {
      try {
        await state.setShelfMembership(id, true, novel: book);
      } catch (_) {
        if (context.mounted) showNovelFeedback(context, '书架操作保存失败，请重试');
      }
      return;
    }
    if (action == 'category') {
      final group = await chooseBookCategory(
        this.context,
        state.organization,
        bookId: id,
        reduceMotion: state.reduceMotion,
      );
      if (group != null) {
        try {
          await state.organization.assign(id, group);
        } catch (_) {
          if (mounted) showNovelFeedback(this.context, '分类保存失败，请重试');
        }
      }
      return;
    }
    if (action != 'remove' || !state.contains(id)) return;
    final addedAt = state.addedAt(id);
    try {
      await state.setShelfMembership(id, false);
    } catch (_) {
      if (context.mounted) showNovelFeedback(context, '书架操作保存失败，请重试');
      return;
    }
    final revision = state.shelfRevision(id);
    if (!mounted) return;
    showNovelFeedback(
      this.context,
      _offline?.availableOffline(id) == true ? '已移出书架，缓存和阅读进度保留' : '已移出书架',
      actionLabel: '撤销',
      action: () async {
        if (!state.contains(id) && state.shelfRevision(id) == revision) {
          await state.setShelfMembership(
            id,
            true,
            novel: book,
            restoredAddedAt: addedAt,
          );
        }
      },
    );
  }
}

Future<void> openLocalLibrary(
  BuildContext context,
  LocalBookStore books,
  LibraryState state,
  NovelRepository repository,
) => pushNovelPage<void>(
  context,
  LocalLibraryPage(
    books: books,
    state: state,
    onOpen: (page, novel) =>
        openDetail(page, novel, state, repository, entry: ReadingEntry.local),
    onOpenWithCover: (page, novel, tag) => openDetail(
      page,
      novel,
      state,
      repository,
      coverHeroTag: tag,
      entry: ReadingEntry.local,
    ),
  ),
  reduceMotion: state.reduceMotion,
);

class InlineSearchResults extends StatelessWidget {
  const InlineSearchResults({
    super.key,
    required this.state,
    required this.repository,
    required this.feed,
    required this.onOpenBook,
    this.onRecall,
    this.emptyQueryTitle = '你可能会喜欢',
    this.showSources = false,
    this.fromCache = false,
    this.allowBlockedTags = false,
    this.entry = ReadingEntry.discovery,
  });
  final LibraryState state;
  final NovelRepository repository;
  final NovelFeedController feed;
  final VoidCallback onOpenBook;
  final ValueChanged<String>? onRecall;
  final String emptyQueryTitle;
  final bool showSources, fromCache, allowBlockedTags;
  final ReadingEntry entry;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: feed,
    builder: (context, _) => feed.searchGroups.isNotEmpty
        ? _buildGroupedResults(context)
        : LoadedContentSequence(
            generation: feed.resultReplacesRetained
                ? null
                : feed.resultRevision,
            firstIndex: feed.resultStartIndex == 0
                ? 0
                : feed.resultStartIndex + 1,
            child: _buildResults(context),
          ),
  );

  Widget _buildGroupedResults(BuildContext context) => FeedRefresh(
    feed: feed,
    child: CustomScrollView(
      key: PageStorageKey(('grouped-search-results', feed.query)),
      clipBehavior: LibraryReflowScope.clipOf(context),
      physics: const AlwaysScrollableScrollPhysics(),
      cacheExtent: BookCollectionLayout.cacheExtentFor(
        MediaQuery.sizeOf(context).width - 48,
        base: 250,
      ),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            24,
            MediaQuery.paddingOf(context).top +
                FrostedHeader.toolbarHeight +
                20,
            24,
            MediaQuery.viewPaddingOf(context).bottom + 24,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (allowBlockedTags)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        BlockedTagsButton(
                          key: const ValueKey('search-blocked-tags-manage'),
                          state: state,
                          feed: feed,
                          compact: true,
                        ),
                        if (feed.blockedItemCount > 0) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: AppText(
                              '当前已隐藏 ${feed.blockedItemCount} 条结果',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              for (final group in feed.searchGroups)
                LoadedContentSequence(
                  key: ValueKey('search-group-${group.searchField.name}'),
                  generation: group.resultReplacesRetained
                      ? null
                      : group.resultRevision,
                  firstIndex: group.resultStartIndex + 1,
                  child: SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: group.searchField == BookSearchField.title
                                ? 0
                                : 20,
                            bottom: 10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: AppText(
                                  group.searchField.label,
                                  key: ValueKey(
                                    'search-group-heading-${group.searchField.name}',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (group.hasLoaded || group.items.isNotEmpty)
                                AppText(
                                  group.hasBlockedTags
                                      ? '已显示 ${group.items.length}'
                                      : group.totalItems == null ||
                                            group.error != null ||
                                            group.searchNotice != null
                                      ? '已找到 ${group.items.length}'
                                      : '${group.totalItems} 个结果',
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                    fontSize: 13,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      BookCollectionSliver(
                        itemCount: group.items.length,
                        itemBuilder: (context, index) {
                          final book = group.items[index];
                          final hero = CoverHeroTag(group, book.id);
                          return LoadedContentItem(
                            index: index + 1,
                            placeholder: const BookRowSkeleton(),
                            child: NovelRow(
                              key: ValueKey((
                                'search-group-book',
                                group.searchField,
                                book.id,
                              )),
                              novel: book,
                              sourceLabel: showSources
                                  ? bookshelfSource(
                                      book.id,
                                      repository is OfflineNovelRepository
                                          ? repository as OfflineNovelRepository
                                          : null,
                                    )
                                  : null,
                              coverHeroTag: hero,
                              onTap: () {
                                onOpenBook();
                                openDetail(
                                  context,
                                  book,
                                  state,
                                  repository,
                                  coverHeroTag: hero,
                                  fromCache: fromCache,
                                  entry: entry,
                                );
                              },
                            ),
                          );
                        },
                      ),
                      SliverToBoxAdapter(
                        child: _SearchGroupFooter(
                          feed: group,
                          reduceMotion: state.reduceMotion,
                          onManageBlockedTags: allowBlockedTags
                              ? () => showBlockedTagsSettings(
                                  context,
                                  state: state,
                                  feed: feed,
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: _SearchKeyboardClearance()),
      ],
    ),
  );

  Widget _buildEmptyResults(BuildContext context) {
    if (feed.query.isEmpty &&
        onRecall != null &&
        state.recentSearches.isNotEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          24,
          MediaQuery.paddingOf(context).top + FrostedHeader.toolbarHeight + 20,
          24,
          24,
        ),
        children: [
          RecentSearches(state: state, onRecall: onRecall!),
          if (feed.loading && !feed.hasLoaded)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: BookCollectionSkeleton(rows: 2),
            )
          else if (feed.error != null)
            Column(
              children: [
                const AppText('推荐载入失败，仍可搜索书名或作者'),
                GlassTextButton(
                  onPressed: feed.retry,
                  child: const AppText('重试'),
                ),
              ],
            )
          else
            const AppText('搜索书名或作者，开始寻找故事。'),
        ],
      );
    }
    if (feed.loading && !feed.hasLoaded) {
      return SearchSkeleton(status: feed.tagProgressLabel);
    }
    if (feed.error != null) {
      return ContentNotice(
        icon: CupertinoIcons.wifi_exclamationmark,
        title: '搜索失败，请稍后重试',
        message: feed.failureMessage,
        onRetry: feed.retry,
      );
    }
    if (feed.blockedItemCount > 0) {
      return ContentNotice(
        icon: CupertinoIcons.eye_slash,
        title: '当前结果已被标签屏蔽',
        message: '可管理屏蔽标签，或继续加载后续结果。',
        secondaryAction: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (allowBlockedTags)
              BlockedTagsButton(
                key: const ValueKey('search-blocked-tags-manage'),
                state: state,
                feed: feed,
                label: '管理屏蔽标签',
              ),
            if (feed.loading)
              const AppText('正在加载…')
            else if (feed.hasMore)
              GlassTextButton(
                key: const ValueKey('search-blocked-tags-more'),
                onPressed: feed.loadMore,
                child: const AppText('继续加载'),
              ),
          ],
        ),
      );
    }
    if (feed.hasLoaded && feed.hasMore) {
      return ContentNotice(
        icon: CupertinoIcons.search,
        title: '这一页没有可显示的书籍',
        message: '书源还有后续结果。',
        secondaryAction: FeedFooter(feed: feed, horizontalPadding: 0),
      );
    }
    return ContentNotice(
      icon: CupertinoIcons.search,
      title: feed.searchNotice == null ? '没有找到相关故事' : '部分搜索暂未完成',
      message: feed.searchNotice ?? '试试更短的书名或作者名',
      onRetry: feed.searchNotice == null ? null : feed.refresh,
    );
  }

  Widget _buildResults(BuildContext context) {
    final books = feed.items;
    if (books.isEmpty) {
      return _SearchKeyboardClearance(child: _buildEmptyResults(context));
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 &&
            !feed.loading &&
            feed.hasMore &&
            feed.error == null &&
            notification.metrics.extentAfter <
                400 +
                    _SearchKeyboardClearance.heightOf(
                      notification.context ?? context,
                    )) {
          WidgetsBinding.instance.addPostFrameCallback((_) => feed.loadMore());
        }
        return false;
      },
      child: FeedRefresh(
        feed: feed,
        child: BookCollectionView.builder(
          key: PageStorageKey(
            'inline-search-results-${feed.searchField.name}-${feed.query}',
          ),
          leadingCount: 1,
          trailingCount: 2,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            22,
            MediaQuery.paddingOf(context).top +
                FrostedHeader.toolbarHeight +
                20,
            22,
            MediaQuery.viewPaddingOf(context).bottom + 24,
          ),
          itemCount: books.length + 3,
          itemBuilder: (context, index) {
            if (index == 0) {
              return LoadedContentItem(
                index: 0,
                placeholder: const LoadingSkeleton(
                  layout: SkeletonLayout.actions,
                ),
                child: Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (feed.query.isEmpty && onRecall != null)
                        RecentSearches(state: state, onRecall: onRecall!),
                      Row(
                        children: [
                          Expanded(
                            child: AppText(
                              feed.query.isEmpty
                                  ? emptyQueryTitle
                                  : feed.hasBlockedTags || feed.totalItems == null
                                  ? '已显示 ${books.length} 个结果'
                                  : '找到 ${feed.totalItems ?? books.length} 个结果',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 18,
                              ),
                            ),
                          ),
                          if (allowBlockedTags)
                            BlockedTagsButton(
                              key: const ValueKey('search-blocked-tags-manage'),
                              state: state,
                              feed: feed,
                              compact: true,
                            ),
                        ],
                      ),
                      if (feed.searchNotice case final notice?) ...[
                        const SizedBox(height: 8),
                        AppText(
                          notice,
                          key: const ValueKey('search-partial-notice'),
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.6,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: GlassTextButton(
                            onPressed: feed.loading ? null : feed.refresh,
                            child: const AppText('重试搜索'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }
            if (index == books.length + 1) {
              return FeedFooter(feed: feed, horizontalPadding: 0);
            }
            if (index == books.length + 2) {
              return const _SearchKeyboardClearance();
            }
            final book = books[index - 1];
            return LoadedContentItem(
              key: ValueKey(book.id),
              index: index,
              placeholder: const BookRowSkeleton(),
              child: NovelRow(
                novel: book,
                sourceLabel: showSources
                    ? bookshelfSource(
                        book.id,
                        repository is OfflineNovelRepository
                            ? repository as OfflineNovelRepository
                            : null,
                      )
                    : null,
                coverHeroTag: CoverHeroTag(context, book.id),
                onTap: () {
                  onOpenBook();
                  openDetail(
                    context,
                    book,
                    state,
                    repository,
                    coverHeroTag: CoverHeroTag(context, book.id),
                    fromCache: fromCache,
                    entry: entry,
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SearchKeyboardClearance extends StatelessWidget {
  const _SearchKeyboardClearance({this.child});
  final Widget? child;

  static double heightOf(BuildContext context) => math.max(
    0,
    MediaQuery.viewInsetsOf(context).bottom -
        MediaQuery.viewPaddingOf(context).bottom,
  );

  @override
  Widget build(BuildContext context) {
    final height = heightOf(context);
    return child == null
        ? SizedBox(height: height)
        : Padding(
            padding: EdgeInsets.only(bottom: height),
            child: child,
          );
  }
}

class _SearchGroupFooter extends StatelessWidget {
  const _SearchGroupFooter({
    required this.feed,
    required this.reduceMotion,
    this.onManageBlockedTags,
  });
  final NovelFeedController feed;
  final bool reduceMotion;
  final VoidCallback? onManageBlockedTags;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (feed.loading && !feed.refreshing) ...[
          if (feed.tagProgressLabel case final progress?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppText(
                progress,
                key: const ValueKey('tag-search-progress'),
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          BookCollectionSkeleton(
            rows: 1,
            label: '正在搜索${feed.searchField.label}',
          ),
        ] else if (feed.error != null) ...[
          AppText(
            feed.refreshFailed
                ? '刷新失败，已保留原结果'
                : feed.hasLoaded
                ? '加载下一页失败'
                : '${feed.searchField.label}搜索未完成',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 6),
          AppText(
            feed.failureMessage,
            style: TextStyle(
              fontSize: 13,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          GlassTextButton(onPressed: feed.retry, child: const AppText('重试')),
        ] else if (feed.searchNotice case final notice?) ...[
          AppText(
            notice,
            style: TextStyle(
              fontSize: 13,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          GlassTextButton(onPressed: feed.refresh, child: const AppText('重试')),
        ] else if (feed.items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  feed.blockedItemCount > 0
                      ? '当前页结果已被标签屏蔽'
                      : '没有匹配的${feed.searchField.label}',
                  key: ValueKey('search-group-empty-${feed.searchField.name}'),
                  style: TextStyle(
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (feed.blockedItemCount > 0) ...[
                  if (onManageBlockedTags != null)
                    GlassTextButton(
                      onPressed: onManageBlockedTags,
                      child: const AppText('管理屏蔽标签'),
                    ),
                  if (feed.hasMore)
                    GlassTextButton(
                      onPressed: feed.loadMore,
                      child: AppText('更多${feed.searchField.label}结果'),
                    ),
                ],
              ],
            ),
          )
        else if (feed.hasMore)
          GlassTextButton(
            onPressed: feed.loadMore,
            child: AppText('更多${feed.searchField.label}结果'),
          ),
      ],
    ),
  );
}

class DetailLoaderPage extends StatefulWidget {
  const DetailLoaderPage({
    super.key,
    required this.novel,
    required this.state,
    required this.repository,
    this.coverHeroTag,
  });
  final Novel novel;
  final LibraryState state;
  final NovelRepository repository;
  final Object? coverHeroTag;

  @override
  State<DetailLoaderPage> createState() => _DetailLoaderPageState();
}

class _DetailLoaderPageState extends State<DetailLoaderPage> {
  late Future<Novel> _loaded = _load();
  Novel? _cached;
  late final Novel? _shelf = !isLocalBook(widget.novel.id) && widget.state.contains(widget.novel.id)
      ? widget.state.cachedNovel(widget.novel.id)
      : null;

  Novel? get _warm => _shelf?.chapters.isNotEmpty == true &&
      !(widget.repository is OfflineNovelRepository && (widget.repository as OfflineNovelRepository).offline)
      ? _shelf : null;

  @override
  void initState() {
    super.initState();
    if (widget.repository case final OfflineNovelRepository offline) {
      final saved = offline.cache.book(widget.novel.id)?.novel;
      if (saved != null && saved.chapters.isNotEmpty) _cached = saved;
    }
    unawaited(_seedFromCache());
  }

  Future<void> _seedFromCache() async {
    if (widget.repository case final OfflineNovelRepository offline) {
      try {
        final cached = await offline.cachedBook(widget.novel.id);
        if (mounted && cached != null && cached.chapters.isNotEmpty) {
          setState(() => _cached = cached);
        }
      } catch (_) {
        // Online loading remains available when a local snapshot is damaged.
      }
    }
  }

  Future<Novel> _load() async {
    if(_needsCloudBook(widget.repository,widget.state,widget.novel.id)){
      return widget.state.cachedNovel(widget.novel.id)??widget.novel;
    }
    final detail = await widget.repository.detail(widget.novel);
    final chapters = await widget.repository.chapters(widget.novel.id);
    final loaded = detail.withChapters(chapters);
    await widget.state.rememberNovel(loaded);
    return loaded;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Novel>(
    future: _loaded,
    // Keep the destination cover's element and layout alive from the first
    // route frame through loading, errors and completion of its Hero flight.
    builder: (context, snapshot) => DetailPage(
      novel: snapshot.data ?? _warm ?? _cached ?? _shelf ?? widget.novel,
      transitionNovel: widget.novel,
      coverHeroTag: widget.coverHeroTag,
      state: widget.state,
      repository: widget.repository,
      isLoading:
          !snapshot.hasData &&
          _warm == null && _cached == null &&
          snapshot.connectionState != ConnectionState.done,
      loadError: _warm == null && _cached == null ? snapshot.error : null,
      fromCache:
          (_warm == null && _cached != null && !snapshot.hasData) ||
          (widget.repository is OfflineNovelRepository &&
              (widget.repository as OfflineNovelRepository).isDirectoryOffline(
                widget.novel.id,
              )),
      onRetry: () => setState(() {
        _loaded = _load();
      }),
    ),
  );
}

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.novel,
    required this.state,
    required this.repository,
    this.coverHeroTag,
    this.transitionNovel,
    this.isLoading = false,
    this.loadError,
    this.onRetry,
    this.fromCache = false,
    this.onRead,
    this.onReadTarget,
    this.onReadFromBeginning,
  });
  final Novel novel;
  final LibraryState state;
  final NovelRepository repository;
  final Object? coverHeroTag;
  final Novel? transitionNovel;
  final bool isLoading;
  final Object? loadError;
  final VoidCallback? onRetry;
  final bool fromCache;
  final ValueChanged<int>? onRead;
  final ValueChanged<BookReadingTarget>? onReadTarget;
  final VoidCallback? onReadFromBeginning;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with TickerProviderStateMixin {
  final _directoryReflow = LibraryReflowController();
  late final AnimationController _catalogueOrder = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: NovelMotion.reveal,
  );
  late final AnimationController _contentIntro = AnimationController(
    vsync: this,
    duration: NovelMotion.reveal,
  );
  Animation<double>? _routeAnimation;
  bool _introStarted = false;
  Timer? _readiumPreparation;
  int? _preparedReadiumBook;
  bool _contentStarted = false;
  bool _cacheSkeletonShown = false;
  bool _readerOpening = false;
  bool _shelfChanging = false;
  bool _cacheOpen = false;
  final _autoNovelActionsKey = GlobalKey<AutoNovelDownloadsState>();
  bool _catalogueOrderSaving = false;
  bool _summaryExpanded = false;
  late bool _catalogueReversed = state
      .readerPreferencesFor(novel.id)
      .catalogueReversed;
  int? _resumeChapter;
  int? _resumeDirectory;
  final Set<String> _expandedVolumes = {};
  final Set<String> _directoryVolumeKeys = {};
  int? _directoryBook;

  List<NovelDirectoryRow> _directory() {
    // Provisional cached chapters can predate volume metadata. Wait for the
    // displayed directory before choosing its initially expanded volume.
    if (isLoading || loadError != null) return const [];
    final layout = novel.directoryLayout;
    final volumes = layout.volumes;
    if (_directoryBook != novel.id) {
      _expandedVolumes.clear();
      _directoryVolumeKeys.clear();
    }
    final current = novel.directoryIndexFor(
      _resumeChapter ?? 0,
      paragraph: state.positionFor(novel.id)?.paragraphIndex ?? 0,
      offset: state.positionFor(novel.id)?.textOffset ?? 0,
    );
    for (final volume in volumes) {
      if (volume.contains(current) &&
          !_directoryVolumeKeys.contains(volume.key)) {
        _expandedVolumes.add(volume.key);
      }
    }
    _directoryVolumeKeys
      ..clear()
      ..addAll(volumes.map((volume) => volume.key));
    _expandedVolumes.retainAll(_directoryVolumeKeys);
    if (volumes.isNotEmpty) _directoryBook = novel.id;
    return layout.rows(
      expanded: _expandedVolumes,
      reversed: _catalogueReversed,
    ).toList();
  }

  Novel get novel =>
      isLocalBook(widget.novel.id) && repository is OfflineNovelRepository
      ? (repository as OfflineNovelRepository).local?.book(widget.novel.id) ??
            widget.novel
      : widget.novel;
  LibraryState get state => widget.state;
  NovelRepository get repository => widget.repository;
  Object? get coverHeroTag => widget.coverHeroTag;
  Novel? get transitionNovel => widget.transitionNovel;
  bool get _titleUpdated =>
      transitionNovel != null && transitionNovel!.title != novel.title;
  bool get _authorUpdated =>
      transitionNovel != null && transitionNovel!.author != novel.author;
  bool get isLoading => widget.isLoading;
  Object? get loadError => widget.loadError;
  VoidCallback? get onRetry => widget.onRetry;
  bool get _reduceMotion =>
      state.reduceMotion || MediaQuery.disableAnimationsOf(context);
  bool get _canCacheChapters =>
      repository is OfflineNovelRepository && novel.chapters.isNotEmpty;
  ({AutoNovelRepository source, LocalBookStore books})? get _autoNovelBook =>
      switch (repository) {
        OfflineNovelRepository(
          remote: final AutoNovelRepository source,
          local: final local?,
        ) when source.owns(novel.id) => (source: source, books: local),
        _ => null,
      };
  ({NovalPieRepository source, NovalPieSession session, LocalBookStore books})?
  get _novalPieBook => switch (repository) {
    OfflineNovelRepository(
      remote: AutoNovelRepository(
        novalPie: final source?,
        novalPieSession: final session?,
      ),
      local: final books?,
    )
        when source.owns(novel.id) =>
      (source: source, session: session, books: books),
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    state.readerSettingsChanges.addListener(_catalogueSettingsChanged);
    _catalogueOrder.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          _directoryReflow.active &&
          mounted) {
        setState(_directoryReflow.finish);
      }
    });
  }

  void _changeDirectory(VoidCallback change) {
    if (!_reduceMotion) _directoryReflow.begin(_catalogueOrder);
    setState(change);
    if (!_reduceMotion) _catalogueOrder.forward(from: 0);
  }

  Widget _directoryMotion(Widget child) => LibraryReflowScope(
    controller: _directoryReflow,
    enabled: !_reduceMotion,
    generation: _directoryReflow.generation,
    active: _directoryReflow.active,
    child: LibraryReflowClip(controller: _directoryReflow, child: child),
  );

  void _catalogueSettingsChanged() {
    final reversed = state.readerPreferencesFor(novel.id).catalogueReversed;
    if (mounted && reversed != _catalogueReversed) {
      _changeDirectory(() => _catalogueReversed = reversed);
    }
  }

  Future<void> _toggleCatalogueOrder() async {
    if (_catalogueOrderSaving) return;
    setState(() => _catalogueOrderSaving = true);
    try {
      // Order is shared interaction behaviour, not this book's typography.
      await state.setReaderPreferences(
        state.readerPreferences.copyWith(
          catalogueReversed: !_catalogueReversed,
        ),
      );
    } catch (_) {
      if (mounted) showNovelFeedback(context, '目录顺序保存失败，请重试');
    } finally {
      if (mounted) setState(() => _catalogueOrderSaving = false);
    }
  }

  Widget _directoryHeading(BuildContext context) => Row(
    children: [
      Expanded(
        child: ArchiveSection(
          title: '目录',
          code: '02 / CONTENTS',
          subtitle: _directoryCountLabel,
        ),
      ),
      CatalogueOrderButton(
        key: const ValueKey('detail-catalogue-order'),
        reversed: _catalogueReversed,
        onPressed:
            isLoading ||
                loadError != null ||
                novel.directory.length < 2 ||
                _catalogueOrderSaving
            ? null
            : _toggleCatalogueOrder,
      ),
    ],
  );

  void _viewCover() {
    AppHaptics.play(context, HapticCue.action);
    openNovelCoverImage(context, novel, reduceMotion: state.reduceMotion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (_routeAnimation != animation) {
      _routeAnimation?.removeStatusListener(_routeChanged);
      _routeAnimation = animation;
      animation?.addStatusListener(_routeChanged);
    }
    _prepareReadium();
    if (_reduceMotion) {
      _intro.stop();
      _contentIntro.stop();
      _intro.value = 1;
      _contentIntro.value = 1;
      _introStarted = true;
      _contentStarted = !isLoading;
    } else if (animation == null ||
        animation.status == AnimationStatus.completed) {
      // A newly installed route's proxy can briefly report completed before
      // Navigator attaches the push animation at the end of its first frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startIntro();
      });
    }
  }

  void _routeChanged(AnimationStatus status) {
    if (mounted && status == AnimationStatus.completed) _startIntro();
  }

  void _startIntro() {
    if (_routeAnimation != null &&
        _routeAnimation!.status != AnimationStatus.completed) {
      return;
    }
    if (!_introStarted) {
      _introStarted = true;
      if (isLoading) setState(() => _cacheSkeletonShown = true);
      _intro.forward();
    }
    if (!isLoading && !_contentStarted) {
      _contentStarted = true;
      _contentIntro.forward();
    }
    _prepareReadium();
  }

  void _prepareReadium() {
    if (isLoading || loadError != null || _preparedReadiumBook == novel.id) return;
    final source = repository;
    if (source is! OfflineNovelRepository) return;
    final books = source.local;
    final id = novel.id;
    if (books == null || !books.isReadiumEpub(id)) return;
    _readiumPreparation?.cancel();
    _readiumPreparation = Timer(const Duration(milliseconds: 60), () {
      if (!mounted || novel.id != id || ModalRoute.of(context)?.isCurrent != true) return;
      _preparedReadiumBook = id;
      unawaited(ReadiumReaderBridge.preparePublication(books, id));
    });
  }

  @override
  void didUpdateWidget(DetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.novel.id != widget.novel.id) _summaryExpanded = false;
    if (oldWidget.state != widget.state) {
      oldWidget.state.readerSettingsChanges.removeListener(
        _catalogueSettingsChanged,
      );
      state.readerSettingsChanges.addListener(_catalogueSettingsChanged);
    }
    _catalogueReversed = state.readerPreferencesFor(novel.id).catalogueReversed;
    if (isLoading && !oldWidget.isLoading) {
      _contentStarted = false;
      _contentIntro.value = 0;
    } else if (!isLoading && oldWidget.isLoading) {
      if (_reduceMotion) {
        _contentIntro.value = 1;
        _contentStarted = true;
      } else if (_introStarted) {
        _startIntro();
      }
    }
    if (oldWidget.novel.id != widget.novel.id || oldWidget.isLoading != isLoading) {
      _prepareReadium();
    }
  }

  @override
  void dispose() {
    state.readerSettingsChanges.removeListener(_catalogueSettingsChanged);
    _readiumPreparation?.cancel();
    _routeAnimation?.removeStatusListener(_routeChanged);
    _intro.dispose();
    _contentIntro.dispose();
    _directoryReflow.dispose();
    _catalogueOrder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _resumeChapter = _recordedChapter;
    _resumeDirectory = _resumeChapter == null
        ? null
        : novel.directoryIndexFor(
            _resumeChapter!,
            paragraph: state.positionFor(novel.id)?.paragraphIndex ?? 0,
            offset: state.positionFor(novel.id)?.textOffset ?? 0,
          );
    final directory = _directory();
    final safe = MediaQuery.viewPaddingOf(context);
    final edge = MediaQuery.sizeOf(context).width >= 700 ? 40.0 : 24.0;
    return Scaffold(
      body: Atmosphere(
        child: GlassHeaderLayout(
          header: _header(context),
          body: Stack(
            children: [
              Positioned.fill(
                child: _directoryMotion(
                  CustomScrollView(
                    key: PageStorageKey('detail-scroll-${novel.id}'),
                    clipBehavior: _directoryReflow.active
                        ? Clip.none
                        : Clip.hardEdge,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          edge + safe.left,
                          safe.top + FrostedHeader.toolbarHeight + 24,
                          edge + safe.right,
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: RepaintBoundary(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _identity(context),
                                if (isLoading) ...[
                                  if (!isLocalBook(novel.id)) ...[
                                    const SizedBox(height: 20),
                                    if (state.contains(novel.id) && novel.tags.isNotEmpty)
                                      _sourceReveal(_tags(context), tags: true)
                                    else
                                      const SizedBox(height: 27, width: double.infinity, child: LoadingSkeleton(layout: SkeletonLayout.detailTags)),
                                    const SizedBox(height: 28),
                                    if (state.contains(novel.id) && novel.summary.trim().isNotEmpty)
                                      RevealFromTop(animation: _intro, start: .27, end: .76, placeholder: const LoadingSkeleton(layout: SkeletonLayout.detail), child: _synopsis(context))
                                    else
                                      const SizedBox(height: 124, width: double.infinity, child: LoadingSkeleton(layout: SkeletonLayout.detail)),
                                    const SizedBox(height: 24),
                                    _pendingSourceActions(),
                                    const SizedBox(height: 30),
                                    const SizedBox(height: 80, width: double.infinity, child: LoadingSkeleton(layout: SkeletonLayout.actions)),
                                  ] else ...[
                                    const SizedBox(height: 28),
                                    const DetailSkeleton(),
                                  ],
                                ] else if (loadError != null) ...[
                                  const SizedBox(height: 28),
                                  _detailFailure(context),
                                ] else ...[
                                  if (novel.tags.isNotEmpty) ...[
                                    const SizedBox(height: 20),
                                    _sourceReveal(_tags(context), tags: true),
                                  ],
                                  if (_resumeChapter != null) ...[
                                    const SizedBox(height: 24),
                                    _resumeInformation(context),
                                  ],
                                  RevealFromTop(
                                    key: const ValueKey(
                                      'detail-summary-reveal',
                                    ),
                                    animation: _savedSummary ? _intro : _contentIntro,
                                    start: .27,
                                    end: .76,
                                    placeholder: const LoadingSkeleton(
                                      layout: SkeletonLayout.detail,
                                    ),
                                    child:
                                        !isLocalBook(novel.id) &&
                                            novel.summary.trim().isNotEmpty
                                        ? Padding(
                                            padding: const EdgeInsets.only(
                                              top: 28,
                                            ),
                                            child: _synopsis(context),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                  if (_missing || (state.cloudRecord(novel.id)?['favorite']!=null && _onlineCommunity?.hasFavorite !=true && !isLocalBook(novel.id)))
                                    Padding(padding:const EdgeInsets.only(top:20),child:AppText(isLocalBook(novel.id)
                                      ? '本机暂无原书。可向已配对的设备请求续读，或在本机导入相同文件。'
                                      : [if(_missing)'待安装 · ${state.cloudRecord(novel.id)?['ref']?['name']}',if(state.cloudRecord(novel.id)?['favorite']!=null)state.cloudRecord(novel.id)?['favorite']==''?'上次同步时官网未收藏':'上次同步时官网已收藏'].join(' · '))),
                                  if (_missing && isLocalBook(novel.id))
                                    _editionAction(),
                                  if (_autoNovelBook case final online?)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 24),
                                      child: _sourceReveal(AutoNovelDownloads(
                                        key: _autoNovelActionsKey,
                                        novel: novel,
                                        source: online.source,
                                        books: online.books,
                                        downloadInHeader: !_canCacheChapters,
                                        reduceMotion: _reduceMotion,
                                        onReviews: () => _openBookReviews(
                                          online.source.community(novel.id)!.reviews(),
                                        ),
                                        onRead: (book) => unawaited(
                                          pushNovelPage<void>(
                                            context,
                                            ReaderLoaderPage(
                                              novel: book,
                                              state: state,
                                              repository: repository,
                                            ),
                                            reduceMotion: _reduceMotion,
                                            slot: ('reader-entry', book.id),
                                          ),
                                        ),
                                      )),
                                    ),
                                  if (SourceExtensions.owns(novel.id))
                                    if (repository case OfflineNovelRepository(
                                        remote: AutoNovelRepository(extensions: final extensions),
                                        local: final local?,
                                      ))
                                    if (extensions.sourceForBook(novel.id) case final source?)
                                      _sourceReveal(SourceDetailActions(
                                        source: source, book: novel, local: local, onReviews:_openBookReviews,
                                        reduceMotion: _reduceMotion,
                                      )),
                                  if (_novalPieBook case final online?)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 24),
                                      child: _sourceReveal(SourceActionBar(
                                        key:ValueKey(novel.id),
                                        community:_onlineCommunity,
                                        website:online.source.sitePage(novel.id),
                                        showDownload:true,
                                        onDownload:online.source.canExport(novel.id)?_openNovalPieDownload:null,
                                        onReviews:()=>_openBookReviews(_onlineCommunity!.reviews()),
                                        reduceMotion:_reduceMotion,
                                      )),
                                    ),
                                  if (!isLocalBook(novel.id) &&
                                      !SourceExtensions.owns(novel.id) &&
                                      !AutoNovelRepository.isBookId(novel.id) &&
                                      !NovalPieRepository.isBookId(novel.id) &&
                                      WenkuFeaturesScope.maybeOf(context) !=
                                          null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 24),
                                      child: RevealFromTop(
                                        animation: _contentIntro,
                                        start: .34,
                                        placeholder: const LoadingSkeleton(
                                          layout: SkeletonLayout.actions,
                                        ),
                                        child: BookCommunityActions(
                                          novel: novel,
                                          state: state,
                                          repository: repository,
                                        ),
                                      ),
                                    ),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 30),
                                    child: RevealFromTop(
                                      key: const ValueKey(
                                        'detail-directory-reveal',
                                      ),
                                      animation: _contentIntro,
                                      start: .43,
                                      placeholder: const LoadingSkeleton(
                                        layout: SkeletonLayout.actions,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          _directoryHeading(context),
                                          if (novel.chapters.isEmpty && !_missing) ...[
                                            const SizedBox(height: 14),
                                            const AppText('暂无章节'),
                                          ],
                                          const SizedBox(height: 8),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (!isLoading && loadError == null)
                        SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: edge)
                              .copyWith(
                                left: edge + safe.left,
                                right: edge + safe.right,
                              ),
                          sliver: SliverList.builder(
                            itemCount: directory.length,
                            itemBuilder: (context, index) => RevealFromTop(
                              key: ValueKey('detail-chapter-$index'),
                              animation: _contentIntro,
                              start: .48 + index.clamp(0, 8) * .025,
                              placeholder: const LoadingSkeleton(
                                layout: SkeletonLayout.inline,
                              ),
                              end: .78 + index.clamp(0, 8) * .025,
                              child: LibraryReflowPart(
                                id: directory[index].volume != null
                                    ? ('volume', directory[index].volume!.key)
                                    : ('chapter', directory[index].chapter!),
                                child: directory[index].volume != null
                                    ? _volumeRow(
                                        context,
                                        directory[index].volume!,
                                        chapter: directory[index].chapter,
                                      )
                                    : _chapterRow(
                                        context,
                                        directory[index].chapter!,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: _footerGeometry(context).extent + 20,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: DockUnderlay(
                  contentHeight: _footerGeometry(context).height,
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    DockLayout.actionSideInset + safe.left,
                    0,
                    DockLayout.actionSideInset + safe.right,
                    DockLayout.bottomPaddingOf(context, viewPadding: true),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: DockLayout.actionMaxWidth,
                    ),
                    child: RevealFromTop(
                      key: const ValueKey('detail-footer-reveal'),
                      animation: _intro,
                      start: .52,
                      child: ArchiveMotionScope(
                        animation: _contentIntro,
                        enabled: !_reduceMotion && loadError == null,
                        child: AnimatedBuilder(
                          animation: state,
                          builder: (context, _) => _footerActions(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _identity(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final wide = constraints.maxWidth >= 650;
      final coverWidth = wide ? 150.0 : 118.0;
      final cover = Semantics(
        button: novel.coverUrl != null,
        label: '查看小说封面',
        child: GestureDetector(
          key: const ValueKey('detail-view-cover'),
          onTap: novel.coverUrl == null ? null : _viewCover,
          child: NovelCover(
            transitionNovel ?? novel,
            width: coverWidth,
            height: coverWidth * 1.4,
            heroTag: coverHeroTag,
            isDetailCover: true,
          ),
        ),
      );
      final metadata = _identityText(context, wide: wide);
      if (scale >= 1.45 && !wide) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [cover, const SizedBox(height: 22), metadata],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          cover,
          SizedBox(width: wide ? 28 : 20),
          Expanded(child: metadata),
        ],
      );
    },
  );

  Widget _identityText(BuildContext context, {required bool wide}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      RevealFromTop(
        key: const ValueKey('detail-title-reveal'),
        axis: ArchiveRevealAxis.horizontal,
        animation: _titleUpdated ? _contentIntro : _intro,
        end: .46,
        placeholder: _titleUpdated
            ? const LoadingSkeleton(layout: SkeletonLayout.inline)
            : null,
        child: AppText(
          novel.title,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: wide ? 28 : 24,
            height: 1.25,
            letterSpacing: -.5,
          ),
        ),
      ),
      const SizedBox(height: 8),
      RevealFromTop(
        key: const ValueKey('detail-author-reveal'),
        axis: ArchiveRevealAxis.horizontal,
        animation: _authorUpdated ? _contentIntro : _intro,
        start: .09,
        end: .56,
        placeholder: _authorUpdated && !isLoading
            ? const LoadingSkeleton(layout: SkeletonLayout.inline)
            : null,
        child: isLoading && novel.author.trim().isEmpty
            ? const InlineSkeleton(
                key: ValueKey('detail-author-skeleton'),
                height: 20,
                label: '正在加载作者信息',
              )
            : novel.author.trim().isEmpty
            ? const SizedBox.shrink()
            : Semantics(
                button: true,
                label: '查看${novel.author}的作品',
                child: JellyTapSurface(
                  key: const ValueKey('detail-author-works'),
                  onTap: () => pushNovelPage<void>(
                    context,
                    AuthorWorksPage(
                      author: novel.author,
                      repository: repository,
                      state: state,
                      localOnly: isLocalBook(novel.id),
                    ),
                    reduceMotion: _reduceMotion,
                    explorationKey: (
                      'author',
                      novel.author.trim(),
                      isLocalBook(novel.id),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: AppText(
                            novel.author,
                            style: const TextStyle(
                              fontSize: 15,
                              height: 1.4,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        const ArchiveIcon(
                          CupertinoIcons.chevron_right,
                          size: 12,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
      const SizedBox(height: 13),
      RevealFromTop(
        key: const ValueKey('detail-meta-reveal'),
        axis: ArchiveRevealAxis.horizontal,
        animation: isLoading ? _intro : _contentIntro,
        start: .18,
        end: .64,
        placeholder: !isLoading
            ? const LoadingSkeleton(layout: SkeletonLayout.actions)
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isLoading)
              const InlineSkeleton(
                key: ValueKey('detail-meta-skeleton'),
                label: '正在加载章节信息',
              )
            else
              _cacheReactive(
                () => AppText(
                  loadError != null
                      ? '目录暂未载入'
                      : '${novel.isComplete ? '已完结' : '连载中'} · ${bookshelfSource(novel.id, repository is OfflineNovelRepository ? repository as OfflineNovelRepository : null)}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13,
                    height: 1.55,
                  ),
                ),
              ),
            if (!isLoading && loadError == null && _updateLabel != null) ...[
              const SizedBox(height: 4),
              AppText(
                _updateLabel!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            ArchiveCode(ArchiveDesign.fileCode(novel.id), inverse: true),
          ],
        ),
      ),
      if (repository case final OfflineNovelRepository offline) ...[
        const SizedBox(height: 8),
        if (isLoading && _cacheSkeletonShown)
          const InlineSkeleton(
            key: ValueKey('detail-cache-skeleton'),
            label: '正在加载缓存信息',
          )
        else if (isLoading)
          const SizedBox(height: 18)
        else if (loadError == null && !isLocalBook(novel.id))
          RevealFromTop(
            key: const ValueKey('detail-cache-reveal'),
            axis: ArchiveRevealAxis.horizontal,
            animation: _cacheSkeletonShown ? _contentIntro : _intro,
            start: .24,
            end: .72,
            placeholder: _cacheSkeletonShown
                ? const LoadingSkeleton(layout: SkeletonLayout.inline)
                : null,
            child: OfflineBookStatus(
              repository: offline,
              novel: novel,
              localDirectory: widget.fromCache,
              reduceMotion: state.reduceMotion,
            ),
          ),
      ],
    ],
  );

  String? get _updateLabel {
    final updated = novel.lastUpdate?.trim();
    if (updated != null && updated.isNotEmpty) return '更新于 $updated';
    if (repository case final OfflineNovelRepository offline) {
      if (isLocalBook(novel.id)) {
        final at = offline.local?.importedAt(novel.id) ?? 0;
        if (at > 0) {
          final date = DateTime.fromMillisecondsSinceEpoch(at);
          return '导入于 ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        }
      }
    }
    return null;
  }

  Widget _pendingSourceActions() {
    final api = state.contains(novel.id) ? _onlineCommunity : null;
    final saved = api?.hasFavorite == true ? api?.snapshot?.value : null;
    return SizedBox(
      height: 42,
      child: Row(children: [
        if (saved != null) ...[
          BookSourceAction(
            icon: saved.isEmpty ? CupertinoIcons.bookmark : CupertinoIcons.bookmark_fill,
            label: saved.isEmpty ? '官网收藏' : api!.grouped ? '管理官网收藏' : '取消官网收藏',
            onPressed: null,
          ),
          const SizedBox(width: 10),
        ],
        const Expanded(child: SizedBox.expand(
          child: LoadingSkeleton(layout: SkeletonLayout.detailActions),
        )),
      ]),
    );
  }

  late final bool _savedSummary = state.contains(novel.id) && novel.summary.trim().isNotEmpty;
  late final bool _savedTags = state.contains(novel.id) && novel.tags.isNotEmpty;
  Widget _sourceReveal(Widget child, {bool tags = false}) => RevealFromTop(
    animation: tags && _savedTags ? _intro : _contentIntro,
    start: tags ? .16 : .34,
    end: tags ? .62 : .86,
    placeholder: LoadingSkeleton(layout: tags ? SkeletonLayout.detailTags : SkeletonLayout.detailActions),
    child: child,
  );

  Widget _tags(BuildContext context) => Wrap(
    key: const ValueKey('detail-book-tags'),
    spacing: 7,
    runSpacing: 7,
    children: [
      for (final tag in novel.tags)
        JellyTapSurface(
          key: ValueKey('detail-tag-$tag'),
          onTap: () => pushNovelPage<void>(
            context,
            TagWorksPage(tag: tag, repository: repository, state: state),
            reduceMotion: state.reduceMotion,
            explorationKey: ('tag', tag),
          ),
          child: Semantics(
            button: true,
            label: '查看标签 $tag 的书籍',
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(
                    context,
                  ).colorScheme.outlineVariant.withValues(alpha: .7),
                  width: .7,
                ),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: AppText(
                  tag,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.25,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _resumeInformation(BuildContext context) {
    final index = _resumeChapter!;
    final saved = state.positionFor(novel.id);
    final title = novel.readingTitleFor(
      index,
      paragraph: saved?.paragraphIndex ?? 0,
      offset: saved?.textOffset ?? 0,
    );
    final volume = novel.chapters[index].volumeTitle;
    final ink = Theme.of(context).colorScheme.onSurface;
    return ArchiveRegistration(
      child: Container(
        key: const ValueKey('detail-resume-information'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: Border.all(
            color: Theme.of(
              context,
            ).colorScheme.outlineVariant.withValues(alpha: .65),
            width: .7,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppText(
              '读到 ${volume.isEmpty ? '' : '$volume · '}$title',
              style: const TextStyle(
                fontSize: 14,
                height: 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (saved != null) ...[
              const SizedBox(height: 11),
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: saved.fraction.clamp(0.0, 1.0),
                      minHeight: 3,
                      color: ink,
                      backgroundColor: ink.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  AppText(
                    '本章 ${(saved.fraction * 100).floor()}%',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _synopsis(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const style = TextStyle(fontSize: 15, height: 1.8);
      final text = appText(context, novel.summary);
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        maxLines: 3,
        ellipsis: '…',
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final expandable = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ArchiveSection(title: '简介', code: '01 / SYNOPSIS'),
          const SizedBox(height: 14),
          AnimatedSize(
            duration: _reduceMotion ? Duration.zero : NovelMotion.enter,
            reverseDuration: _reduceMotion ? Duration.zero : NovelMotion.exit,
            alignment: Alignment.topLeft,
            curve: NovelMotion.ease,
            child: AppText(
              novel.summary,
              key: const ValueKey('detail-synopsis-text'),
              maxLines: _summaryExpanded ? null : 3,
              overflow: _summaryExpanded
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (expandable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: JellyTapSurface(
                key: const ValueKey('detail-synopsis-toggle'),
                onTap: () =>
                    setState(() => _summaryExpanded = !_summaryExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppText(
                        _summaryExpanded ? '收起' : '展开全部',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 7),
                      AnimatedRotation(
                        turns: _summaryExpanded ? .5 : 0,
                        duration: _reduceMotion
                            ? Duration.zero
                            : NovelMotion.enter,
                        curve: NovelMotion.ease,
                        child: const ArchiveIcon(
                          CupertinoIcons.chevron_down,
                          size: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _detailFailure(BuildContext context) => Column(
    children: [
      const Center(child: AppText('书籍详情加载失败')),
      if (loadError case final FormatException error)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: AppText(error.message, textAlign: TextAlign.center),
        ),
      Center(
        child: GlassTextButton(onPressed: onRetry, child: const AppText('重试')),
      ),
    ],
  );

  int? get _recordedChapter {
    if (novel.chapters.isEmpty || !state.hasRead(novel.id)) return null;
    final saved = state.positionFor(novel.id);
    if (saved != null) return state.chapterForPosition(novel, saved);
    final chapter = state.chapterFor(novel.id);
    return chapter >= 0 && chapter < novel.chapters.length ? chapter : null;
  }

  bool get _missing=>_needsCloudBook(repository,state,novel.id);
  Widget _editionAction() {
    final source = repository;
    final record = state.cloudRecord(novel.id);
    if (source is! OfflineNovelRepository || source.local == null || record == null) {
      return const SizedBox.shrink();
    }
    final match = GithubReadingSync.suggestEdition(
      novel, record, source.local!.originals,
    );
    if (match == null) return const SizedBox.shrink();
    final chapter = match.book.chapters[match.chapter];
    return GlassTextButton(
      child: const AppText('用本机其他版本续读'),
      onPressed: () async {
        final accepted = await confirmNovelAction(
          context,
          title: '打开本机的另一版本？',
          message: '将从《${match.book.title}》的「${chapter.title}」章首打开，更新该版本的阅读进度。原书进度和批注保留。',
          confirmLabel: '打开',
          reduceMotion: _reduceMotion,
        );
        if (!accepted || !mounted) return;
        await pushNovelPage<void>(
          context,
          ReaderPage(
            novel: match.book, state: state, repository: source,
            initialChapter: match.chapter,
            initialPosition: ReadingPosition.fromJson({
              'chapter': match.chapter, 'chapterId': chapter.id,
            }),
          ),
          reduceMotion: _reduceMotion,
        );
      },
    );
  }

  bool _fetchingCloudBook=false;
  Future<void> _obtainBook()async{
    if(_fetchingCloudBook)return;
    setState(()=>_fetchingCloudBook=true);
    try{
      final data=state.cloudRecord(novel.id)!;
      if(isLocalBook(novel.id)){
        if (data['digest'] is! String) {
          throw const FormatException('这条历史记录没有原书指纹，请在本机导入相同文件');
        }
        final sync=LanSyncScope.maybeOf(context);
        if(sync==null)throw const FormatException('请在另一台设备发送或手动导入相同文件');
        final requested = await showJellySheet<bool>(
          context: context,
          reduceMotion: _reduceMotion,
          builder: (_) => LanSendBookSheet.request(
            sync: sync,
            book: novel,
            digest: data['digest'],
            reduceMotion: _reduceMotion,
          ),
        );
        if (mounted && requested == true) {
          showNovelFeedback(context, '请求已发送，请在另一台设备确认并保持应用在前台');
        }
        return;
      }
      final source=(repository as OfflineNovelRepository).remote as AutoNovelRepository;
      final ref=data['ref'] as Map;
      if(!await confirmNovelAction(context,title:'安装书源插件？',message:'${ref['name']}\n${ref['index']}\n仅添加并安装你信任的仓库和书源。',confirmLabel:'继续',reduceMotion:_reduceMotion)||!mounted)return;
      final index=await source.extensions.addIndex(ref['index']);
      final entry=index.entries.where((e)=>e.id==ref['source']).firstOrNull;
      if(entry==null)throw const FormatException('仓库已不再提供该书源');
      final plugin=await source.extensions.inspect(index,entry);
      if(!mounted||!await confirmNovelAction(context,title:'安装${plugin.name}？',message:'此书源将访问 ${plugin.base.host}，版本 ${plugin.version}。',confirmLabel:'安装',reduceMotion:_reduceMotion))return;
      await source.extensions.install(plugin);
      if(mounted)onRetry?.call();
    }catch(e){
      if(mounted)showNovelFeedback(context,e is FormatException?e.message:'暂时无法连接，请稍后重试');
    }finally{if(mounted)setState(()=>_fetchingCloudBook=false);}
  }

  String get _primaryLabel => _missing ? (isLocalBook(novel.id)?'续读':'安装插件') : isLoading
      ? '正在加载目录'
      : loadError != null
      ? '重试加载目录'
      : novel.chapters.isEmpty
      ? '暂无可读章节'
      : _resumeChapter != null
      ? '继续阅读'
      : '开始阅读';

  String get _secondaryLabel => isLocalBook(novel.id)
      ? '从头开始'
      : state.contains(novel.id)
      ? '移出书架'
      : '加入书架';

  bool get _showSecondaryAction =>
      !isLocalBook(novel.id) || (!_missing && _resumeChapter != null);

  ({bool stacked, double height, double extent}) _footerGeometry(
    BuildContext context,
  ) => glassActionDockGeometry(
    context,
    primary: _primaryLabel,
    secondary: _showSecondaryAction ? _secondaryLabel : null,
  );

  Widget _footerActions(BuildContext context) {
    final action = _missing ? (_fetchingCloudBook ? null : _obtainBook) : isLoading
        ? null
        : loadError != null
        ? onRetry
        : novel.chapters.isEmpty
        ? null
        : () => _openReader(
            context,
            _resumeChapter ?? 0,
            fromBeginning: isLocalBook(novel.id) && _resumeChapter == null,
          );
    final theme = Theme.of(context);
    final primary = _footerAction(
      context,
      key: const ValueKey('detail-read-button'),
      icon: _missing
          ? (isLocalBook(novel.id) ? CupertinoIcons.device_laptop : CupertinoIcons.cloud_download)
          : CupertinoIcons.play_fill,
      label: _primaryLabel,
      semanticLabel: _missing ? _primaryLabel : _readLabel,
      loading: _missing ? false : isLoading,
      onTap: action,
    );
    final secondary = _showSecondaryAction
        ? _footerAction(
            context,
            key: ValueKey(
              isLocalBook(novel.id)
                  ? 'detail-read-from-beginning'
                  : 'detail-shelf-button',
            ),
            icon: isLocalBook(novel.id)
                ? CupertinoIcons.backward_end
                : state.contains(novel.id)
                ? CupertinoIcons.bookmark_fill
                : CupertinoIcons.bookmark,
            label: _secondaryLabel,
            onTap: isLocalBook(novel.id)
                ? !isLoading && loadError == null && novel.chapters.isNotEmpty
                      ? () => _openReader(context, 0, fromBeginning: true)
                      : null
                : _shelfChanging
                ? null
                : _toggleShelf,
          )
        : null;
    final geometry = _footerGeometry(context);
    return Theme(
      key: const ValueKey('detail-action-dock'),
      data: theme,
      child: ControlMaterialScope.chrome(
        child: SizedBox(
          height: geometry.height,
          child: secondary == null
              ? SizedBox(width: double.infinity, child: primary)
              : geometry.stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    primary,
                    const SizedBox(height: DockLayout.actionGap),
                    secondary,
                  ],
                )
              : Row(
                  children: [
                    Expanded(flex: 5, child: secondary),
                    const SizedBox(width: DockLayout.actionGap),
                    Expanded(flex: 7, child: primary),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _footerAction(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    String? semanticLabel,
    bool loading = false,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: GlassPillButton(
        key: key,
        icon: icon,
        label: label,
        onPressed: onTap,
        loading: loading,
        height: DockLayout.heightOf(context),
        iconSize: DockLayout.iconSize,
      ),
    );
  }

  Future<void> _toggleShelf() async {
    if (_shelfChanging) return;
    setState(() => _shelfChanging = true);
    try {
      await state.toggleShelf(novel.id, novel: novel);
    } catch (_) {
      if (mounted) showNovelFeedback(context, '书架操作保存失败，请重试');
    } finally {
      if (mounted) setState(() => _shelfChanging = false);
    }
  }

  Future<void> _configureLocalBook() async {
    final local = repository is OfflineNovelRepository
        ? (repository as OfflineNovelRepository).local
        : null;
    if (local == null) return;
    final result = await pushNovelPage<LocalBookEditResult>(
      context,
      LocalBookEditor(book: novel, books: local, library: state),
      reduceMotion: _reduceMotion,
    );
    if (!mounted) return;
    if (result == LocalBookEditResult.hidden ||
        result == LocalBookEditResult.deleted ||
        result == LocalBookEditResult.regrouped) {
      if (!LibraryWorkspace.close(context)) Navigator.pop(context);
    } else if (result == LocalBookEditResult.saved) {
      setState(() {});
    }
  }

  String get _readLabel {
    if (isLoading) return '正在加载目录';
    if (loadError != null) return '重试加载目录';
    if (novel.chapters.isEmpty) return '暂无可读章节';
    final action = _resumeChapter != null ? '继续阅读' : '开始阅读';
    final chapter = _resumeChapter ?? 0;
    final saved = state.positionFor(novel.id);
    final title = novel.readingTitleFor(
      chapter,
      paragraph: saved?.paragraphIndex ?? 0,
      offset: saved?.textOffset ?? 0,
    );
    final volume = novel.chapters[chapter].volumeTitle;
    return '$action · ${volume.isEmpty ? '' : '$volume · '}$title';
  }

  String get _directoryCountLabel {
    final layout = novel.directoryLayout;
    final count = layout.chapterCount;
    final volumes = layout.volumes
        .where((volume) => volume.title.isNotEmpty && volume.depth == 0).length;
    final unit = novel.navigation?.entries.isNotEmpty == true ? '项' : '章';
    return '${volumes > 0 ? '$volumes 卷 · ' : ''}$count $unit';
  }

  Widget _cacheReactive(Widget Function() builder) {
    if (repository case final OfflineNovelRepository offline) {
      if (!isLocalBook(novel.id)) {
        return AnimatedBuilder(
          animation: offline.bookChanges(novel.id),
          builder: (context, _) => builder(),
        );
      }
    }
    return builder();
  }

  bool _isCached(int chapterId) =>
      repository is OfflineNovelRepository &&
      !isLocalBook(novel.id) &&
      (repository as OfflineNovelRepository).cache
              .book(novel.id)
              ?.chapterBytes
              .containsKey(chapterId) ==
          true;

  String? _cacheLabel(Set<int> chapters) {
    if (repository is! OfflineNovelRepository ||
        isLocalBook(novel.id) ||
        chapters.isEmpty) {
      return null;
    }
    final count = chapters.where(_isCached).length;
    return count == chapters.length
        ? '已缓存'
        : count > 0
        ? '已缓存 $count / ${chapters.length}'
        : '未缓存';
  }

  Widget _volumeRow(BuildContext context, NovelVolume volume, {int? chapter}) {
    final expanded = _expandedVolumes.contains(volume.key);
    final resume = _resumeDirectory;
    final current =
        resume != null &&
        (resume == chapter || (!expanded && volume.contains(resume)));
    final entry = chapter == null ? null : novel.directory[chapter];
    final count = novel.directoryLayout.chapterCountIn(volume);
    void toggle() => _changeDirectory(() {
      if (!_expandedVolumes.add(volume.key)) {
        _expandedVolumes.remove(volume.key);
      }
    });
    final ids = novel.directory
        .skip(volume.start)
        .take(volume.length)
        .map((entry) => entry.target.chapterId)
        .toSet();
    return _cacheReactive(() {
      final cached = _cacheLabel(ids);
      return Semantics(
        expanded: expanded,
        selected: current,
        child: JellyTapSurface(
          key: ValueKey('detail-volume-${volume.key}'),
          onTap: entry == null
              ? toggle
              : () => _openReader(context, entry.chapter, target: entry.target),
          child: Container(
            padding: EdgeInsets.only(
              left: volume.depth == 0
                  ? 0
                  : 36 + directoryTitleIndent(volume.depth),
              top: 18,
              bottom: 18,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).dividerColor,
                  width: .7,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(
                        volume.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 5),
                      AppText(
                        '$count ${novel.navigation?.entries.isNotEmpty == true ? '项' : '章'}${current ? ' · 上次阅读' : ''}${cached == null ? '' : ' · $cached'}',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (cached == '已缓存') ...[
                  const SizedBox(width: 12),
                  ArchiveIcon(
                    CupertinoIcons.check_mark,
                    key: ValueKey('detail-volume-cached-${volume.key}'),
                    size: 17,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ],
                const SizedBox(width: 14),
                DirectoryGroupChevron(
                  title: volume.title,
                  expanded: expanded,
                  reduceMotion: _reduceMotion,
                  onTap: toggle,
                  iconSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _chapterRow(BuildContext context, int index) {
    final entry = novel.directory[index];
    final layout = novel.directoryLayout;
    final number = layout.numberOf(index);
    final current = _resumeDirectory == index;
    return _cacheReactive(
      () => JellyTapSurface(
        key: ValueKey('detail-directory-entry-$index'),
        onTap: () => _openReader(
          context,
          entry.chapter,
          target: novel.navigation?.entries.isNotEmpty == true
              ? entry.target
              : null,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context).dividerColor,
                width: .7,
              ),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (number != null)
                SizedBox(
                  width: 36,
                  child: AppText(
                    number.toString().padLeft(2, '0'),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: directoryTitleIndent(layout.depthOf(index)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(
                        entry.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w500,
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                      if (current) ...[
                        const SizedBox(height: 4),
                        AppText(
                          '上次阅读',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_isCached(entry.target.chapterId)) ...[
                const SizedBox(width: 10),
                ArchiveIcon(
                  CupertinoIcons.check_mark,
                  key: ValueKey('detail-chapter-cached-$index'),
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
              const SizedBox(width: 12),
              const ArchiveIcon(CupertinoIcons.chevron_right, size: 13),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final online = _autoNovelBook;
    final autoNovelEpub = online != null && !_canCacheChapters;
    final canOpen = !isLoading && loadError == null;
    final VoidCallback? onCloudAction;
    if (!canOpen) {
      onCloudAction = null;
    } else if (autoNovelEpub && online.source.downloads(novel).isNotEmpty) {
      onCloudAction = () => _autoNovelActionsKey.currentState?.openDownloads();
    } else {
      onCloudAction = _canCacheChapters ? _openCache : null;
    }
    return ArchiveHeaderBar(
      leading: GlassIconButton(
        icon: CupertinoIcons.back,
        label: '返回',
        onPressed: () {
          if (!LibraryWorkspace.close(context)) Navigator.pop(context);
        },
      ),
      title: const AppText(
        '图书详情',
        style: TextStyle(fontSize: 18, height: 1.2, fontWeight: FontWeight.w700),
      ),
      actions: [
        if (isLocalBook(novel.id) && !_missing)
          GlassIconButton(
            key: const ValueKey('local-book-config'),
            icon: CupertinoIcons.gear_alt,
            label: '配置书籍',
            onPressed: canOpen &&
                    repository is OfflineNovelRepository &&
                    (repository as OfflineNovelRepository).local != null
                ? _configureLocalBook
                : null,
          )
        else if (!_missing)
          GlassIconButton(
            key: const ValueKey('detail-cache'),
            icon: CupertinoIcons.cloud_download,
            label: autoNovelEpub ? '下载 EPUB' : '缓存图书',
            onPressed: onCloudAction,
          ),
      ],
    );
  }

  SourceCommunity? get _onlineCommunity=>switch(repository){
    OfflineNovelRepository(remote:final AutoNovelRepository source)=>source.community(novel.id),
    _=>null,
  };

  void _openBookReviews(OnlineReviewSource source) => unawaited(
    pushNovelPage<void>(
      context,
      WenkuReviewsPage(
        novel: novel,
        account: null,
        state: state,
        repository: repository,
        source: source,
      ),
      reduceMotion: _reduceMotion,
    ),
  );

  Future<void> _openNovalPieDownload() async {
    final online = _novalPieBook;
    if (online == null || !online.source.canExport(novel.id)) return;
    await downloadNovalPieEpub(
      context,
      session: online.session,
      page: online.source.sitePage(novel.id),
      books: online.books,
      reduceMotion: _reduceMotion,
    );
  }

  Future<void> _openCache() async {
    if (_cacheOpen || repository is! OfflineNovelRepository) return;
    _cacheOpen = true;
    try {
      await showJellySheet<void>(
        context: context,
        reduceMotion: _reduceMotion,
        maxWidth: 720,
        builder: (_) => OfflineVolumeCacheSheet(
          repository: repository as OfflineNovelRepository,
          novel: novel,
        ),
      );
    } finally {
      _cacheOpen = false;
    }
  }

  Future<void> _openReader(
    BuildContext context,
    int chapter, {
    BookReadingTarget? target,
    bool fromBeginning = false,
  }) async {
    if (fromBeginning && widget.onReadFromBeginning != null) {
      widget.onReadFromBeginning!();
      return;
    }
    if (target != null && widget.onReadTarget != null) {
      widget.onReadTarget!(target);
      return;
    }
    if (widget.onRead case final read?) {
      read(chapter);
      return;
    }
    if (_readerOpening || !mounted || !context.mounted) return;
    _readerOpening = true;
    try {
      await pushNovelPage<void>(
        context,
        ReaderPage(
          novel: novel,
          state: state,
          repository: repository,
          initialChapter: chapter,
          fromBeginning: fromBeginning,
          animateEntry: target == null,
          initialPosition: target == null
              ? null
              : _bookTargetPosition(novel, target),
        ),
        reduceMotion: state.reduceMotion,
      );
    } finally {
      _readerOpening = false;
      // Reader exit persists its final anchor without broadcasting scroll
      // changes. Refresh the label and directory marker once, without replay.
      if (mounted) setState(() {});
    }
  }
}

ReadingPosition _bookTargetPosition(Novel novel, BookReadingTarget target) {
  // A chapter-start link includes its heading. Aligning its first body
  // paragraph instead would scroll that heading behind the fixed location bar.
  // Inner links retain source anchors; saved resume positions bypass this path.
  final chapterStart = target.paragraph == 0 && target.offset == 0;
  return ReadingPosition(
    chapter: novel.chapters.indexWhere((c) => c.id == target.chapterId),
    chapterId: target.chapterId,
    offset: 0,
    fraction: 0,
    fontSize: 19,
    width: 0,
    updatedAt: DateTime.now().millisecondsSinceEpoch,
    paragraphIndex: chapterStart ? null : target.paragraph,
    textOffset: chapterStart ? null : target.offset,
  );
}

typedef _PreparedReaderChapter = ({
  ReaderContent content,
  ReaderContent unfiltered,
});

enum _ReaderBookEdge { start, end }

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.novel,
    required this.state,
    required this.repository,
    required this.initialChapter,
    this.directEntry = false,
    this.animateEntry = false,
    this.fromBeginning = false,
    this.initialBookmark,
    this.initialPosition,
    this.initialReadiumLocator,
    this.dictionaryLauncher,
    this.verifiedReadingElapsed,
  });
  final Novel novel;
  final LibraryState state;
  final NovelRepository repository;
  final int initialChapter;
  final bool directEntry;
  final bool animateEntry;
  final bool fromBeginning;
  final ReaderBookmark? initialBookmark;
  final ReadingPosition? initialPosition;
  final Map<String, dynamic>? initialReadiumLocator;
  final Future<bool> Function(String selectedText)? dictionaryLauncher;

  /// Deterministic monotonic clock for causal reader integration fixtures.
  @visibleForTesting
  final Duration Function()? verifiedReadingElapsed;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

/// Animate the live article as a unit. The surrounding paper, controls and
/// status overlays stay still, and resuming needs no capture or repagination.
class ReaderResumeTransition extends StatelessWidget {
  const ReaderResumeTransition({super.key, required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Keep the main part of the motion visible as Android brings the task forward.
    final progress = animation.drive(CurveTween(curve: Curves.easeInOutCubic));
    // Reveal text ahead of the movement so the first live frame after
    // Android's task snapshot never shows empty paper.
    final opacity = animation
        .drive(CurveTween(curve: Curves.easeOut))
        .drive(Tween<double>(begin: 0.18, end: 1));
    return AnimatedBuilder(
      animation: progress,
      child: FadeTransition(opacity: opacity, child: child),
      builder: (context, article) => Transform.translate(
        offset: Offset(0, 48 * (1 - progress.value)),
        child: article,
      ),
    );
  }
}

class _ReaderPageState extends State<ReaderPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  ReadiumReaderBridge? _readium;
  ReaderIllustrationCache? _nativeImages;
  Timer? _nativeImageTimer;
  String? _nativeImageKey;
  String? _nativePreferencesKey, _nativeGeometryKey;
  bool _nativeLocationChanging = false;
  double _nativeFraction = 0;
  double? _nativeSeekPreview;
  int _nativeSeekRequest = 0;
  String? _nativeText;
  final _nativeSelection = ValueNotifier<({String text, Rect bounds, ReaderRangeHandles? handles})?>(null);
  void _clearReaderSelection() {
    _selection.clear();
    if (_nativeSelection.value != null) {
      _nativeSelection.value = null;
      unawaited(_readium?.clearSelection());
    }
  }

  void _nativeSelectionEnded() {
    if (!mounted) return;
    _selection.value = false;
    _nativeSelection.value = null;
  }

  void _nativeSelected(String text, Rect bounds, ReaderRangeHandles? handles) {
    if (!mounted || text.isEmpty) return;
    final previous = _nativeSelection.value;
    if (previous == null) {
      AppHaptics.play(context, HapticCue.longPress);
    } else if (previous.text != text) {
      AppHaptics.play(context, HapticCue.selection);
    }
    _selection.value = true;
    _nativeSelection.value = (text: text, bounds: bounds, handles: handles);
  }

  String? _nativeReportedError;
  Object? _nativePublication;
  bool _nativeInitialRestored = false;
  bool _nativeAutoBusy = false;
  Animation<double>? _nativeEntryRoute;

  void _nativeEntry() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context)?.animation;
      if (route?.status == AnimationStatus.forward ||
          route?.status == AnimationStatus.reverse) {
        _nativeEntryRoute = route;
        route!.addStatusListener(_nativeEntryRouteStatus);
      } else {
        unawaited(_playNativeEntry());
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _nativeEntryRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward || status == AnimationStatus.reverse) return;
    _nativeEntryRoute?.removeStatusListener(_nativeEntryRouteStatus);
    _nativeEntryRoute = null;
    if (status == AnimationStatus.completed) unawaited(_playNativeEntry());
  }

  Future<void> _playNativeEntry() async {
    final engine = _readium;
    if (!mounted || engine == null) return;
    await engine.waitForEntryPaint();
    if (!mounted || !identical(engine, _readium)) return;
    engine.turns.animateEntry(
      !widget.animateEntry || widget.state.reduceMotion || !_activityRouteCurrent
          ? ReaderPageEffect.none
          : _readerPreferences.pageEffect,
    );
  }

  void _restoreNativePosition() {
    final engine = _readium;
    final content = _currentContent;
    if (_nativeInitialRestored || engine == null || !engine.ready) return;
    final saved = _restorePending;
    final needsRestore = saved != null && (!engine.hasSavedLocator ||
        widget.initialBookmark != null || widget.initialPosition != null);
    if (needsRestore && content == null) return;
    _nativeInitialRestored = true;
    _restorePending = null;
    _restoring = false;
    if (needsRestore && content != null) {
      final i = saved.paragraphIndex;
      final text = i != null && i >= 0 && i < content.paragraphs.length
          ? content.paragraphs[i].substring(
              (saved.textOffset ?? 0).clamp(0, content.paragraphs[i].length),
            )
          : null;
      unawaited(engine.go(_chapter, progression: saved.fraction, text: text,
                handoffLocator: widget.initialReadiumLocator)
          .whenComplete(_nativeEntry));
    } else {
      _nativeEntry();
    }
  }

  void _nativeChanged() {
    if (!mounted) return;
    if (!identical(_nativePublication, _readium!.publication)) {
      _nativeImages?.clearMemory();
      _nativeImages = null;
      _nativeImageKey = null;
      _nativePublication = _readium!.publication;
      _nativePreferencesKey = null;
      _nativeGeometryKey = null;
      _nativeMarksKey = null;
    }
    final error = _readium!.error;
    if (error != null && _nativeReportedError != error) {
      _nativeReportedError = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showNovelFeedback(context, error);
      });
    }
    // Native paging/chrome need the navigator, not the auxiliary search/TTS index.
    _ready = _readium!.ready;
    _restoreNativePosition();
    _syncReadingActivity();
    _scheduleAutoPage();
    final engine = _readium!;
    final key = '${engine.locator?.href}|${engine.fraction}';
    if (_ready && _nativeImageKey != key) {
      _nativeImageKey = key;
      _nativeImageTimer?.cancel();
      _nativeImageTimer = Timer(const Duration(milliseconds: 300), () async {
        if (engine.turnBusy) await engine.whenPageIdle;
        if (!mounted || _readium != engine || _nativeImageKey != key || engine.turns.entering ||
            _activityOverlays.isNotEmpty) return;
        final cache = _nativeImages ??= ReaderIllustrationCache(request: engine.imageBytes);
        try {
          final urls = await engine.visibleImages();
          if (!mounted || _readium != engine || engine.turnBusy) return;
          for (final url in urls) {
            if (!mounted || engine.turnBusy) break;
            await cache.prepare(context, url);
          }
        } catch (_) { /* Gallery keeps its normal local-read retry. */ }
      });
    }
    setState(() {});
  }

  void _nativeLocation(int chapter, double fraction, String? text) {
    if (!mounted) return;
    final moved = _nativeFraction != fraction || _chapter != chapter;
    _nativeFraction = fraction;
    _nativeText = text;
    if (moved && _verifiedEligible) _verifiedReading.advance();
    if (chapter != _chapter) {
      _nativeLocationChanging = true;
      _go(chapter);
      _nativeLocationChanging = false;
    }
    _ready = _readium!.ready;
    if (_nativeInitialRestored) _savePosition(notify: false);
  }

  void _syncNativeChrome() {
    if (mounted && _readium!.controls.value != _chromeTarget) {
      // Readium's accessibility action and taps over a retained page can
      // commit through this notifier instead of the regular content tap.
      _showChrome(_readium!.controls.value, userInitiated: true);
    }
  }

  ReaderQuoteSelection _nativeQuote(String text, {bool selection = false}) {
    final paragraphs = _currentContent?.paragraphs ?? const <String>[];
    if (text.trim().isEmpty || paragraphs.isEmpty)
      return ReaderQuoteSelection(text, null, chapter: _chapter);
    final full = paragraphs.join('\n');
    var start = full.indexOf(text), end = start + text.length;
    if (start < 0 || selection) {
      final map = <int>[];
      final normalized = StringBuffer();
      for (var i = 0; i < full.length; i++) {
        if (full[i].trim().isNotEmpty) {
          map.add(i);
          normalized.write(full[i]);
        }
      }
      final wanted = text.replaceAll(RegExp(r'\s+'), '');
      final normalizedFull = normalized.toString();
      var at = normalizedFull.indexOf(wanted);
      if (selection && wanted.isNotEmpty) {
        final context = _readium?.selectedLocator?.text;
        final before = (context?.before ?? '').replaceAll(RegExp(r'\s+'), '');
        final after = (context?.after ?? '').replaceAll(RegExp(r'\s+'), '');
        var bestScore = -1, bestDistance = double.infinity;
        for (
          var candidate = at;
          candidate >= 0;
          candidate = normalizedFull.indexOf(wanted, candidate + 1)
        ) {
          var score = 0;
          for (
            var i = 1;
            i <= 80 && i <= before.length && i <= candidate;
            i++
          ) {
            if (before[before.length - i] != normalizedFull[candidate - i])
              break;
            score++;
          }
          final end = candidate + wanted.length;
          for (
            var i = 0;
            i < 80 && i < after.length && end + i < normalizedFull.length;
            i++
          ) {
            if (after[i] != normalizedFull[end + i]) break;
            score++;
          }
          final distance = (candidate - normalizedFull.length * _nativeFraction)
              .abs();
          if (score > bestScore ||
              score == bestScore && distance < bestDistance) {
            at = candidate;
            bestScore = score;
            bestDistance = distance;
          }
        }
      }
      if (at >= 0 && wanted.isNotEmpty) {
        start = map[at];
        end = map[at + wanted.length - 1] + 1;
      }
    }
    if (start < 0) return ReaderQuoteSelection(text, null, chapter: _chapter);
    ReaderSelectionAnchor anchor(int at) {
      var base = 0;
      for (var i = 0; i < paragraphs.length; i++) {
        if (at <= base + paragraphs[i].length)
          return (
            paragraph: i,
            offset: (at - base).clamp(0, paragraphs[i].length),
          );
        base += paragraphs[i].length + 1;
      }
      return (paragraph: paragraphs.length - 1, offset: paragraphs.last.length);
    }

    final first = anchor(start), last = anchor(end);
    return ReaderQuoteSelection(
      text,
      first,
      chapter: _chapter,
      ranges: [ReaderQuoteRange(first, last, chapter: _chapter)],
    );
  }

  void _nativeAction(String action, String text) {
    if (action == 'externalLink') {
      unawaited(_openEpubWebsite(text));
      return;
    }
    if (action == 'boundary') {
      AppHaptics.play(context, HapticCue.boundary);
      if (text == '已到书籍末页') unawaited(_completeReadingAtEnd(present: false));
      showNovelFeedback(context, text);
      return;
    }
    if (action == 'note') {
      final engine = _readium;
      if (engine == null) return;
      final parts = ReaderNotePart.fromMarkup(text, engine.noteImageHref);
      final cache = _nativeImages ??= ReaderIllustrationCache(request: engine.imageBytes);
      unawaited(_showEpubNote(parts, imageCache: cache));
      return;
    }
    if (action == 'image') {
      if (_nativeSelection.value != null) {
        _nativeSelectionEnded();
        unawaited(_readium!.clearSelection());
      }
      unawaited(_openNativeImage(text));
      return;
    }
    _nativeSelectionEnded();
    unawaited(_readium!.clearSelection());
    if (action == 'copy') {
      unawaited(copyReaderSelection(context, text));
      return;
    }
    if (action == 'illustrations') {
      _volumeIllustrations();
      return;
    }
    final quote = _nativeQuote(text, selection: true);
    if (quote.anchor == null) {
      showNovelFeedback(context, '所选内容暂时无法定位，请从原书目录重新打开该章节');
      return;
    }
    if (action == 'bookmark') unawaited(_saveQuote(quote));
    if (action == 'dictionary') unawaited(_lookupQuote(quote));
  }

  Future<void> _openEpubWebsite(String href) async {
    final uri = Uri.tryParse(href);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        const {'readium_package', 'readium_assets'}.contains(uri.host)) {
      return;
    }
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // A browser may be unavailable or unable to handle the address.
    }
    if (mounted) showNovelFeedback(context, '无法打开书中的网页链接');
  }

  String? _nativeMarksKey;
  void _nativeOpenAnnotation(String id) {
    final mark = widget.state
        .bookmarksFor(widget.novel.id)
        .where((m) => m.id == id.split(':').first)
        .firstOrNull;
    if (mark == null) return;
    unawaited(
      showReaderAnnotationEditor(
        context,
        state: widget.state,
        novelId: widget.novel.id,
        novel: _sourceBook,
        bookmark: mark,
        rangeContextResolver: _annotationRangeContext,
        surfaceWrapper: _readerSurface,
      ).whenComplete(() {
        if (mounted) {
          _nativeMarksKey = null;
          setState(() {});
        }
      }),
    );
  }

  void _nativeAnnotations() {
    final engine = _readium, content = _currentContent;
    if (engine == null || !engine.ready || content == null) return;
    final bookmarks = widget.state.bookmarksFor(widget.novel.id);
    final key =
        '$_chapter|${content.revision}|${bookmarks.map((m) => '${m.id}/${m.annotation.updatedAt}/${m.rangeUpdatedAt}').join(',')}';
    if (_nativeMarksKey == key) return;
    _nativeMarksKey = key;
    final marks = <Map<String, dynamic>>[];
    for (final bookmark in bookmarks) {
      final annotation = bookmark.annotation;
      if (annotation.style == ReaderMarkStyle.none) continue;
      var ordinal = 0;
      for (final range in bookmark.underlineRanges) {
        if (range.chapterId != _sourceBook.chapters[_chapter].id) continue;
        for (
          var i = range.startParagraph;
          i <= range.endParagraph && i < content.paragraphs.length;
          i++
        ) {
          final paragraph = content.paragraphs[i];
          final start = (i == range.startParagraph ? range.startOffset : 0)
              .clamp(0, paragraph.length);
          final end =
              (i == range.endParagraph ? range.endOffset : paragraph.length)
                  .clamp(start, paragraph.length);
          if (start == end) continue;
          final mark = engine.mark(
            id: '${bookmark.id}:${ordinal++}',
            chapter: _chapter,
            text: paragraph.substring(start, end),
            before: paragraph.substring(math.max(0, start - 60), start),
            after: paragraph.substring(
              end,
              math.min(paragraph.length, end + 60),
            ),
            style: annotation.style.name,
            color: annotation.color.argb ?? 0xffc69a32,
          );
          if (mark != null) marks.add(mark);
        }
      }
    }
    unawaited(engine.decorations('wenku-annotations', marks));
  }

  Widget _nativeBody(BuildContext context) {
    final bridge = _readium!;
    _nativeAnnotations();
    final prefs = _readerPreferences;
    final theme = readerTargetTheme(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = readerFollowsSystemPalette(widget.state, prefs) ? theme.colorScheme : null;
    final selectionColor = theme.textSelectionTheme.selectionColor!;
    bridge.motionPreferences(prefs, dark, systemPalette: scheme);
    final hidden = widget.state.hiddenReaderLanguagesFor(widget.novel.id);
    final only = widget.state.onlyReaderLanguageFor(widget.novel.id);
    final useBookFont =
        widget.state.readerTypefaceFor(widget.novel.id) == bookOriginalFont;
    final viewportInsets = _readerViewportInsets(context, prefs);
    final geometry =
        '$viewportInsets|${prefs.layoutKey}|$_fontSize|$_lineHeight|'
        '$_readerFontId|$useBookFont|$hidden|$only';
    final key = '$geometry|${prefs.backgroundImage}|${prefs.backgroundOpacity}|'
        '${prefs.backgroundFit}|${prefs.paper.name}|${prefs.nightTextBrightness}|'
        '$dark|${scheme?.surface.toARGB32()}|${scheme?.onSurface.toARGB32()}|'
        '${selectionColor.toARGB32()}';
    if (_activityForeground && key != _nativePreferencesKey) {
      _nativePreferencesKey = key;
      if (_nativeGeometryKey == geometry && bridge.canRecolor) {
        unawaited(bridge.recolor(prefs, dark: dark, selectionColor: selectionColor,
          systemPalette: scheme, backgroundFile: widget.state.backgrounds.file,
        ).catchError((Object _) {
            if (!mounted || _nativePreferencesKey != key) return;
            _nativeGeometryKey = null;
            setState(() => _nativePreferencesKey = null);
          }));
      } else {
        _nativeGeometryKey = null;
        // Supply initial defaults synchronously, before creating the native view.
        unawaited(
          bridge.preferences(
            prefs,
            fontSize: _fontSize,
            lineHeight: _lineHeight,
            dark: dark,
            selectionColor: selectionColor,
            systemPalette: scheme,
            fontFamily: null,
            useBookFont: useBookFont,
            viewportInsets: viewportInsets,
            defaultsOnly: true,
            backgroundFile: widget.state.backgrounds.file,
          ),
        );
        unawaited(
          () async {
            final font = useBookFont
                ? null
                : await widget.state.fonts.readerFile(_readerFontId);
            if (!mounted || _nativePreferencesKey != key) return;
            await bridge.preferences(
              prefs,
              fontSize: _fontSize,
              lineHeight: _lineHeight,
              dark: dark,
              selectionColor: selectionColor,
              systemPalette: scheme,
              fontFamily: useBookFont ? null : _readerFontFamily,
              useBookFont: useBookFont,
              viewportInsets: viewportInsets,
              fontFile: font,
              backgroundFile: widget.state.backgrounds.file,
              hiddenLanguages: hidden,
              onlyLanguage: only,
            );
            if (mounted && _nativePreferencesKey == key) _nativeGeometryKey = geometry;
          }().catchError((Object _) async {
            if (!mounted || _nativePreferencesKey != key) return;
            showNovelFeedback(context, '阅读字体或背景未能加载，请重新选择');
            await bridge.preferences(
              prefs,
              fontSize: _fontSize,
              lineHeight: _lineHeight,
              dark: dark,
              selectionColor: selectionColor,
              systemPalette: scheme,
              fontFamily: null,
              useBookFont: useBookFont,
              backgroundFile: widget.state.backgrounds.file,
              viewportInsets: viewportInsets,
              hiddenLanguages: hidden,
              onlyLanguage: only,
            );
            if (mounted && _nativePreferencesKey == key) _nativeGeometryKey = geometry;
          }),
        );
      }
    }
    final view = bridge.view();
    return ReaderTouchSurface(
      canRecord: () => _activityEligible && !_selection.value,
      child: LocalPlatform.android
          ? view
          : Padding(padding: viewportInsets, child: view),
    );
  }

  ReaderPreferences get _readerPreferences =>
      widget.state.readerPreferencesFor(widget.novel.id);
  double get _fontSize => widget.state.readerFontSizeFor(widget.novel.id);
  late VoidCallback _releaseReadingPosition;
  ReaderHandoffNavigation? _handoffNavigation;
  VoidCallback? _releaseHandoffTarget;
  double get _lineHeight => widget.state.readerLineHeightFor(widget.novel.id);
  String get _readerFontId => widget.state.readerFontIdFor(widget.novel.id);
  String? get _readerFontFamily =>
      widget.state.readerFontFamilyFor(widget.novel.id);
  late final _bookFontReady = _prepareBookFont();

  Future<void> _prepareBookFont() async {
    try {
      await widget.state.fonts.ensureLoaded(_readerFontId);
    } catch (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          showNovelFeedback(context, '本书字体未能加载，请在阅读字体中重新选择');
        }
      });
    }
  }

  VoidCallback? _releaseFeedbackHeader, _dismissChromeHint;
  // Content, navigation and saved coordinates consume one adopted directory.
  // Local EPUB recovery may insert chapters before an existing stable ID.
  late Novel _readerBook = widget.novel;
  late int _chapter = _sourceBook.chapters.isEmpty
      ? 0
      : widget.initialChapter.clamp(0, _sourceBook.chapters.length - 1);
  late Future<({ReaderContent? content, Object? error})> _content;
  ReaderContent? _currentContent;
  ReaderContent? _unfilteredContent;
  bool _illustrationsRefreshing = false;
  final _findMatch = ValueNotifier<ReaderMatch?>(null);
  final _bookmarkLanding = ValueNotifier<int?>(null);
  Timer? _bookmarkLandingTimer;
  bool _bookmarkLandingPending = false;
  Timer? _highlightTimer;
  // Stable chapter IDs/paragraph anchors own restoration; do not also walk
  // PageStorage and persist the viewport on every interrupted fling.
  final _scroll = ScrollController(keepScrollOffset: false);
  late final _followScroll = ReaderFollowScroll(_scroll);
  final _scrollStream = ReaderScrollStreamController<_PreparedReaderChapter>();
  final _emptyParagraphRegistry = ReaderParagraphRegistry();
  ReaderParagraphRegistry get _paragraphRegistry =>
      _scrollStream.registryFor(_chapter) ?? _emptyParagraphRegistry;
  final _paragraphWidgets =
      <(int, int, ReaderContent, ReaderParagraphRegistry), Widget>{};
  Object? _paragraphWidgetSpec;
  final _paged = ReaderPagedController();
  final _verticalGlyphs = ReaderGlyphCache();
  final _selection = ReaderSelectionController();
  final _contentTapSurface = ReaderTapSurfaceController();
  late ReaderMode _readerMode;
  late bool _chapterEntrance;
  bool get _paginated => _readerMode.paginated;
  ReadingPosition? _restorePending;
  bool _restoreQueued = false;
  bool _activityRestoring = false;
  bool get _restoring => _activityRestoring;
  set _restoring(bool value) {
    if (_activityRestoring == value) return;
    _activityRestoring = value;
    _syncReadingActivity();
  }

  bool _activityReady = false;
  bool get _ready => _activityReady;
  set _ready(bool value) {
    if (_activityReady == value) return;
    _activityReady = value;
    _syncReadingActivity();
  }

  int _paragraphCount = 0;
  bool _saveQueued = false;
  Timer? _idleSave;
  final _activityOverlays = <String>{};
  bool get _catalogueOpen => _activityOverlays.contains('catalogue');
  set _catalogueOpen(bool value) => _activityOverlay('catalogue', value);
  bool get _toolsOpen => _activityOverlays.contains('tools');
  set _toolsOpen(bool value) => _activityOverlay('tools', value);
  bool get _findOpen => _activityOverlays.contains('find');
  set _findOpen(bool value) => _activityOverlay('find', value);
  bool get _noteOpen => _activityOverlays.contains('note');
  set _noteOpen(bool value) => _activityOverlay('note', value);
  bool get _detailsOpen => _activityOverlays.contains('details');
  set _detailsOpen(bool value) => _activityOverlay('details', value);
  bool _sourceChanged = false;
  late ReadingActivitySession _readingActivity;
  late VerifiedReadingSession _verifiedReading;
  (int, int)? _pageAdvanceOrigin;
  double? _scrollAdvanceOrigin;
  bool _showingMoment = false;
  bool _completionPending = false;
  bool _activityAttached = false;
  bool _activityRouteCurrent = false;
  bool _activityForeground = true;
  bool _animateReadingReturn = false;
  bool _activityStartQueued = false;

  void _activityOverlay(String overlay, bool open) {
    if (_activityOverlays.contains(overlay) == open) return;
    if (open) {
      _activityOverlays.add(overlay);
    } else {
      _activityOverlays.remove(overlay);
    }
    _readium?.turns.setOverlayOpen(_activityOverlays.isNotEmpty);
    _syncReadingActivity();
  }

  bool get _activityEligible =>
      _activityAttached &&
      _activityForeground &&
      _activityRouteCurrent &&
      _ready &&
      _currentContent?.paragraphs.isNotEmpty == true &&
      !_restoring &&
      !_sourceChanged &&
      _activityOverlays.isEmpty;

  bool get _verifiedEligible => _activityEligible && !_selection.value;

  void _syncReadingActivity() {
    if (!_activityAttached) return;
    if (!_verifiedEligible) {
      _verifiedReading.setActive(false);
      _pageAdvanceOrigin = null;
      _scrollAdvanceOrigin = null;
    }
    if (!_activityEligible) {
      _readingActivity.setActive(false);
    } else if ((!_readingActivity.active ||
            (_verifiedEligible && !_verifiedReading.active)) &&
        !_activityStartQueued) {
      // Begin only after the ready text has actually reached a painted frame.
      _activityStartQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _activityStartQueued = false;
        if (mounted && _activityAttached) {
          _readingActivity.setActive(_activityEligible);
          _verifiedReading.setActive(_verifiedEligible);
        }
      });
    }
  }

  void _armPageAdvance() {
    if (_verifiedEligible && _paged.ready) {
      _pageAdvanceOrigin = (_chapter, _paged.page);
    }
  }

  void _pagedReadingChanged() {
    final origin = _pageAdvanceOrigin;
    if (origin != null &&
        _verifiedEligible &&
        (_chapter != origin.$1 || _paged.page != origin.$2)) {
      _pageAdvanceOrigin = null;
      _verifiedReading.advance();
    }
    _saveWhenIdle();
  }

  Future<void> _completeReadingAtEnd({bool present = true}) async {
    if (_completionPending ||
        !_verifiedEligible ||
        _chapter != _sourceBook.chapters.length - 1 ||
        !_verifiedReading.advance()) {
      return;
    }
    _completionPending = true;
    final book = _sourceBook;
    final completedAt = DateTime.now();
    try {
      await _verifiedReading.settled;
      final moments = widget.state.readingMoments;
      final alreadyCompleted = moments.moments.any(
        (event) => event.id == 'completion:${book.id}',
      );
      final coverPath = alreadyCompleted
          ? null
          : await captureReadingMomentCover(
              book: book,
              completedAt: completedAt,
            );
      try {
        await moments.completeBook(
          bookId: book.id,
          title: book.title,
          author: book.author,
          finished: isLocalBook(book.id) || book.isComplete,
          at: completedAt,
          coverPath: coverPath,
        );
      } catch (_) {
        await discardReadingMomentCover(
          bookId: book.id,
          completedAt: completedAt,
          coverPath: coverPath,
        );
        rethrow;
      }
      if (present) await _presentReadingMoment();
    } catch (_) {
      if (mounted) showNovelFeedback(context, '阅读纪念暂未保存，请稍后重试');
    } finally {
      _completionPending = false;
    }
  }

  Future<void> _presentReadingMoment() async {
    if (_showingMoment ||
        !mounted ||
        !_activityForeground ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _showingMoment = true;
    _activityOverlay('reading-moment', true);
    try {
      await _verifiedReading.settled;
      final moment = await widget.state.readingMoments.takePending(
        canPresent: () =>
            mounted &&
            _activityForeground &&
            ModalRoute.of(context)?.isCurrent != false,
      );
      if (moment == null ||
          !mounted ||
          !_activityForeground ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      await showReadingMoment(
        context,
        moment: moment,
        reduceMotion: widget.state.reduceMotion,
        confetti: widget.state.readingMoments.preferences.confetti,
        theme: ReadingVisualTheme.fromId(
          widget.state.readingMoments.preferences.themeId,
        ),
      );
    } catch (_) {
      if (mounted) showNovelFeedback(context, '阅读纪念暂未保存，请稍后重试');
    } finally {
      _showingMoment = false;
      if (mounted) _activityOverlay('reading-moment', false);
    }
  }

  Future<Novel>? _navigationPreparation;
  bool get _authoredDirectory =>
      _sourceBook.navigation?.entries.isNotEmpty == true;
  int? _lastDirectoryOrdinal;
  int get _directoryOrdinal {
    final position = _currentPosition(bookmark: true);
    return _sourceBook.directoryIndexFor(
      _chapter,
      paragraph: position?.paragraphIndex ?? 0,
      offset: position?.textOffset ?? 0,
    );
  }

  Novel get _sourceBook => _readerBook;

  int? _readerChapterFor(Novel source, int chapter) {
    if (source.id != _sourceBook.id ||
        chapter < 0 ||
        chapter >= source.chapters.length) {
      return null;
    }
    final id = source.chapters[chapter].id;
    // Legacy/demo directories without IDs retain their original index contract.
    if (id <= 0) return chapter < _sourceBook.chapters.length ? chapter : null;
    final index = _sourceBook.chapters.indexWhere((entry) => entry.id == id);
    return index < 0 ? null : index;
  }

  ReadingPosition? _readerPosition(ReadingPosition? position) {
    if (position == null) return null;
    final index = widget.state.chapterForPosition(_sourceBook, position);
    if (index == null) return null;
    return ReadingPosition(
      chapter: index,
      chapterId: _sourceBook.chapters[index].id,
      offset: position.offset,
      fraction: position.fraction,
      fontSize: position.fontSize,
      width: position.width,
      updatedAt: position.updatedAt,
      lineHeight: position.lineHeight,
      paragraphIndex: position.paragraphIndex,
      paragraphFraction: position.paragraphFraction,
      textOffset: position.textOffset,
      textScale: position.textScale,
      typeface: position.typeface,
      layout: position.layout,
      contentRevision: position.contentRevision,
    );
  }

  Future<Novel> _prepareReaderDirectory() =>
      _navigationPreparation ??= () async {
        if (isLocalBook(widget.novel.id) &&
            widget.repository is OfflineNovelRepository) {
          try {
            return await (widget.repository as OfflineNovelRepository).local
                    ?.ensureNavigation(widget.novel.id) ??
                _sourceBook;
          } catch (error) {
            // Keep existing local content usable if navigation repair fails.
          }
        }
        return _sourceBook;
      }();
  DateTime? _exitRequestedAt;
  bool _allowExit = false;
  final _preparedContent = <int, ReaderContent>{};
  final _automaticContent = <int, (ReaderContent, ReaderContent)>{};
  final _contentLoads = <int, Future<ReaderContent>>{};
  final _preparedDisplay =
      <int, ({Object spec, _PreparedReaderChapter chapter})>{};
  final _displayLoads =
      <int, ({Object spec, Future<_PreparedReaderChapter> request})>{};
  int _illustrationGeneration = 0;
  Object get _displaySpec => (
    _readerRegion ?? 'CN',
    (widget.state.hiddenReaderLanguagesFor(widget.novel.id).toList()..sort())
        .join(','),
    widget.state.onlyReaderLanguageFor(widget.novel.id),
    _illustrationGeneration,
  );
  _PreparedReaderChapter? _cachedDisplay(int index) {
    final value = _preparedDisplay[index];
    return value?.spec == _displaySpec ? value?.chapter : null;
  }

  int _chapterSwitchTicket = 0;
  int _chapterTurnDirection = 0;
  final _pendingChapter = ValueNotifier<int?>(null);
  bool _boundaryQueued = false;
  ListeningController? _listening;
  (int, int, int, int)? _listeningTarget;
  String? _listeningError;
  int _followTicket = 0;
  bool _followLocallyPaused = false;
  bool _followAutomatic = false;
  final _followPrompt = ValueNotifier(false);
  bool _enablingFollow = false;
  int _restoreTicket = 0;
  double _layoutWidth = 0;
  String _layoutTypeface = 'system';
  bool _typographyPreviewing = false;
  double _layoutTextScale = 1;
  double _readingInset = 0;
  int _contentGeneration = 0;
  late final AnimationController _resumeArticle;
  late final AnimationController _chapterReveal;
  bool _chapterRevealPending = false;
  int _chapterRevealFirst = 0;
  late final AnimationController _chrome;
  final _readerDockKey = GlobalKey();
  bool _chromeTarget = false;
  bool _chromeHintQueued = false;
  String? _readerRegion;
  late final Ticker _autoScroll;
  Timer? _autoPageTimer;
  Duration? _autoLast;
  bool _autoRunning = false;
  bool _autoPaused = false;
  ReaderPaper? _dayPaper;
  int _nightIconActivation = 0;
  int? _chromeProgressFrame;
  double? _chromeProgressPending;
  bool _chromeProgressActive = false;
  final _chromeSourceProgress =
      ValueNotifier<
        ({int chapter, int generation, ReaderContent content, double fraction})?
      >(null);
  double _chapterOverscroll = 0;
  String _layoutKey = '';
  late ReaderPaper _paper;
  late bool _hideSystemStatus;
  late bool _showStatusInfo;
  int _footerFlags = 3;
  Widget _readerSurface(Widget child) => ReaderAppearance(
    state: widget.state,
    bookId: widget.novel.id,
    paintedPalette: _readium?.paintedPalette,
    child: child,
  );

  void _paperChanged() {
    if (_readium != null) {
      if (!_readerPreferences.chapterEntrance) {
        _chapterRevealPending = false;
        _chapterReveal.value = 1;
      }
      setState(() {
        _paper = _readerPreferences.paper;
        _readerMode = _readerPreferences.mode;
        _hideSystemStatus = _readerPreferences.hideSystemStatus;
        _showStatusInfo = _readerPreferences.showStatusInfo;
        _footerFlags =
            (_readerPreferences.showChapterInfo ? 1 : 0) |
            (_readerPreferences.showReadingProgress ? 2 : 0);
        _chapterEntrance = _readerPreferences.chapterEntrance;
      });
      return;
    }
    if (!_readerPreferences.chapterEntrance) {
      _chapterRevealPending = false;
      if (!_chapterReveal.isCompleted) _chapterReveal.value = 1;
    }
    final paper = _readerPreferences.paper;
    // Typography previews rebuild the article, not the glass controls. Only a
    // different paper palette needs to update the chrome's contrast.
    final mode = _readerPreferences.mode;
    final hideSystemStatus = _readerPreferences.hideSystemStatus;
    final showStatusInfo = _readerPreferences.showStatusInfo;
    final footerFlags =
        (_readerPreferences.showChapterInfo ? 1 : 0) |
        (_readerPreferences.showReadingProgress ? 2 : 0);
    final chapterEntrance = _readerPreferences.chapterEntrance;
    if (mode != _readerMode ||
        hideSystemStatus != _hideSystemStatus ||
        showStatusInfo != _showStatusInfo ||
        footerFlags != _footerFlags ||
        chapterEntrance != _chapterEntrance) {
      final position = _currentPosition();
      if (position != null) _prepareRestore(position);
      _clearReaderSelection();
      _stopAutoScroll();
    }
    if (paper != _paper ||
        mode != _readerMode ||
        hideSystemStatus != _hideSystemStatus ||
        showStatusInfo != _showStatusInfo ||
        footerFlags != _footerFlags ||
        chapterEntrance != _chapterEntrance) {
      setState(() {
        _paper = paper;
        _readerMode = mode;
        _hideSystemStatus = hideSystemStatus;
        _showStatusInfo = showStatusInfo;
        _footerFlags = footerFlags;
        _chapterEntrance = chapterEntrance;
      });
    }
  }

  void _autoTick(Duration elapsed) {
    final previous = _autoLast;
    _autoLast = elapsed;
    if (previous == null ||
        !_ready ||
        _restoring ||
        !_listeningScrollSceneActive) {
      return;
    }
    if (_readium != null) {
      if (_nativeAutoBusy) return;
      final dt = ((elapsed - previous).inMicroseconds / 1000000).clamp(
        0.0,
        .05,
      );
      if (_readium!.atBookEnd) {
        _stopAutoScroll(showControls: true);
        return;
      }
      _nativeAutoBusy = true;
      final work = _readium!.atResourceEnd
          ? _readium!.pageBy(1)
          : _readium!.scrollBy(dt * _readerPreferences.autoScrollSpeed);
      unawaited(work.whenComplete(() => _nativeAutoBusy = false));
      return;
    }
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - .5) {
      if (_chapter + 1 < _sourceBook.chapters.length) {
        if (_readerPreferences.chapterEntrance) {
          _go(_chapter + 1, prepared: _cachedDisplay(_chapter + 1));
        } else {
          _scrollStream.prepareAdjacent();
        }
      } else {
        _stopAutoScroll(showControls: true);
      }
      return;
    }
    final dt = ((elapsed - previous).inMicroseconds / 1000000).clamp(0.0, .05);
    _scroll.jumpTo(
      (position.pixels + dt * _readerPreferences.autoScrollSpeed).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void _scheduleAutoPage() {
    _autoPageTimer?.cancel();
    _autoPageTimer = null;
    if (!_autoRunning ||
        !_paginated ||
        !_ready ||
        _restoring ||
        (_readium == null && !_paged.ready)) {
      return;
    }
    // A stationary page needs no vsync callbacks. Wake once at the requested
    // interval; only the existing page-turn animation drives display frames.
    _autoPageTimer = Timer(
      Duration(
        microseconds: (600000000 / _readerPreferences.autoScrollSpeed).round(),
      ),
      () {
        _autoPageTimer = null;
        if (!_autoRunning || !mounted) return;
        if (!_listeningScrollSceneActive) {
          _stopAutoScroll();
          return;
        }
        if (!_ready || _restoring) return;
        if (_readium != null) {
          if (_readium!.atBookEnd) {
            _stopAutoScroll(showControls: true);
          } else {
            unawaited(_readium!.pageBy(1).then((_) => _scheduleAutoPage()));
          }
          return;
        }
        if (!_paged.ready) return;
        if (_paged.pageBy(1)) {
          _scheduleAutoPage();
        } else if (_chapter + 1 < _sourceBook.chapters.length) {
          // The new chapter schedules its own interval after layout/restoration.
          _go(_chapter + 1);
        } else {
          _stopAutoScroll(showControls: true);
        }
      },
    );
  }

  void _startAutoScroll() {
    if (!_ready) return;
    _suspendListeningFollow();
    unawaited(_listening?.pause().catchError((Object _) {}));
    _autoRunning = true;
    if (_autoPaused) setState(() => _autoPaused = false);
    _autoLast = null;
    _showChrome(false);
    if (_paginated) {
      _scheduleAutoPage();
    } else if (!_autoScroll.isActive) {
      _autoScroll.start();
    }
  }

  void _stopAutoScroll({bool showControls = false}) {
    if (!_autoRunning) return;
    _autoRunning = false;
    _autoLast = null;
    _autoPageTimer?.cancel();
    _autoPageTimer = null;
    _autoScroll.stop();
    if (mounted && _autoPaused != showControls) {
      setState(() => _autoPaused = showControls);
    }
    _saveWhenIdle();
    if (showControls && mounted) _showChrome(true);
  }

  int _contentTapDirection(TapUpDetails details) {
    final prefs = _readerPreferences;
    if (!prefs.tapPaging) return 0;
    final x = details.localPosition.dx / MediaQuery.sizeOf(context).width;
    final y = details.localPosition.dy / MediaQuery.sizeOf(context).height;
    final direction = prefs.tapBothSidesNext
        ? (x < .28 || x > .72 ? 1 : 0)
        : switch (prefs.tapLayout) {
            ReaderTapLayout.standard =>
              x < .28
                  ? -1
                  : x > .72
                  ? 1
                  : 0,
            ReaderTapLayout.rightHand => x > .4 ? (y < .3 ? -1 : 1) : 0,
            ReaderTapLayout.leftHand => x < .6 ? (y < .3 ? -1 : 1) : 0,
          };
    return !prefs.tapBothSidesNext &&
            prefs.mode == ReaderMode.vertical &&
            prefs.tapLayout == ReaderTapLayout.standard
        ? -direction
        : direction;
  }

  VoidCallback? _previewContentTap(TapUpDetails details) {
    final listening = _listening?.snapshot.value;
    if (!_ready ||
        _toolsOpen ||
        _catalogueOpen ||
        _findOpen ||
        _selection.value ||
        _autoRunning ||
        listening?.active != true ||
        listening?.novel?.id != widget.novel.id ||
        _contentTapDirection(details) != 0) {
      return null;
    }
    final original = _chromeTarget;
    // A listening double tap holds the normal single-tap arena. Give only the
    // reversible centre chrome immediate feedback; commit/haptics remain with
    // the original winner. No source position or page is changed here.
    _animateChrome(!original);
    return () {
      if (mounted && _chromeTarget == original) _animateChrome(original);
    };
  }

  void _contentTap(TapUpDetails details) {
    _cancelExitRequest();
    if (_selection.value) {
      AppHaptics.play(context, HapticCue.selection);
      _clearReaderSelection();
      return;
    }
    if (_autoRunning) {
      AppHaptics.play(context, HapticCue.action);
      _stopAutoScroll(showControls: true);
      return;
    }
    final direction = _contentTapDirection(details);
    if (direction != 0) {
      _pageBy(direction);
      return;
    }
    _toggleChrome();
  }

  @override
  void initState() {
    super.initState();
    _paper = _readerPreferences.paper;
    _readingActivity = ReadingActivitySession(
      store: widget.state.readingActivity,
      bookId: widget.novel.id,
    );
    _verifiedReading = VerifiedReadingSession(
      store: widget.state.readingMoments,
      bookId: widget.novel.id,
      elapsed: widget.verifiedReadingElapsed,
    );
    _selection.addListener(_syncReadingActivity);
    _activityAttached = true;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _activityForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _releaseReadingPosition = widget.state.holdReadingPosition(widget.novel.id);
    _hideSystemStatus = _readerPreferences.hideSystemStatus;
    _showStatusInfo = _readerPreferences.showStatusInfo;
    _footerFlags =
        (_readerPreferences.showChapterInfo ? 1 : 0) |
        (_readerPreferences.showReadingProgress ? 2 : 0);
    _readerMode = _readerPreferences.mode;
    _chapterEntrance = _readerPreferences.chapterEntrance;
    _chromeTarget = widget.state.readerChromeVisible;
    widget.state.readerSettingsChanges.addListener(_paperChanged);
    widget.state.illustrationChanges.addListener(_illustrationLayoutChanged);
    _autoScroll = createTicker(_autoTick);
    _resumeArticle = AnimationController(
      vsync: this, value: 1, duration: const Duration(milliseconds: 500),
    );
    _chapterReveal = AnimationController(
      vsync: this,
      duration: NovelMotion.enter,
      value: 1,
    );
    _chrome = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      reverseDuration: NovelMotion.exit,
      value: _chromeTarget ? 1 : 0,
    );
    WidgetsBinding.instance.addObserver(this);
    final saved =
        widget.initialBookmark?.position ??
        widget.initialPosition ??
        (widget.fromBeginning ? null : widget.state.positionFor(widget.novel.id));
    _bookmarkLandingPending = widget.initialBookmark != null;
    if (widget.initialBookmark != null || widget.initialPosition != null) {
      final target = saved == null
          ? null
          : widget.state.chapterForPosition(_sourceBook, saved);
      if (target != null) _chapter = target;
    }
    if (saved != null &&
        _sourceBook.chapters.isNotEmpty &&
        (saved.chapterId > 0
            ? saved.chapterId == _sourceBook.chapters[_chapter].id
            : saved.chapter == _chapter)) {
      _restorePending = _readerPosition(saved);
      _restoreAlignStart = _alignIosResumeStart(saved);
    }
    final source = widget.repository;
    if ((LocalPlatform.android || LocalPlatform.ios) &&
        source is OfflineNovelRepository &&
        source.local?.isReadiumEpub(widget.novel.id) == true) {
      _readium = ReadiumReaderBridge(
        book: _sourceBook,
        books: source.local!,
        initialChapter: _chapter,
        fromBeginning: widget.fromBeginning,
        restoreLocator:
            !widget.fromBeginning && widget.initialBookmark == null &&
            widget.initialPosition == null,
        coverInitialEntry: LocalPlatform.android ||
            (widget.animateEntry && !widget.state.reduceMotion &&
                _readerPreferences.pageEffect != ReaderPageEffect.none),
        chromeVisible: _chromeTarget,
        onLocation: _nativeLocation,
        onPage: _pageBy,
        onAction: _nativeAction,
        onAnnotation: _nativeOpenAnnotation,
        onSelection: _nativeSelected,
        onSelectionEnd: _nativeSelectionEnded,
        onTap: (point) {
          final box = context.findRenderObject() as RenderBox?;
          _contentTap(
            TapUpDetails(
              globalPosition: point,
              localPosition: box?.globalToLocal(point) ?? point,
              kind: PointerDeviceKind.touch,
            ),
          );
        },
        onUserNavigation: () {
          _stopAutoScroll();
          _suspendListeningFollow();
        },
        onPageTurn: () {
          if (mounted) AppHaptics.play(context, HapticCue.pageTurn);
        },
      )..addListener(_nativeChanged);
      _readium!.controls.addListener(_syncNativeChrome);
      _chrome.addStatusListener(_nativeChromeMotionChanged);
      unawaited(_bookFontReady);
    }
  }

  @override
  void didUpdateWidget(covariant ReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _readingActivity.dispose();
      _verifiedReading.dispose();
      _readingActivity = ReadingActivitySession(
        store: widget.state.readingActivity,
        bookId: widget.novel.id,
      );
      _verifiedReading = VerifiedReadingSession(
        store: widget.state.readingMoments,
        bookId: widget.novel.id,
        elapsed: widget.verifiedReadingElapsed,
      );
      _syncReadingActivity();
      _releaseReadingPosition();
      _releaseReadingPosition = widget.state.holdReadingPosition(
        widget.novel.id,
      );
      oldWidget.state.readerSettingsChanges.removeListener(_paperChanged);
      oldWidget.state.illustrationChanges.removeListener(
        _illustrationLayoutChanged,
      );
      widget.state.readerSettingsChanges.addListener(_paperChanged);
      widget.state.illustrationChanges.addListener(_illustrationLayoutChanged);
      _paper = _readerPreferences.paper;
      _hideSystemStatus = _readerPreferences.hideSystemStatus;
      _showStatusInfo = _readerPreferences.showStatusInfo;
      _footerFlags =
          (_readerPreferences.showChapterInfo ? 1 : 0) |
          (_readerPreferences.showReadingProgress ? 2 : 0);
    }
  }

  @override
  void deactivate() {
    _readingActivity.setActive(false);
    _verifiedReading.setActive(false);
    _activityAttached = false;
    _pageAdvanceOrigin = null;
    _scrollAdvanceOrigin = null;
    // The Scrollable child detaches its controller before this State's dispose.
    // Capture while it is still attached, also when idle-save is pending.
    _idleSave?.cancel();
    _followTicket++;
    _followScroll.cancel();
    _savePosition(notify: false, finalSave: true);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _activityAttached = true;
    _syncReadingActivity();
  }

  @override
  void dispose() {
    _nativeImageTimer?.cancel();
    _nativeEntryRoute?.removeStatusListener(_nativeEntryRouteStatus);
    _nativeImages?.clearMemory();
    _readium?.removeListener(_nativeChanged);
    _readium?.controls.removeListener(_syncNativeChrome);
    _chrome.removeStatusListener(_nativeChromeMotionChanged);
    _readium?.dispose();

    widget.state.illustrationChanges.removeListener(_illustrationLayoutChanged);
    _selection.removeListener(_syncReadingActivity);
    _readingActivity.dispose();
    _verifiedReading.dispose();
    _cancelChromeProgress();
    _chromeSourceProgress.dispose();
    _releaseHandoffTarget?.call();
    _releaseReadingPosition();
    _dismissChromeHint?.call();
    _releaseFeedbackHeader?.call();
    widget.state.readerSettingsChanges.removeListener(_paperChanged);
    _idleSave?.cancel();
    _savePosition(notify: false, finalSave: true);
    _highlightTimer?.cancel();
    _findMatch.dispose();
    _bookmarkLandingTimer?.cancel();
    _bookmarkLanding.dispose();
    _selection.dispose();
    _nativeSelection.dispose();
    _verticalGlyphs.dispose();
    _listening?.snapshot.removeListener(_listeningChanged);
    _listening?.progress.removeListener(_listeningProgressChanged);
    _followPrompt.dispose();
    _followTicket++;
    _followScroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _resumeArticle.dispose();
    _chapterReveal.dispose();
    _pendingChapter.dispose();
    _chrome.dispose();
    _autoScroll.dispose();
    _autoPageTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _activityRouteCurrent = ModalRoute.isCurrentOf(context) != false;
    if (_activityRouteCurrent) _readium?.activate();
    _syncReadingActivity();
    _releaseFeedbackHeader ??= bindNovelFeedbackHeader(context, _chrome);
    final handoff = ReaderHandoffScope.maybeOf(context);
    if (handoff != _handoffNavigation) {
      _releaseHandoffTarget?.call();
      _handoffNavigation = handoff;
      _releaseHandoffTarget = handoff?.register(context, widget.novel.id, (
        position,
        locator,
      ) {
        if (!mounted) return;
        _stopAutoScroll();
        _cancelExitRequest();
        final chapter = widget.state.chapterForPosition(_sourceBook, position);
        if (chapter != null) _go(chapter, position: position, handoffLocator: locator);
      });
    }
    _scheduleChromeHint();
    final region = chineseLocale(
      Localizations.maybeLocaleOf(context),
    ).countryCode;
    if (_readerRegion == null) {
      // Resolve inherited locale before creating the first display/cache spec.
      _readerRegion = region;
      _content = _loadContent();
    } else if (_readerRegion != region) {
      final position = _currentPosition();
      if (position != null) _prepareRestore(position);
      _readerRegion = region;
      _content = _loadContent();
    }
    _readerRegion = region;
    final listening = ListeningScope.maybeOf(context);
    if (listening != _listening) {
      _listening?.snapshot.removeListener(_listeningChanged);
      _listening?.progress.removeListener(_listeningProgressChanged);
      _listening = listening;
      listening?.snapshot.addListener(_listeningChanged);
      listening?.progress.addListener(_listeningProgressChanged);
      _listeningTarget = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _listeningChanged();
      });
    } else if (listening != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _listeningChanged();
      });
    }
    if (!_ready || _restoring || _layoutWidth <= 0) return;
    final media = MediaQuery.of(context);
    final scale = media.textScaler.scale(_fontSize) / _fontSize;
    if ((media.size.width - _layoutWidth).abs() >= 1 ||
        (scale - _layoutTextScale).abs() >= .01 ||
        _layoutTypeface != _readerFontId) {
      final position = _currentPosition();
      if (position != null) _prepareRestore(position);
    }
  }

  Future<void> _listen() async {
    if (_listening != null) {
      await _settings(scope: ReaderToolsScope.listening, fromDock: false);
    }
  }

  Future<void> _openListeningReader(ListeningReaderTarget target) async {
    if (!mounted) return;
    if (target.novel.id == widget.novel.id) {
      final chapter = widget.state.chapterForPosition(
        _sourceBook,
        target.position,
      );
      if (chapter == null) {
        showNovelFeedback(context, '正在听的章节暂未就绪，请稍后重试');
        return;
      }
      _stopAutoScroll();
      _go(chapter, position: target.position, listeningFollow: true);
    } else {
      await pushNovelPage<void>(
        context,
        ReaderPage(
          novel: target.novel,
          state: widget.state,
          repository: widget.repository,
          initialChapter: target.position.chapter,
          initialPosition: target.position,
        ),
        reduceMotion: widget.state.reduceMotion,
      );
    }
  }

  void _suspendListeningFollow({bool userDrag = false}) {
    final listening = _listening;
    _followTicket++;
    _followScroll.cancel(userDrag: userDrag);
    if (listening != null &&
        listening.snapshot.value.active &&
        listening.snapshot.value.novel?.id == widget.novel.id &&
        listening.snapshot.value.follow) {
      _followLocallyPaused = true;
      _followPrompt.value = listening.snapshot.value.current != null;
      unawaited(listening.setFollow(false).catchError((Object _) {}));
    }
  }

  void _listeningProgressChanged() {
    final listeningState = _listening?.snapshot.value;
    final clip = listeningState?.current;
    if (listeningState != null &&
        clip != null &&
        listeningState.novel?.id == widget.novel.id) {
      _verifiedReading.playbackProgress(
        segment: (listeningState.chapter, clip.paragraph, clip.start),
        position: _listening!.progress.value.position,
        speed: listeningState.speed,
        playing:
            listeningState.playing && !_listening!.seeking && _verifiedEligible,
      );
    }
    if (!_paginated || !_listeningScrollSceneActive) return;
    final state = _listening?.snapshot.value;
    final current = state?.current;
    if (state == null ||
        !state.active ||
        !state.follow ||
        _followLocallyPaused ||
        state.novel?.id != widget.novel.id ||
        current == null ||
        _listening!.seeking ||
        state.phase == ListeningPhase.preparing) {
      return;
    }
    final anchor = ReaderTextAnchor(
      current.paragraph,
      readerListeningOffset(current, _listening!.progress.value),
    );
    // Most audio ticks stay on the current spread. They must not rebuild the
    // page or restart its existing turn animation.
    final chapter = _readerChapterFor(state.novel!, state.chapter);
    if (chapter == null) return;
    if (_chapter == chapter && _paged.isRevealed(anchor)) return;
    _listeningChanged();
  }

  void _listeningChanged() {
    final state = _listening?.snapshot.value;
    if (state?.playing != true) {
      _verifiedReading.playbackProgress(
        segment: 0,
        position: Duration.zero,
        playing: false,
      );
    }
    final current = state?.current;
    if (state?.error == null) _listeningError = null;
    if (mounted &&
        state?.novel?.id == widget.novel.id &&
        state?.error != null &&
        state!.error != _listeningError) {
      final error = _listeningError = state.error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            ModalRoute.of(context)?.isCurrent != false &&
            _listening?.snapshot.value.error == error) {
          showNovelFeedback(
            context,
            error!,
            actionLabel: '听书',
            action: _listen,
          );
        }
      });
    }
    if (state == null || !state.active || !state.follow) {
      _followLocallyPaused = false;
    }
    _followPrompt.value =
        state != null &&
        state.active &&
        state.novel?.id == widget.novel.id &&
        current != null &&
        (!state.follow || _followLocallyPaused);
    if (state == null ||
        !state.active ||
        state.novel?.id != widget.novel.id ||
        !_listeningScrollSceneActive) {
      _listeningTarget = null;
      _followTicket++;
      _followScroll.cancel();
      if (_readium != null)
        unawaited(_readium!.decorations('wenku-listening', []));
      return;
    }
    if (!state.follow || _followLocallyPaused || current == null) {
      _listeningTarget = null;
      if (_followAutomatic) {
        _followTicket++;
        _followScroll.cancel();
        _followAutomatic = false;
      }
      return;
    }
    final chapter = _readerChapterFor(state.novel!, state.chapter);
    if (chapter == null) {
      _listeningTarget = null;
      _followTicket++;
      _followScroll.cancel();
      return;
    }
    final start =
        _paginated &&
            (state.phase != ListeningPhase.preparing || _listening!.seeking)
        ? readerListeningOffset(current, _listening!.progress.value)
        : current.start;
    final target = (widget.novel.id, chapter, current.paragraph, start);
    if (_listeningTarget == target) return;
    _listeningTarget = target;
    if (chapter != _chapter) _go(chapter, listeningFollow: true);
    _revealListeningFragment(
      chapter,
      current.paragraph,
      start,
      current.end,
      automatic: true,
    );
  }

  bool get _listeningScrollSceneActive =>
      mounted &&
      !_toolsOpen &&
      !_catalogueOpen &&
      !_findOpen &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed) &&
      ModalRoute.of(context)?.isCurrent != false;

  Future<void> _enableListeningFollow() async {
    _contentTapSurface.commitPreview();
    final listening = _listening;
    final state = listening?.snapshot.value;
    if (_enablingFollow ||
        listening == null ||
        state?.active != true ||
        state?.novel?.id != widget.novel.id ||
        state?.current == null) {
      return;
    }
    _enablingFollow = true;
    _stopAutoScroll();
    _clearReaderSelection();
    try {
      await listening.setFollow(true);
      if (!mounted) return;
      _followLocallyPaused = false;
      _listeningTarget = null;
      _listeningChanged();
    } catch (_) {
      if (mounted) showNovelFeedback(context, '跟随设置保存失败，请重试');
    } finally {
      _enablingFollow = false;
    }
  }

  void _revealListeningFragment(
    int chapter,
    int paragraph,
    int start,
    int end, {
    required bool automatic,
  }) {
    if (_readium != null) {
      unawaited(
        _prepareContent(chapter).then<void>((content) async {
          if (!mounted ||
              paragraph >= content.paragraphs.length ||
              (automatic &&
                  (_listening?.snapshot.value.follow != true ||
                      _followLocallyPaused)))
            return;
          final text = content.paragraphs[paragraph];
          final first = start.clamp(0, text.length),
              last = end.clamp(0, text.length);
          final spoken = text.substring(first, last);
          final before = text.substring(math.max(0, first - 100), first);
          final after = text.substring(last, math.min(text.length, last + 100));
          final mark = _readium!.mark(
            id: 'spoken',
            chapter: chapter,
            text: spoken,
            before: before,
            after: after,
          );
          await _readium!.decorations('wenku-listening', [
            if (mark != null) mark,
          ]);
          await _readium!.go(
            chapter,
            text: spoken,
            before: before,
            after: after,
          );
        }),
      );
      return;
    }
    final ticket = ++_followTicket;
    _followAutomatic = automatic;
    _followScroll.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      bool allowed() =>
          _listeningScrollSceneActive &&
          ticket == _followTicket &&
          _chapter == chapter &&
          _listening?.snapshot.value.active == true &&
          _listening?.snapshot.value.novel?.id == widget.novel.id &&
          (!automatic ||
              (_listening?.snapshot.value.follow == true &&
                  !_followLocallyPaused));
      if (!allowed()) return;
      try {
        if (_paginated) {
          if (allowed() && _paged.ready) {
            final anchor = ReaderTextAnchor(paragraph, start);
            if (!_paged.isRevealed(anchor)) _paged.reveal(anchor);
          }
          return;
        }
        await _followScroll.reveal(
          allowed: allowed,
          reduceMotion:
              widget.state.reduceMotion ||
              MediaQuery.disableAnimationsOf(context),
          target: () =>
              !_ready ||
                  _restoring ||
                  _restorePending != null ||
                  !_scroll.hasClients
              ? null
              : _paragraphRegistry.speechTarget(
                  paragraph,
                  start,
                  end,
                  _readingInset,
                  viewportBottom:
                      _scroll.position.viewportDimension -
                      MediaQuery.paddingOf(context).bottom -
                      116,
                  trailingSpace: 12,
                ),
        );
      } finally {
        if (ticket == _followTicket) _followAutomatic = false;
      }
    });
    // Adding a post-frame callback alone does not request a frame. In a static
    // chapter or after resuming, explicitly wake the one requested landing.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _doubleTapListeningParagraph(
    int paragraph, {
    int? sourceChapter,
  }) async {
    final listening = _listening;
    if (listening == null) return;
    final state = listening.snapshot.value;
    final chapter = sourceChapter ?? _chapter;
    final listeningChapter = state.novel == null
        ? null
        : _readerChapterFor(state.novel!, state.chapter);
    final other =
        state.active &&
        state.novel?.id == widget.novel.id &&
        (listeningChapter != chapter || state.current?.paragraph != paragraph);
    final action = listening.paragraphDoubleTap(
      novelId: widget.novel.id,
      chapter: chapter,
      paragraph: paragraph,
      source: _sourceBook,
    );
    // An explicit double-tap is a one-off soft landing even after a manual
    // scroll suspended following. It never flips the user's follow preference.
    if (other &&
        (!state.follow || _followLocallyPaused) &&
        _currentContent != null &&
        chapter == _chapter) {
      final text = _currentContent!.paragraphs[paragraph];
      _revealListeningFragment(
        _chapter,
        paragraph,
        0,
        text.length.clamp(0, 240),
        automatic: false,
      );
    }
    await action;
  }

  void _go(
    int index, {
    ReadingPosition? position,
    Map<String, dynamic>? handoffLocator,
    bool highlightBookmark = false,
    ReaderMatch? findMatch,
    bool listeningFollow = false,
    _PreparedReaderChapter? prepared,
    int turnDirection = 0,
    bool animateNativeJump = false,
  }) {
    if (index < 0 || index >= _sourceBook.chapters.length) {
      return;
    }
    if (_readium != null) {
      if (!_nativeLocationChanging) {
        final nativeTicket = ++_chapterSwitchTicket;
        final motion = !widget.state.reduceMotion && !MediaQuery.disableAnimationsOf(context);
        final chapterEntrance = motion && index != _chapter && _readerPreferences.chapterEntrance;
        unawaited(
          _prepareContent(index)
              .then<void>((content) async {
                if (!mounted || nativeTicket != _chapterSwitchTicket) return;
                final paragraph = position?.paragraphIndex;
                String? text;
                if (paragraph != null &&
                    paragraph >= 0 &&
                    paragraph < content.paragraphs.length) {
                  final body = content.paragraphs[paragraph];
                  final start = (position?.textOffset ?? 0).clamp(
                    0,
                    body.length,
                  );
                  text = body.substring(
                    start,
                    (start + 200).clamp(start, body.length),
                  );
                }
                await _readium!.go(
                  index,
                  progression: position?.fraction,
                  text: text,
                  handoffLocator: handoffLocator,
                  animated: animateNativeJump && motion,
                  chapterEntrance: chapterEntrance,
                );
              })
              .catchError((Object _) {}),
        );
      }
      _chapter = index;
      _ready = false;
      _currentContent = null;
      _unfilteredContent = null;
      _restoring = false;
      _restorePending = null;
      _content = _loadContent(prepared: prepared, findMatch: findMatch);
      unawaited(
        _content.then((_) {
          if (mounted) {
            _ready = _readium!.ready;
            setState(() {});
          }
        }),
      );
      setState(() {});
      return;
    }
    if (index != _chapter &&
        prepared == null &&
        (!_readerPreferences.chapterEntrance || turnDirection != 0) &&
        _currentContent != null) {
      if (_pendingChapter.value == index) return;
      unawaited(
        _stageChapter(
          index,
          position: position,
          highlightBookmark: highlightBookmark,
          findMatch: findMatch,
          listeningFollow: listeningFollow,
          turnDirection: turnDirection,
        ),
      );
      return;
    }
    _chapterSwitchTicket++;
    _pendingChapter.value = null;
    _clearReaderSelection();
    if (!listeningFollow) _suspendListeningFollow();
    _clearBookmarkLanding();
    _bookmarkLandingPending = highlightBookmark;
    if (highlightBookmark) {
      _highlightTimer?.cancel();
      _findMatch.value = null;
    }
    if (index == _chapter) {
      if (position == null) return;
      _prepareRestore(position);
      setState(() {});
      return;
    }
    if (_chromeProgressActive) {
      _chromeProgressActive = false;
      _typographyPreviewing = false;
      _cancelChromeProgress();
    }
    _idleSave?.cancel();
    _savePosition(notify: false);
    _cancelExitRequest();
    _highlightTimer?.cancel();
    _findMatch.value = null;
    _currentContent = null;
    _unfilteredContent = null;
    _illustrationsRefreshing = false;
    _autoPageTimer?.cancel();
    _autoPageTimer = null;
    _autoScroll.stop();
    _autoLast = null;
    _ready = false;
    _restorePending = position;
    _restoreAlignStart = _alignIosResumeStart(position);
    _restoreQueued = false;
    _restoring = false;
    _restoreTicket++;
    setState(() {
      _chapterTurnDirection = turnDirection;
      _chapter = index;
      _content = _loadContent(prepared: prepared, findMatch: findMatch);
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _stageChapter(
    int index, {
    ReadingPosition? position,
    bool highlightBookmark = false,
    ReaderMatch? findMatch,
    bool listeningFollow = false,
    int turnDirection = 0,
  }) async {
    final ticket = ++_chapterSwitchTicket, generation = _contentGeneration;
    _pendingChapter.value = index;
    final hint = isLocalBook(widget.novel.id)
        ? Timer(const Duration(milliseconds: 500), () {
            if (mounted && ticket == _chapterSwitchTicket) {
              showNovelFeedback(context, '正在准备章节，当前正文仍可阅读');
            }
          })
        : null;
    try {
      final prepared = await _prepareDisplayContent(index);
      if (!mounted ||
          ticket != _chapterSwitchTicket ||
          generation != _contentGeneration) {
        return;
      }
      _go(
        index,
        prepared: prepared,
        position: position,
        highlightBookmark: highlightBookmark,
        findMatch: findMatch,
        listeningFollow: listeningFollow,
        turnDirection: turnDirection,
      );
    } catch (error) {
      if (!mounted || ticket != _chapterSwitchTicket) return;
      _showChrome(true);
      showNovelFeedback(context, '章节未能载入，当前正文已保留，请重试');
    } finally {
      hint?.cancel();
      if (mounted && ticket == _chapterSwitchTicket) _pendingChapter.value = null;
    }
  }

  Future<_PreparedReaderChapter> _prepareDisplayContent(
    int index, {
    bool refresh = false,
  }) {
    final spec = _displaySpec;
    if (!refresh) {
      if (_cachedDisplay(index) case final cached?) return Future.value(cached);
      if (_displayLoads[index] case (
        spec: final key,
        request: final request,
      ) when key == spec) {
        return request;
      }
    }
    final region = _readerRegion ?? 'CN';
    final hidden = widget.state.hiddenReaderLanguagesFor(widget.novel.id);
    final only = widget.state.onlyReaderLanguageFor(widget.novel.id);
    late final Future<_PreparedReaderChapter> request;
    request = () async {
      try {
        final source = await _prepareContent(index, refresh: refresh);
        await _bookFontReady;
        final placed = placeIllustrations(
          await _automaticIllustrations(source, index),
          widget.state.illustrationsFor(
            widget.novel.id,
            chapterId: _sourceBook.chapters[index].id,
          ),
        );
        final localized = await placed.localizedAsync(Locale('zh', region));
        final result = (
          unfiltered: localized,
          content: localized.withHiddenLanguages(hidden, onlyLanguage: only),
        );
        if (mounted &&
            spec == _displaySpec &&
            (index - _chapter).abs() <= 1 &&
            identical(_displayLoads[index]?.request, request)) {
          _preparedDisplay[index] = (spec: spec, chapter: result);
        }
        return result;
      } finally {
        if (identical(_displayLoads[index]?.request, request)) {
          _displayLoads.remove(index);
        }
      }
    }();
    _displayLoads[index] = (spec: spec, request: request);
    return request;
  }

  Future<void> _catalogue() async {
    _cancelExitRequest();
    _clearReaderSelection();
    if (_catalogueOpen ||
        _toolsOpen ||
        _findOpen ||
        _sourceBook.chapters.isEmpty) {
      return;
    }
    _stopAutoScroll();
    _catalogueOpen = true;
    _followTicket++;
    _followScroll.cancel();
    try {
      final action = await showJellySheet<Object>(
        context: context,
        anchor: _readerDockAnchor,
        sourceContext: _chrome.value == 0
            ? null
            : _readerDockKey.currentContext,
        reduceMotion: widget.state.reduceMotion,
        surfaceWrapper: _readerSurface,
        builder: (context) => ReaderCatalogue(
          novel: _sourceBook,
          titleForChapter: _usesOnlineChapterTitles ? _chapterLabel : null,
          reduceMotion: widget.state.reduceMotion,
          currentChapter: _chapter,
          position: _currentPosition(),
          initialReversed: widget.state.readerPreferences.catalogueReversed,
          onOrderChanged: (reversed) => widget.state.setReaderPreferences(
            widget.state.readerPreferences.copyWith(
              catalogueReversed: reversed,
            ),
          ),
          cache: widget.repository is OfflineNovelRepository
              ? (widget.repository as OfflineNovelRepository).cache
              : null,
        ),
      );
      if (!mounted) return;
      if (action is int && action != _chapter) {
        _go(action, animateNativeJump: true);
      } else if (action is BookReadingTarget) {
        _openBookTarget(action, animated: true);
      }
    } finally {
      _catalogueOpen = false;
      _listeningTarget = null;
      _savePosition(notify: false);
      if (mounted) _listeningChanged();
    }
  }

  Future<({ReaderContent? content, Object? error})> _loadContent({
    bool refresh = false,
    _PreparedReaderChapter? prepared,
    ReaderMatch? findMatch,
  }) async {
    var index = _chapter;
    final source = _sourceBook;
    final sourceId = index >= 0 && index < source.chapters.length
        ? source.chapters[index].id
        : null;
    final generation = ++_contentGeneration;
    _illustrationsRefreshing = false;
    _chapterRevealPending = false;
    _chapterReveal.value = 1;
    // Picker results can arrive between frames. Carry expected request failure
    // as data, rather than an exceptional future awaiting the next UI listener.
    try {
      final directory = await _prepareReaderDirectory();
      if (!mounted || generation != _contentGeneration) {
        return (content: null, error: null);
      }
      if (!identical(directory, _sourceBook)) {
        final mapped = sourceId == null
            ? 0
            : directory.chapters.indexWhere(
                (chapter) => chapter.id == sourceId,
              );
        if (mapped < 0) throw const FormatException('当前章节已不在目录中');
        _readerBook = directory;
        if (_readium != null) _readium!.book = directory;
        index = _chapter = mapped;
        _restorePending = _readerPosition(_restorePending);
        // These caches are indexed by the adopted directory, never by an
        // obsolete position in the pre-recovery chapter table.
        _preparedContent.clear();
        _automaticContent.clear();
        _contentLoads.clear();
        _preparedDisplay.clear();
        _displayLoads.clear();
        prepared = null;
        // The scaffold captures its chapter title outside FutureBuilder.
        // Publish the new table and index together before any new body paints.
        setState(() {});
      }
      final display =
          prepared ?? await _prepareDisplayContent(index, refresh: refresh);
      final content = display.content, localized = display.unfiltered;
      if (mounted && index == _chapter && generation == _contentGeneration) {
        _currentContent = content;
        _unfilteredContent = localized;
        if (_readium != null) {
          _ready = _readium!.ready;
          _restoreNativePosition();
          _syncReadingActivity();
          _scheduleAutoPage();
          setState(() {});
        }
        if (findMatch != null) _showFindMatch(findMatch);
        if (_readium == null) {
          if (_restorePending case final saved?) {
            _restorePending = _resolveContentPosition(saved);
          }
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && generation == _contentGeneration) {
            _listeningTarget = null;
            _listeningChanged();
            if (!_paginated && _scroll.hasClients) {
              final fraction = _scrollSourceFraction(_scroll.offset);
              if (fraction != null) _reportChromeSourceProgress(fraction);
            }
            _deferContentWarmup(generation, content);
          }
        });
        final reduce =
            _readium != null || !_readerPreferences.chapterEntrance ||
            widget.state.reduceMotion ||
            MediaQuery.disableAnimationsOf(context);
        if (reduce) {
          _chapterReveal.value = 1;
        } else {
          _chapterRevealPending = true;
          _chapterReveal.value = 0;
        }
      }
      return (content: content, error: null);
    } catch (error) {
      if (mounted && generation == _contentGeneration) _showChrome(true);
      return (content: null, error: error);
    }
  }

  Future<ReaderContent> _prepareContent(int index, {bool refresh = false}) {
    if (!refresh) {
      if (_preparedContent[index] case final content?) {
        return Future.value(content);
      }
      if (_contentLoads[index] case final request?) return request;
    }
    late final Future<ReaderContent> request;
    request = () async {
      try {
        final content = await ReaderContent.parse(
          await _requestContent(index, refresh: refresh),
        );
        if (mounted &&
            (index - _chapter).abs() <= 1 &&
            identical(_contentLoads[index], request)) {
          _preparedContent[index] = content;
        }
        return content;
      } finally {
        if (identical(_contentLoads[index], request)) {
          _contentLoads.remove(index);
        }
      }
    }();
    _contentLoads[index] = request;
    return request;
  }

  void _prefetchAdjacent() {
    _automaticContent.removeWhere((index, _) => (index - _chapter).abs() > 1);
    _preparedContent.removeWhere((index, _) => (index - _chapter).abs() > 1);
    _preparedDisplay.removeWhere((index, _) => (index - _chapter).abs() > 1);
    // The continuous view owns its next/previous slots and inline retry state.
    if (!_paginated && !_readerPreferences.chapterEntrance) {
      _scrollStream.prepareAdjacent();
      return;
    }
    for (final index in [_chapter + 1, _chapter - 1]) {
      if (index < 0 || index >= _sourceBook.chapters.length) continue;
      if (widget.repository case final OfflineNovelRepository offline) {
        if (offline.offline &&
            !isLocalBook(widget.novel.id) &&
            offline.cache
                    .book(widget.novel.id)
                    ?.chapterBytes
                    .containsKey(_sourceBook.chapters[index].id) !=
                true) {
          continue;
        }
      }
      unawaited(
        _prepareDisplayContent(index).then<void>((_) {
          if (mounted &&
              _paginated &&
              (index - _chapter).abs() == 1 &&
              _cachedDisplay(index) != null) {
            setState(() {});
          }
        }, onError: (Object _) {}),
      );
    }
  }

  void _deferContentWarmup(int generation, ReaderContent content) {
    // Borrow frames already driven by the route/reveal. A blocked idle task
    // would continuously reschedule event-loop callbacks during animation;
    // this check never starts a ticker or requests another frame of its own.
    void afterFrame(Duration _) {
      if (!mounted || generation != _contentGeneration) return;
      final route = ModalRoute.of(context);
      final entering =
          route?.animation?.status == AnimationStatus.forward ||
          route?.animation?.status == AnimationStatus.reverse;
      final preparing =
          !_ready ||
          _restoring ||
          (_paginated
              ? !_paged.ready
              : _chapterRevealPending || _chapterReveal.isAnimating);
      if (entering || preparing) {
        WidgetsBinding.instance.addPostFrameCallback(afterFrame);
        return;
      }
      _prefetchAdjacent();
      if (content.paragraphs.any((p) => p.trim() == '[插图]') &&
          widget.repository is OfflineNovelRepository) {
        unawaited(_refreshIllustrations(automatic: true));
      }
    }

    WidgetsBinding.instance.addPostFrameCallback(afterFrame);
  }

  Future<ReaderContent> _automaticIllustrations(
    ReaderContent source,
    int chapter,
  ) async {
    if (isLocalBook(widget.novel.id)) return source;
    if (_automaticContent[chapter] case (
      final original,
      final effective,
    ) when identical(original, source)) {
      return effective;
    }
    final local = widget.repository is OfflineNovelRepository
        ? (widget.repository as OfflineNovelRepository).local
        : null;
    if (local == null || local.originals.isEmpty) return source;
    final title = seriesTitleKey(widget.novel.title),
        section = _sourceBook.chapters[chapter];
    final volume = inferLocalSeries(
      '${widget.novel.title} ${section.volumeTitle}',
    )?.number;
    final candidates = <(Novel, NovelChapter)>[];
    for (final book in local.originals) {
      final hint = local.seriesHint(book.id);
      if ((hint?.key ?? seriesTitleKey(book.title)) != title ||
          (volume != null && hint?.number != null && hint!.number != volume)) {
        continue;
      }
      if (book.author != '本地书籍' &&
          seriesTitleKey(book.author) != seriesTitleKey(widget.novel.author)) {
        continue;
      }
      for (final entry in book.chapters) {
        if (seriesTitleKey(entry.title) == seriesTitleKey(section.title)) {
          candidates.add((book, entry));
        }
      }
    }
    ReaderContent result = source;
    var matched = 0;
    // Ambiguous short chapter labels must not trigger a library-wide parse.
    if (candidates.length <= 4) {
      for (final (book, entry) in candidates) {
        try {
          final reference = await ReaderContent.parse(
            await local.chapterContent(book.id, entry),
          );
          final placed = autoIllustrationsFromReference(source, reference);
          if (!identical(placed, source)) {
            result = placed;
            matched++;
          }
        } catch (_) {
          /* A missing reference never blocks the original prose. */
        }
      }
    }
    if (matched != 1) result = source;
    _automaticContent[chapter] = (source, result);
    return result;
  }

  void _continueChapter(int direction) {
    if (!_ready ||
        _restoring ||
        _boundaryQueued ||
        _toolsOpen ||
        _catalogueOpen ||
        _findOpen) {
      return;
    }
    final target = _chapter + direction;
    if (target < 0 || target >= _sourceBook.chapters.length) {
      if (direction > 0) unawaited(_completeReadingAtEnd());
      AppHaptics.play(context, HapticCue.boundary);
      return;
    }
    _verifiedReading.advance();
    AppHaptics.play(context, HapticCue.pageTurn);
    final generation = _contentGeneration;
    _boundaryQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _boundaryQueued = false;
      if (!mounted || generation != _contentGeneration) return;
      _go(
        target,
        turnDirection: _paginated ? direction : 0,
        position: _boundaryPosition(target, direction),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  ReadingPosition? _boundaryPosition(int target, int direction) => direction < 0
      ? ReadingPosition(
          chapter: target,
          chapterId: _sourceBook.chapters[target].id,
          offset: 0,
          fraction: 1,
          fontSize: _fontSize,
          width: 0,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        )
      : null;

  void _adoptPagedChapter(int direction) {
    final target = _chapter + direction;
    if (!mounted || target < 0 || target >= _sourceBook.chapters.length) {
      return;
    }
    if (_pageAdvanceOrigin != null) {
      _pageAdvanceOrigin = null;
      _verifiedReading.advance();
    }
    _go(
      target,
      prepared: _cachedDisplay(target),
      position: _boundaryPosition(target, direction),
    );
  }

  double get _scrollChapterOrigin => _scrollStream.originOf(_chapter);
  double get _scrollChapterExtent =>
      _scrollStream.extentOf(_chapter) ??
      (_scroll.hasClients
          ? _scroll.position.maxScrollExtent +
                _scroll.position.viewportDimension
          : 0);
  double get _scrollSeekMaximum => math.max(
    0.0,
    _scrollChapterExtent -
        (_scroll.hasClients ? _scroll.position.viewportDimension : 0),
  );
  double get _scrollChapterMaximum =>
      !_readerPreferences.chapterEntrance &&
          _chapter + 1 < _sourceBook.chapters.length
      ? _scrollChapterExtent
      : _scrollSeekMaximum;

  void _adoptScrollChapter(int index, _PreparedReaderChapter prepared) {
    if (!mounted || _chapter == index || _restoring) return;
    _idleSave?.cancel();
    _chapterSwitchTicket++;
    _pendingChapter.value = null;
    _paragraphWidgets.removeWhere((key, _) => (key.$1 - index).abs() > 1);
    _clearBookmarkLanding();
    _highlightTimer?.cancel();
    _findMatch.value = null;
    // Natural scrolling changes the source owner, not the viewport, activity,
    // content generation or entrance animation. The same finger/fling carries
    // straight through the next chapter.
    setState(() {
      _chapter = index;
      _currentContent = prepared.content;
      _unfilteredContent = prepared.unfiltered;
      _content = Future.value((content: prepared.content, error: null));
      _paragraphCount = prepared.content.paragraphs.length;
    });
    _prefetchAdjacent();
    _saveWhenIdle();
  }

  void _showChrome(bool visible, {bool userInitiated = false}) {
    if (visible) {
      _dismissChromeHint?.call();
      _dismissChromeHint = null;
    }
    final changed = _chromeTarget != visible;
    if (changed) {
      if (visible && userInitiated) AppHaptics.readerMenuOpened(context);
      unawaited(
        widget.state.setReaderChromeVisible(visible).catchError((Object _) {
          if (mounted) showNovelFeedback(context, '控件显示偏好未保存，请重试');
        }),
      );
    }
    _chromeTarget = visible;
    if (_readium case final reader? when reader.controls.value != visible) {
      reader.controls.value = visible;
    }
    _animateChrome(visible);
  }

  void _animateChrome(bool visible) {
    if (widget.state.reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      _chrome.value = visible ? 1 : 0;
    } else if (visible) {
      _chrome.forward();
    } else {
      _chrome.reverse();
    }
  }

  void _nativeChromeMotionChanged(AnimationStatus status) {
    _readium?.turns.setChromeOpen(status != AnimationStatus.dismissed);
  }

  void _scheduleChromeHint() {
    if (!_ready ||
        _chromeTarget ||
        _chromeHintQueued ||
        widget.state.readerChromeHintSeen) {
      return;
    }
    _chromeHintQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      final animation = route?.animation;
      void show() {
        if (!mounted || !_ready || _chromeTarget || route?.isCurrent == false) {
          return;
        }
        _dismissChromeHint = showNovelFeedback(context, '点击屏幕显示控件');
        unawaited(
          widget.state.markReaderChromeHintSeen().catchError((Object _) {}),
        );
      }

      if (animation == null || animation.status == AnimationStatus.completed) {
        show();
      } else {
        void after(AnimationStatus status) {
          if (status == AnimationStatus.completed ||
              status == AnimationStatus.dismissed) {
            animation.removeStatusListener(after);
            if (status == AnimationStatus.completed) show();
          }
        }

        animation.addStatusListener(after);
      }
    });
  }

  void _revealChapter() {
    if (!_chapterRevealPending || !_ready || !_scroll.hasClients) return;
    _chapterRevealPending = false;
    // Reveal the restored viewport, not offscreen paragraphs at chapter start.
    // The anchor render objects remain outside the visual transform so saving,
    // typography changes and lazy restoration keep the same coordinates.
    final first =
        _paragraphRegistry.capture(_scroll.offset + _readingInset)?.index ?? 0;
    if (_chapterRevealFirst != first) {
      setState(() => _chapterRevealFirst = first);
    }
    if (!_readerPreferences.chapterEntrance ||
        widget.state.reduceMotion ||
        MediaQuery.disableAnimationsOf(context)) {
      _chapterReveal.value = 1;
    } else {
      _chapterReveal.forward(from: 0);
    }
  }

  void _toggleChrome() {
    if ((_readium?.canShowChrome ?? _ready) &&
        !_toolsOpen && !_catalogueOpen && !_findOpen) {
      if (_chromeTarget) AppHaptics.play(context, HapticCue.action);
      _showChrome(!_chromeTarget, userInitiated: true);
    }
  }

  void _pageBy(int direction) {
    if (_readium != null) {
      if (!_ready || _toolsOpen || _catalogueOpen || _findOpen || _noteOpen)
        return;
      _cancelExitRequest();
      if (_selection.value) {
        _clearReaderSelection();
        return;
      }
      _stopAutoScroll();
      _suspendListeningFollow();
      if (direction > 0 && _readium!.atBookEnd) {
        AppHaptics.play(context, HapticCue.boundary);
        showNovelFeedback(context, '已到书籍末页');
        unawaited(_completeReadingAtEnd(present: false));
      } else {
        unawaited(
          _readium!.pageBy(
            direction,
            animated:
                _readerPreferences.pageEffect != ReaderPageEffect.none &&
                !widget.state.reduceMotion &&
                !MediaQuery.disableAnimationsOf(context),
          ),
        );
      }
      return;
    }
    if (_pendingChapter.value != null && _pendingChapter.value != _chapter + direction) {
      _chapterSwitchTicket++;
      _pendingChapter.value = null;
    }
    _cancelExitRequest();
    if (!_ready || _toolsOpen || _catalogueOpen || _findOpen || _noteOpen) {
      return;
    }
    if (_selection.value) {
      AppHaptics.play(context, HapticCue.selection);
      _clearReaderSelection();
      return;
    }
    _stopAutoScroll();
    _suspendListeningFollow();
    if (_paginated) {
      if (!_paged.ready) return;
      _armPageAdvance();
      if (_paged.pageBy(direction)) {
        AppHaptics.play(context, HapticCue.pageTurn);
        return;
      }
      _continueChapter(direction);
      return;
    }
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (_readerPreferences.chapterEntrance &&
        (direction > 0
            ? position.pixels >= position.maxScrollExtent - .5
            : position.pixels <= position.minScrollExtent + .5)) {
      _continueChapter(direction);
      return;
    }
    _scrollStream.prepareAdjacent();
    final target =
        (position.pixels +
                direction *
                    (position.viewportDimension - _readingInset - 100).clamp(
                      80.0,
                      double.infinity,
                    ))
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target != position.pixels) {
      _verifiedReading.advance();
    } else if (direction > 0 && _chapter == _sourceBook.chapters.length - 1) {
      unawaited(_completeReadingAtEnd());
    }
    AppHaptics.play(
      context,
      target != position.pixels ? HapticCue.pageTurn : HapticCue.boundary,
    );
    if (widget.state.reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: NovelMotion.contact,
        curve: NovelMotion.ease,
      );
    }
  }

  Future<String> _requestContent(int index, {bool refresh = false}) async {
    if (_sourceBook.chapters.isEmpty) throw const FormatException('目录为空');
    if (widget.repository case final OfflineNovelRepository offline) {
      await offline.rememberDirectory(_sourceBook);
      if (refresh) {
        return offline.refreshChapterContent(
          widget.novel.id,
          _sourceBook.chapters[index],
        );
      }
    }
    return widget.repository.chapterContent(
      widget.novel.id,
      _sourceBook.chapters[index],
    );
  }

  Future<void> _refreshIllustrations({bool automatic = false}) async {
    if (_illustrationsRefreshing) return;
    final chapter = _chapter;
    final generation = _contentGeneration;
    setState(() => _illustrationsRefreshing = true);
    try {
      final body = automatic
          ? await (widget.repository as OfflineNovelRepository)
                .repairChapterIllustrations(
                  widget.novel.id,
                  _sourceBook.chapters[chapter],
                )
          : await _requestContent(chapter, refresh: true);
      if (body == null) return;
      final source = await ReaderContent.parse(body);
      if (!mounted || chapter != _chapter || generation != _contentGeneration) {
        return;
      }
      _preparedContent[chapter] = source;
      final placed = placeIllustrations(
        await _automaticIllustrations(source, chapter),
        widget.state.illustrationsFor(
          widget.novel.id,
          chapterId: _sourceBook.chapters[chapter].id,
        ),
      );
      final localized = await placed.localizedAsync(
        Locale('zh', _readerRegion ?? 'CN'),
      );
      final content = localized.withHiddenLanguages(
        widget.state.hiddenReaderLanguagesFor(widget.novel.id),
        onlyLanguage: widget.state.onlyReaderLanguageFor(widget.novel.id),
      );
      if (!mounted || chapter != _chapter || generation != _contentGeneration) {
        return;
      }
      final position = _currentPosition();
      if (position != null) _prepareRestore(position);
      setState(() {
        _currentContent = content;
        _unfilteredContent = localized;
        _preparedDisplay[chapter] = (
          spec: _displaySpec,
          chapter: (content: content, unfiltered: localized),
        );
        _content = Future.value((content: content, error: null));
      });
    } catch (_) {
      if (!automatic && mounted && chapter == _chapter) {
        showNovelFeedback(context, '插图暂未更新成功，正文已保留，可稍后重试');
      }
    } finally {
      if (mounted && generation == _contentGeneration) {
        setState(() => _illustrationsRefreshing = false);
      }
    }
  }

  Widget _paragraphContent(
    List<String> paragraphs,
    int index,
    TextStyle style, {
    bool fullPage = false,
    bool sizedImage = false,
    ReaderContent? content,
    int? sourceChapter,
  }) {
    final source = content ?? _currentContent;
    final chapter = sourceChapter ?? _chapter;
    void onNote(String id) =>
        _openEpubNote(id, content: source, sourceChapter: chapter);
    if (source?.formats[index]?.rule == true) {
      return const SizedBox(
        height: 24,
        child: Center(child: Divider(indent: 24, endIndent: 24)),
      );
    }
    final url = readerIllustrationUrl(paragraphs[index]);
    if (url != null) {
      final image = ReaderIllustration(
        url: url,
        fitPage: fullPage,
        alignment: switch (source?.formats[index]?.alignment) {
          'right' || 'end' => Alignment.topRight,
          'left' || 'start' => Alignment.topLeft,
          _ => Alignment.topCenter,
        },
        localLayout: LocalImageLayout.fromParagraph(paragraphs[index]),
        fontSize: MediaQuery.textScalerOf(context).scale(style.fontSize ?? 19),
        sizedFrame: sizedImage,
        onOpen: () => pushNovelPage<void>(
          context,
          _readerSurface(
            ReaderIllustrationGallery(
              urls: source!.illustrations,
              initialUrl: url,
            ),
          ),
          slot: ReaderIllustrationGallery,
          reduceMotion: widget.state.reduceMotion,
        ),
      );
      final placement = source?.placementIds[index];
      return placement == null
          ? image
          : GestureDetector(
              onLongPress: () {
                AppHaptics.play(context, HapticCue.longPress);
                _removePlacedIllustration(placement);
              },
              child: image,
            );
    }
    if (paragraphs[index].trim() == '[插图]') {
      return ReaderIllustrationFrame(
        fitPage: fullPage,
        child: _illustrationsRefreshing
            ? const LoadingSkeleton(
                layout: SkeletonLayout.cover,
                label: '正在补全插图',
              )
            : ContentPanel(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const ArchiveIcon(CupertinoIcons.photo),
                      const SizedBox(height: 10),
                      const AppText('暂未取得本章插图地址'),
                      GlassTextButton(
                        onPressed: () => _refreshIllustrationsFor(chapter),
                        child: const AppText('重试本章插图'),
                      ),
                    ],
                  ),
                ),
              ),
      );
    }
    final format = source?.formats[index];
    if (format?.writing == 'vertical') {
      return ReaderEmbeddedVertical(
        text: paragraphs[index],
        paragraph: index,
        chapter: chapter,
        format: format!,
        style: style,
        preferences: _readerPreferences,
        selection: _selection,
        onNote: onNote,
        annotationChanges: widget.state.underlineChanges,
        annotations: () =>
            _annotationTextMarks(chapter, index, 0, paragraphs[index].length),
      );
    }
    return ReaderSelectionFragment(
      controller: _selection,
      chapter: chapter,
      text: paragraphs[index],
      selectableOffset:
          _readerPreferences.indent && format?.allowsIndent != false
          ? readerIndentLength
          : 0,
      anchorForOffset: (offset) =>
          (paragraph: index, offset: offset.clamp(0, paragraphs[index].length)),
      child: ReaderHighlightText(
        text: paragraphs[index],
        index: index,
        chapter: chapter,
        match: _findMatch,
        underlineChanges: widget.state.underlineChanges,
        annotations: () =>
            _annotationTextMarks(chapter, index, 0, paragraphs[index].length),
        style: style,
        format: format,
        onNote: onNote,
        indent: _readerPreferences.indent && format?.allowsIndent != false,
        textAlign: _readerPreferences.justify
            ? TextAlign.justify
            : TextAlign.start,
      ),
    );
  }

  Future<void> _refreshIllustrationsFor(int chapter) async {
    if (chapter != _chapter) {
      _go(chapter, prepared: _scrollStream.dataFor(chapter));
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted && chapter == _chapter) await _refreshIllustrations();
  }

  Future<void> _openEpubNote(
    String id, {
    ReaderContent? content,
    int? sourceChapter,
  }) async {
    if (id.startsWith('epub-link:')) {
      final key = id.substring('epub-link:'.length);
      final local = widget.repository is OfflineNovelRepository
          ? (widget.repository as OfflineNovelRepository).local
          : null;
      final target =
          local?.navigationTarget(
            widget.novel.id,
            _sourceBook.chapters[sourceChapter ?? _chapter].id,
            key,
          ) ??
          _sourceBook.navigation?.targets[key];
      if (target != null) {
        AppHaptics.play(context, HapticCue.action);
        _openBookTarget(target);
      } else {
        showNovelFeedback(context, '原书链接的目标暂时无法定位', haptic: HapticCue.error);
      }
      return;
    }
    final note = (content ?? _currentContent)?.notes[id];
    if (note != null) await _showEpubNote([ReaderNotePart(note)]);
  }

  Future<void> _showEpubNote(
    List<ReaderNotePart> parts, {
    ReaderIllustrationCache? imageCache,
  }) async {
    if (parts.isEmpty || _noteOpen || _toolsOpen || _catalogueOpen || _findOpen) {
      return;
    }
    AppHaptics.play(context, HapticCue.action);
    _noteOpen = true;
    _clearReaderSelection();
    _stopAutoScroll();
    _followTicket++;
    _followScroll.cancel();
    try {
      await showReaderNote(
        context,
        parts,
        imageCache: imageCache,
        reduceMotion: widget.state.reduceMotion,
        surfaceWrapper: _readerSurface,
      );
    } finally {
      _noteOpen = false;
      _listeningTarget = null;
    }
  }

  void _openBookTarget(BookReadingTarget target, {bool animated = false}) {
    final index = _sourceBook.chapters.indexWhere(
      (c) => c.id == target.chapterId,
    );
    if (index < 0) return;
    _stopAutoScroll();
    if (_readium case final engine?) {
      final motion = !widget.state.reduceMotion && !MediaQuery.disableAnimationsOf(context);
      unawaited(
        engine
            .goTarget(target, animated: animated && motion,
              chapterEntrance: motion && _readerPreferences.chapterEntrance)
            .then((applied) {
              if (!applied && mounted) {
                _go(index, position: _bookTargetPosition(_sourceBook, target), animateNativeJump: animated);
              }
            })
            .catchError((Object _) {
              if (mounted) showNovelFeedback(context, '原书目录跳转失败，请重试');
            }),
      );
      return;
    }
    _go(index, position: _bookTargetPosition(_sourceBook, target));
  }

  @override
  void didChangeMetrics() {
    if (!mounted || !_ready || _restoring) return;
    final view = View.of(context);
    final width = view.physicalSize.width / view.devicePixelRatio;
    if ((width - _layoutWidth).abs() < 1) return;
    final position = _currentPosition();
    if (position != null) _prepareRestore(position);
  }

  @override
  void didChangeTextScaleFactor() {
    if (!mounted) return;
    final position = _currentPosition();
    if (position != null) _prepareRestore(position);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _activityForeground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _animateReadingReturn = true;
    }
    _syncReadingActivity();
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _stopAutoScroll();
      _idleSave?.cancel();
      _savePosition(notify: false);
    }
    _followTicket++;
    _followScroll.cancel();
    _listeningTarget = null;
    if (state == AppLifecycleState.resumed) {
      final animateReturn = _animateReadingReturn;
      _animateReadingReturn = false;
      if (mounted && _readium != null) {
        setState(() {});
      }
      if (animateReturn && mounted && _activityRouteCurrent && _ready &&
          _activityOverlays.isEmpty && !_selection.value &&
          !widget.state.reduceMotion && !MediaQuery.disableAnimationsOf(context)) {
        _resumeArticle.forward(from: 0);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _listeningChanged();
      });
    }
  }

  void _saveWhenIdle() {
    _idleSave?.cancel();
    if (_restoring) return;
    final generation = _contentGeneration;
    _idleSave = Timer(const Duration(milliseconds: 160), () {
      _idleSave = null;
      if (mounted &&
          generation == _contentGeneration &&
          (_paginated
              ? _paged.ready
              : _scroll.hasClients &&
                    !_scroll.position.isScrollingNotifier.value)) {
        _savePosition(notify: false);
        if (_authoredDirectory && _lastDirectoryOrdinal != _directoryOrdinal) {
          setState(() {});
        }
      }
    });
  }

  void _savePosition({bool notify = true, bool finalSave = false}) {
    // Explicit save/restore/exit supersedes any delayed copy of that position.
    _idleSave?.cancel();
    _idleSave = null;
    if (_readium != null) {
      _readium!.persist();
      final at = _currentPosition();
      if (at != null)
        unawaited(
          widget.state
              .savePosition(
                novel: _sourceBook,
                chapter: _chapter,
                offset: at.offset,
                maximum: ReadiumReaderBridge.positionExtent,
                width: _layoutWidth,
                notify: notify,
                paragraphIndex: at.paragraphIndex,
                textOffset: at.textOffset,
                contentRevision: _currentContent?.revision ?? '',
              )
              .catchError((Object _) {}),
        );
      return;
    }
    if (_detailsOpen ||
        _sourceChanged ||
        !_ready ||
        _restoring ||
        (_paginated ? !_paged.ready : !_scroll.hasClients) ||
        (_typographyPreviewing && !finalSave)) {
      return;
    }
    // Lazy slivers can emit a scroll-end while correcting their estimated
    // extent during layout. Persist after that frame, not from inside layout.
    final duringLayout =
        WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks;
    if (duringLayout && !finalSave) {
      if (!_saveQueued) {
        _saveQueued = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _saveQueued = false;
          if (mounted) _savePosition(notify: notify);
        });
      }
      return;
    }
    final position = _currentPosition(includeParagraph: !duringLayout);
    unawaited(
      widget.state
          .savePosition(
            novel: _sourceBook,
            chapter: _chapter,
            offset:
                position?.offset ??
                (_paginated ? _paged.fraction : _scroll.offset),
            maximum: _paginated ? 1 : _scrollSeekMaximum,
            width: _layoutWidth,
            notify: notify,
            paragraphIndex: position?.paragraphIndex,
            paragraphFraction: position?.paragraphFraction ?? 0,
            textOffset: position?.textOffset,
            textScale: _textScale,
            typeface: position?.typeface ?? _layoutTypeface,
            contentRevision: _currentContent?.revision ?? '',
          )
          .catchError((Object _) {}),
    );
  }

  double get _textScale => _layoutTextScale;

  ReadingPosition? _currentPosition({
    bool includeParagraph = true,
    bool bookmark = false,
  }) {
    if (_readium != null && _readium!.ready) {
      final quote = _nativeQuote(_nativeText ?? '');
      return ReadingPosition(
        chapter: _chapter,
        chapterId: _sourceBook.chapters[_chapter].id,
        offset: _nativeFraction * ReadiumReaderBridge.positionExtent,
        fraction: _nativeFraction,
        fontSize: _fontSize,
        lineHeight: _lineHeight,
        typeface: _readerFontId,
        layout: 'readium:${_readerMode.name}',
        width: _layoutWidth,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        paragraphIndex: quote.anchor?.paragraph,
        textOffset: quote.anchor?.offset,
        contentRevision: _currentContent?.revision ?? '',
      );
    }
    if (!_ready ||
        _restoring ||
        (_paginated ? !_paged.ready : !_scroll.hasClients) ||
        _sourceBook.chapters.isEmpty) {
      return null;
    }
    if (_paginated) {
      final visible = _paged.anchor;
      final owner = _currentContent?.inlineOwners[visible?.paragraph];
      final anchor = owner == null
          ? visible
          : ReaderTextAnchor(owner, _currentContent!.paragraphs[owner].length);
      return ReadingPosition(
        chapter: _chapter,
        chapterId: _sourceBook.chapters[_chapter].id,
        offset: _paged.fraction,
        fraction: _paged.fraction,
        fontSize: _fontSize,
        lineHeight: _lineHeight,
        width: _layoutWidth,
        textScale: _textScale,
        typeface: _layoutTypeface,
        layout: _layoutKey,
        contentRevision: _currentContent?.revision ?? '',
        paragraphIndex: anchor?.paragraph,
        textOffset: anchor?.offset,
        paragraphFraction: anchor == null
            ? 0
            : anchor.offset /
                  _currentContent!.paragraphs[anchor.paragraph].length.clamp(
                    1,
                    100000000,
                  ),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
    }
    final maximum = _scrollSeekMaximum;
    final offsetMaximum = _scrollChapterMaximum;
    final offset = (_scroll.offset - _scrollChapterOrigin).clamp(
      0.0,
      offsetMaximum.clamp(0.0, double.infinity),
    );
    var paragraph =
        includeParagraph &&
            (bookmark || offset > .5 && offset < offsetMaximum - .5)
        ? _paragraphRegistry.capture(
            _scroll.offset + _readingInset,
            clampToLast: bookmark,
          )
        : null;
    if (!includeParagraph) {
      // A route can be disposed inside layout, where reading RenderBox sizes
      // is invalid. Retain an already measured anchor only for the exact same
      // chapter, offset and geometry; otherwise keep the raw-offset fallback.
      final previous = widget.state.positionFor(widget.novel.id);
      if (previous != null &&
          previous.paragraphIndex != null &&
          previous.chapter == _chapter &&
          previous.chapterId == _sourceBook.chapters[_chapter].id &&
          (previous.offset - offset).abs() < .5 &&
          previous.fontSize == _fontSize &&
          previous.lineHeight == _lineHeight &&
          previous.typeface == _layoutTypeface &&
          previous.layout == _layoutKey &&
          (previous.width - _layoutWidth).abs() < .5 &&
          (previous.textScale - _textScale).abs() < .01) {
        paragraph = (
          index: previous.paragraphIndex!,
          fraction: previous.paragraphFraction,
        );
      }
    }
    return ReadingPosition(
      chapter: _chapter,
      chapterId: _sourceBook.chapters[_chapter].id,
      offset: offset,
      fraction: maximum > 0 ? (offset / maximum).clamp(0, 1) : 0,
      fontSize: _fontSize,
      lineHeight: _lineHeight,
      width: _layoutWidth,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      paragraphIndex: paragraph?.index,
      paragraphFraction: paragraph?.fraction ?? 0,
      textOffset: paragraph == null
          ? null
          : includeParagraph
          ? _paragraphRegistry.captureTextOffset(
              paragraph.index,
              _scroll.offset + _readingInset,
            )
          : widget.state.positionFor(widget.novel.id)?.textOffset,
      textScale: _textScale,
      typeface: _layoutTypeface,
      layout: _layoutKey,
      contentRevision: _currentContent?.revision ?? '',
    );
  }

  bool _restoreAlignStart = false;
  bool _alignIosResumeStart(ReadingPosition? position) =>
      LocalPlatform.ios && position?.paragraphIndex != null;

  ReadingPosition _resolveContentPosition(ReadingPosition position) {
    final content = _currentContent;
    final coordinates = content?.coordinateMap;
    if (content == null) return position;
    var resolved = position;
    if (coordinates != null && coordinates.accepts(position.contentRevision)) {
      final target = coordinates.resolve(
        paragraphs: content.paragraphs,
        paragraph: position.paragraphIndex,
        offset: position.textOffset,
        paragraphFraction: position.paragraphFraction,
        fraction: position.fraction,
        revision: position.contentRevision,
      );
      resolved = ReadingPosition.fromJson({
        ...position.toJson(),
        'paragraphIndex': target.paragraph,
        'paragraphFraction': target.fraction,
        'textOffset': target.offset,
        'contentRevision': content.revision,
        'width': 0,
        'layout': '',
        'offset': 0,
      });
    }
    final order = content.readingOrder;
    if (content.languageFilter.isNotEmpty &&
        order != null &&
        order.isNotEmpty &&
        !order.contains(resolved.paragraphIndex)) {
      final anchor = resolved.paragraphIndex;
      final nearest = anchor == null
          ? order[(resolved.fraction * (order.length - 1)).round()]
          : order.where((index) => index >= anchor).firstOrNull ?? order.last;
      return ReadingPosition.fromJson({
        ...resolved.toJson(),
        'paragraphIndex': nearest,
        'paragraphFraction': 0,
        'textOffset': 0,
        'width': 0,
        'layout': '',
        'offset': 0,
      });
    }
    return resolved;
  }

  void _prepareRestore(ReadingPosition position, {bool alignStart = false}) {
    if (_readium != null) {
      _readium!.persist();
      _restoring = false;
      return;
    }
    // Rotation/safe-area changes must resume at the saved source sentence,
    // rather than the beginning of a newly packed iOS page.
    _restoreAlignStart = alignStart || _alignIosResumeStart(position);
    _restorePending = _resolveContentPosition(position);
    _restoreQueued = false;
    _restoring = true;
    _restoreTicket++;
  }

  void _clearBookmarkLanding() {
    _bookmarkLandingTimer?.cancel();
    _bookmarkLandingPending = false;
    _bookmarkLanding.value = null;
  }

  void _pagedReady() {
    if (!mounted || !_paginated || !_paged.ready) return;
    final saved = _restorePending;
    _restoreAlignStart = false;
    _restorePending = null;
    _restoring = false;
    _restoreQueued = false;
    _landBookmark(saved);
    _listeningTarget = null;
    _listeningChanged();
    _saveWhenIdle();
    _scheduleAutoPage();
  }

  double _scrollReadingInset(ReaderPreferences preferences) =>
      ((preferences.hideSystemStatus
                  ? 12.0
                  : FrostedHeader.toolbarHeight + 12) -
              preferences.marginTop)
          .clamp(0.0, double.infinity);

  double _systemStatusExtent(BuildContext context) => !_hideSystemStatus
      ? 0
      : _showStatusInfo
      ? ReaderStatusFooter.heightFor(
              context,
              fontSize: _readerPreferences.statusFontSize,
            ) +
            math.max(0, _readerPreferences.statusTopOffset)
      : math.max(
          MediaQuery.viewPaddingOf(context).top,
          AppWindowInsets.viewPaddingOf(context).top,
        );

  EdgeInsets _readerViewportInsets(BuildContext context, ReaderPreferences prefs) {
    final safe = MediaQuery.viewPaddingOf(context);
    final top = prefs.hideSystemStatus ? _systemStatusExtent(context) : safe.top;
    return EdgeInsets.fromLTRB(
      safe.left,
      top + prefs.marginTop,
      safe.right,
      safe.bottom + prefs.marginBottom + ReaderScrollLocation.extentOf(context),
    );
  }

  double _chromeStatusInset(BuildContext context) => _hideSystemStatus
      ? (_systemStatusExtent(context) - MediaQuery.viewPaddingOf(context).top)
            .clamp(0.0, double.infinity)
      : 0;

  double _readerHeaderTop(BuildContext context) {
    final safe = MediaQuery.viewPaddingOf(context).top;
    return math.max(
      LocalPlatform.ios ? safe : 0,
      safe + _chromeStatusInset(context) - 6,
    );
  }

  Widget _pagedLeaf(
    ReaderLeaf page,
    TextStyle style, {
    ReaderContent? source,
    int? sourceChapter,
  }) {
    // This leaf may remain on screen as the outgoing chapter. Its deferred
    // builders must keep its source, not consult the next chapter's state.
    final content = source ?? _currentContent!,
        chapterIndex = sourceChapter ?? _chapter;
    if (page.fragments.length == 1 &&
        page.fragments.first.image &&
        readerIllustrationUrl(
              page.fragments.first.text,
            )?.startsWith('wenku-local:') !=
            true) {
      return ReaderTurnPart(
        bounds: page.fragments.first.rect,
        child: _paragraphContent(
          content.paragraphs,
          page.fragments.first.paragraph,
          style,
          fullPage: true,
          content: content,
          sourceChapter: chapterIndex,
        ),
      );
    }
    if (page.vertical) {
      final key = GlobalKey(debugLabel: 'reader-vertical-page');
      Offset? doubleTap;
      Widget verticalPage(
        BuildContext context,
        ({bool active, int? paragraph}) listening,
        Widget? child,
      ) => AnimatedBuilder(
        animation: Listenable.merge([
          _findMatch,
          _bookmarkLanding,
          widget.state.underlineChanges,
        ]),
        builder: (context, _) {
          final selected = _findMatch.value;
          final match =
              selected != null &&
                  (selected.chapter == null || selected.chapter == chapterIndex)
              ? selected
              : null;
          final body = ReaderSelectionFragment(
            controller: _selection,
            chapter: chapterIndex,
            text: page.text,
            paragraphEnds: [
              for (var i = 0; i < page.glyphs.length; i++)
                if (i + 1 == page.glyphs.length ||
                    page.glyphs[i].paragraph != page.glyphs[i + 1].paragraph)
                  page.glyphs[i].end,
            ],
            anchorForOffset: (offset) {
              for (final glyph in page.glyphs) {
                if (glyph.end > offset) {
                  return (
                    paragraph: glyph.paragraph,
                    offset:
                        glyph.sourceStart +
                        (offset - glyph.start).clamp(
                          0,
                          glyph.sourceEnd - glyph.sourceStart,
                        ),
                  );
                }
              }
              return null;
            },
            anchorForEndOffset: (offset) {
              for (final glyph in page.glyphs.reversed) {
                if (glyph.start < offset) {
                  return (
                    paragraph: glyph.paragraph,
                    offset:
                        glyph.sourceStart +
                        (offset - glyph.start).clamp(
                          0,
                          glyph.sourceEnd - glyph.sourceStart,
                        ),
                  );
                }
              }
              return null;
            },
            child: ReaderVerticalText(
              key: key,
              page: page,
              glyphCache: _verticalGlyphs,
              style: style.copyWith(
                fontSize: MediaQuery.textScalerOf(
                  context,
                ).scale(style.fontSize ?? 19),
              ),
              highlightParagraph: _bookmarkLanding.value,
              listeningParagraph: listening.paragraph,
              annotations: widget.state.annotationsFor(
                widget.novel.id,
                chapterId: _sourceBook.chapters[chapterIndex].id,
              ),
              match: match == null
                  ? null
                  : (
                      paragraph: match.paragraph,
                      start: match.start,
                      end: match.end,
                    ),
            ),
          );
          return !listening.active
              ? body
              : GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onDoubleTapDown: (details) =>
                      doubleTap = details.localPosition,
                  onDoubleTap: () {
                    if (_selection.value || doubleTap == null) return;
                    final render = key.currentContext?.findRenderObject();
                    final glyph = render is RenderReaderVerticalText
                        ? render.glyphAt(doubleTap!)
                        : null;
                    if (glyph != null) {
                      AppHaptics.play(context, HapticCue.action);
                      unawaited(
                        _doubleTapListeningParagraph(
                          glyph.paragraph,
                        ).catchError((Object _) {}),
                      );
                    }
                  },
                  child: body,
                );
        },
      );
      final controller = _listening;
      final body = controller == null
          ? verticalPage(context, (active: false, paragraph: null), null)
          : SelectedValueBuilder<
              ListeningSnapshot,
              ({bool active, int? paragraph})
            >(
              pauseWhenCovered: true,
              listenable: controller.snapshot,
              select: (state) {
                final active =
                    state.active && state.novel?.id == widget.novel.id;
                return (
                  active: active,
                  paragraph: active && state.chapter == chapterIndex
                      ? state.current?.paragraph
                      : null,
                );
              },
              builder: verticalPage,
            );
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: body),
          for (final (index, fragment) in page.fragments.indexed)
            if (fragment.image)
              Positioned.fromRect(
                rect: fragment.rect,
                child: ReaderFragmentMotion(
                  fragment: fragment,
                  index: index,
                  count: page.fragments.length,
                  child: _paragraphContent(
                    content.paragraphs,
                    fragment.paragraph,
                    style,
                    sizedImage: true,
                    content: content,
                    sourceChapter: chapterIndex,
                  ),
                ),
              ),
          for (final glyph in page.glyphs)
            if (glyph.note != null)
              Positioned.fromRect(
                rect: glyph.rect.inflate(2),
                child: Semantics(
                  button: true,
                  label: '查看注释',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openEpubNote(
                      glyph.note!,
                      content: content,
                      sourceChapter: chapterIndex,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
          for (final fragment in page.fragments)
            if (fragment.rule)
              Positioned.fromRect(
                rect: fragment.rect,
                child: Center(
                  child: Container(
                    width: 1,
                    color: style.color?.withValues(alpha: .4),
                  ),
                ),
              ),
        ],
      );
    }
    return Builder(
      builder: (context) {
        final previous = ReaderReflowScope.maybeOf(context)?.previous.fragments;
        final paragraphs = {
          for (final fragment in page.fragments) fragment.paragraph,
        };
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final (index, fragment) in page.fragments.indexed)
              Positioned.fromRect(
                rect: fragment.rect,
                child: ReaderFragmentMotion(
                  fragment: fragment,
                  index: index,
                  count: page.fragments.length,
                  previousBuilder: (old) => _horizontalFragment(
                    old,
                    style,
                    content: content,
                    chapter: chapterIndex,
                  ),
                  child: _horizontalFragment(
                    fragment,
                    style,
                    content: content,
                    chapter: chapterIndex,
                  ),
                ),
              ),
            if (previous != null)
              for (final (index, fragment) in previous.indexed)
                if (!paragraphs.contains(fragment.paragraph))
                  Positioned.fromRect(
                    rect: fragment.rect,
                    child: ReaderLeavingFragment(
                      fragment: fragment,
                      index: index,
                      count: previous.length,
                      child: _horizontalFragment(
                        fragment,
                        style,
                        content: content,
                        chapter: chapterIndex,
                      ),
                    ),
                  ),
          ],
        );
      },
    );
  }

  Widget _horizontalFragment(
    ReaderPageFragment fragment,
    TextStyle style, {
    required ReaderContent content,
    required int chapter,
  }) => ValueListenableBuilder<int?>(
    valueListenable: _bookmarkLanding,
    child: Builder(
      builder: (context) {
        if (fragment.rule) {
          return const Center(child: Divider(indent: 24, endIndent: 24));
        }
        if (fragment.image) {
          return _paragraphContent(
            content.paragraphs,
            fragment.paragraph,
            style,
            sizedImage: true,
            content: content,
            sourceChapter: chapter,
          );
        }
        final text = ReaderSelectionFragment(
          controller: _selection,
          chapter: chapter,
          text: fragment.text,
          selectableOffset: fragment.indent ? readerIndentLength : 0,
          anchorForOffset: (offset) => (
            paragraph: fragment.paragraph,
            offset: fragment.start + offset.clamp(0, fragment.text.length),
          ),
          child: ReaderHighlightText(
            text: fragment.text,
            index: fragment.paragraph,
            chapter: chapter,
            sourceStart: fragment.start,
            continuesParagraph:
                fragment.end < content.paragraphs[fragment.paragraph].length,
            match: _findMatch,
            underlineChanges: widget.state.underlineChanges,
            annotations: () => _annotationTextMarks(
              chapter,
              fragment.paragraph,
              fragment.start,
              fragment.text.length,
            ),
            style: style,
            format: content.formats[fragment.paragraph]?.slice(
              fragment.start,
              fragment.end,
            ),
            onNote: (id) =>
                _openEpubNote(id, content: content, sourceChapter: chapter),
            indent: fragment.indent,
            textAlign: _readerPreferences.justify
                ? TextAlign.justify
                : TextAlign.start,
          ),
        );
        return _listening == null
            ? text
            : ListeningParagraphHighlight(
                controller: _listening!,
                novelId: widget.novel.id,
                chapter: chapter,
                chapterId: _sourceBook.chapters[chapter].id,
                paragraph: fragment.paragraph,
                onDoubleTap: () => _doubleTapListeningParagraph(
                  fragment.paragraph,
                  sourceChapter: chapter,
                ),
                child: text,
              );
      },
    ),
    builder: (context, selected, child) => selected == fragment.paragraph
        ? ReaderLandingHighlight(
            reduceMotion: widget.state.reduceMotion,
            child: child!,
          )
        : child!,
  );

  void _landBookmark(ReadingPosition? saved, {int? paragraphIndex}) {
    if (!_bookmarkLandingPending ||
        (_paginated ? !_paged.ready : !_scroll.hasClients)) {
      return;
    }
    _bookmarkLandingPending = false;
    final savedIndex = paragraphIndex ?? saved?.paragraphIndex;
    final index =
        savedIndex != null && savedIndex >= 0 && savedIndex < _paragraphCount
        ? savedIndex
        : (_paginated
                  ? _paged.anchor?.paragraph
                  : _paragraphRegistry
                        .capture(_scroll.offset + _readingInset)
                        ?.index) ??
              0;
    if (index >= _paragraphCount) return;
    _bookmarkLanding.value = index;
    _bookmarkLandingTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) _bookmarkLanding.value = null;
    });
  }

  Future<void> _applyTypography({
    double? fontSize,
    double? lineHeight,
    bool persist = true,
  }) async {
    final font = fontSize ?? _fontSize;
    final spacing = lineHeight ?? _lineHeight;
    if (font != _fontSize || spacing != _lineHeight) {
      final position = _currentPosition();
      if (position != null) _prepareRestore(position);
    } else if (!persist) {
      return;
    }
    try {
      await widget.state.setTypography(
        fontSize: fontSize,
        lineHeight: lineHeight,
        persist: persist,
        bookId: widget.novel.id,
      );
    } catch (_) {
      if (mounted) showNovelFeedback(context, '排版设置保存失败，请重试');
    }
  }

  Future<void> _applyReaderPreferences(ReaderPreferences value, bool persist) async {
    final changesLayout = value.layoutKey != _readerPreferences.layoutKey;
    if (changesLayout) {
      final position = _currentPosition();
      if (position != null) _prepareRestore(position);
    }
    try {
      await widget.state.setReaderPreferences(
        value,
        persist: persist,
        bookId: widget.novel.id,
      );
    } catch (_) {
      if (mounted) {
        _restoring = false;
        showNovelFeedback(context, '阅读偏好保存失败，请重试');
      }
    }
  }

  Future<void> _applyAppearanceScope(bool applyToAll) async {
    final position = _currentPosition();
    final before = (
      _readerPreferences.layoutKey,
      _fontSize,
      _lineHeight,
      _readerFontId,
    );
    await widget.state.setReaderAppearanceAppliesToAll(
      widget.novel.id,
      applyToAll,
    );
    final after = (
      _readerPreferences.layoutKey,
      _fontSize,
      _lineHeight,
      _readerFontId,
    );
    if (mounted && position != null && before != after) {
      _prepareRestore(position, alignStart: true);
    }
  }

  Future<void> _applyHiddenLanguages(
    Set<String> hidden, {
    String? onlyLanguage,
  }) async {
    final source = _unfilteredContent;
    if (source == null) return;
    final position = _currentPosition();
    await widget.state.setHiddenReaderLanguages(
      widget.novel.id,
      hidden,
      onlyLanguage: onlyLanguage,
    );
    if (!mounted || !identical(source, _unfilteredContent)) return;
    _clearReaderSelection();
    _stopAutoScroll();
    final content = source.withHiddenLanguages(
      hidden,
      onlyLanguage: onlyLanguage,
    );
    setState(() {
      _currentContent = content;
      _preparedDisplay[_chapter] = (
        spec: _displaySpec,
        chapter: (content: content, unfiltered: source),
      );
      if (position != null) _prepareRestore(position, alignStart: true);
      _content = Future.value((content: content, error: null));
    });
    _prefetchAdjacent();
  }

  Future<void> _applyReaderTypeface(String choice) async {
    final position = _currentPosition();
    final old = _readerFontId;
    await widget.state.setReaderTypeface(choice, bookId: widget.novel.id);
    if (mounted && position != null && old != _readerFontId) {
      _prepareRestore(position);
    }
  }

  Future<ReaderBookmark?> _addBookmark() async {
    final position = _currentPosition(bookmark: true);
    if (position == null) return null;
    _savePosition(notify: false);
    final index = position.paragraphIndex;
    final text = index == null ? '' : _currentContent?.paragraphs[index] ?? '';
    final bookmark = await widget.state.addBookmark(
      novel: _sourceBook,
      position: position,
      quote:
          readerIllustrationUrl(text) == null &&
              text != '[插图]' &&
              text.length <= 12000
          ? text
          : '',
    );
    if (_readium != null && bookmark != null)
      await _readium!.rememberBookmark(bookmark.id);
    return bookmark;
  }

  ReadingPosition? _quotePosition(ReaderQuoteSelection selected) {
    final position = _currentPosition(bookmark: true), anchor = selected.anchor;
    if (position == null || anchor == null) return null;
    final chapter = selected.chapter ?? _chapter;
    if (chapter < 0 || chapter >= _sourceBook.chapters.length) return null;
    final content = chapter == _chapter
        ? _currentContent
        : _scrollStream.dataFor(chapter)?.content;
    return ReadingPosition.fromJson({
      ...position.toJson(),
      'chapter': chapter,
      'chapterId': _sourceBook.chapters[chapter].id,
      'contentRevision': content?.revision ?? '',
      if (chapter != _chapter) ...{'offset': 0, 'width': 0, 'layout': ''},
      'paragraphIndex': anchor.paragraph,
      'textOffset': anchor.offset,
      'paragraphFraction': 0,
    });
  }

  Future<void> _saveQuote(ReaderQuoteSelection selected) =>
      _editQuoteAnnotation(selected, ReaderMarkStyle.highlight);

  Future<ReaderAnnotationContext?> _annotationRangeContext(
    List<ReaderUnderlineRange> ranges,
    ReadingPosition anchor,
  ) async {
    if (!mounted) return null;
    final book = _sourceBook;
    final required = <int>{};
    for (final range in ranges) {
      final index = book.chapters.indexWhere(
        (entry) => entry.id == range.chapterId,
      );
      if (index < 0) return null;
      required.add(index);
    }
    if (required.isEmpty) {
      final index = widget.state.chapterForPosition(book, anchor);
      if (index == null) return null;
      required.add(index);
    }
    final nearby = <int>{
      ...required,
      for (final index in required) ...[index - 1, index + 1],
    };
    final sources = <ReaderAnnotationChapterSource>[];
    for (final index in nearby.toList()..sort()) {
      if (index < 0 || index >= book.chapters.length) continue;
      final content =
          (index == _chapter ? _currentContent : null) ??
          _scrollStream.dataFor(index)?.content ??
          _cachedDisplay(index)?.content ??
          _preparedContent[index];
      if (content == null) {
        if (required.contains(index)) return null;
        continue;
      }
      sources.add(
        ReaderAnnotationChapterSource(
          chapterId: book.chapters[index].id,
          title: book.chapters[index].title,
          content: content,
        ),
      );
    }
    return ReaderAnnotationContext(
      novelId: book.id,
      novel: book,
      chapters: sources,
    );
  }

  List<ReaderTextMark> _annotationTextMarks(
    int chapter,
    int paragraph,
    int sourceStart,
    int length,
  ) {
    if (chapter < 0 || chapter >= _sourceBook.chapters.length) return const [];
    final result = <ReaderTextMark>[];
    for (final annotation in widget.state.annotationsFor(
      widget.novel.id,
      chapterId: _sourceBook.chapters[chapter].id,
    )) {
      final range = annotation.range;
      if (paragraph < range.startParagraph || paragraph > range.endParagraph) {
        continue;
      }
      final start = paragraph == range.startParagraph ? range.startOffset : 0;
      final end = paragraph == range.endParagraph
          ? range.endOffset
          : sourceStart + length;
      final lower = (start - sourceStart).clamp(0, length);
      final upper = (end - sourceStart).clamp(0, length);
      if (upper > lower) {
        result.add(
          ReaderTextMark(lower, upper, annotation.style, annotation.color),
        );
      }
    }
    return result;
  }

  Future<void> _editQuoteAnnotation(
    ReaderQuoteSelection selected,
    ReaderMarkStyle initialStyle,
  ) async {
    final position = _quotePosition(selected);
    if (position == null || selected.ranges.isEmpty) {
      showNovelFeedback(context, '暂时无法定位完整选区，请重新选择');
      return;
    }
    final ranges = <ReaderUnderlineRange>[];
    for (final range in selected.ranges) {
      final chapter = range.chapter ?? _chapter;
      if (chapter < 0 || chapter >= _sourceBook.chapters.length) return;
      final content = chapter == _chapter
          ? _currentContent
          : _scrollStream.dataFor(chapter)?.content ??
                _cachedDisplay(chapter)?.content ??
                _preparedContent[chapter];
      if (content == null) {
        showNovelFeedback(context, '暂时无法定位完整选区，请重新选择');
        return;
      }
      ranges.add(
        ReaderUnderlineRange(
          chapterId: _sourceBook.chapters[chapter].id,
          startParagraph: range.start.paragraph,
          startOffset: range.start.offset,
          endParagraph: range.end.paragraph,
          endOffset: range.end.offset,
          contentRevision: content.revision,
        ),
      );
    }
    _clearReaderSelection();
    _cancelExitRequest();
    _stopAutoScroll();
    _suspendListeningFollow();
    try {
      final savedMark = await showReaderAnnotationEditor(
        context,
        state: widget.state,
        novelId: widget.novel.id,
        novel: _sourceBook,
        position: position,
        ranges: ranges,
        quote: selected.text,
        initialStyle: initialStyle,
        rangeContextResolver: _annotationRangeContext,
        surfaceWrapper: _readerSurface,
      );
      if (mounted && _readium != null) {
        if (savedMark != null)
          await _readium!.rememberBookmark(savedMark.id, selected: true);
        _nativeMarksKey = null;
        setState(() {});
      }
    } catch (error) {
      if (mounted) {
        showNovelFeedback(
          context,
          error is FormatException ? error.message : '标记与批注暂时无法打开，请重试',
        );
      }
    }
  }

  Future<void> _lookupQuote(ReaderQuoteSelection selected) async {
    final text = selected.text.trim();
    if (text.isEmpty) return;
    _clearReaderSelection();
    _cancelExitRequest();
    _stopAutoScroll();
    _suspendListeningFollow();
    try {
      final launcher = widget.dictionaryLauncher;
      if (launcher != null) {
        if (!await launcher(text) && mounted) {
          showNovelFeedback(context, '词典暂时无法打开，请重试');
        }
      } else {
        await showReaderDictionarySheet(
          context: context,
          word: text,
          reduceMotion: widget.state.reduceMotion,
          surfaceWrapper: _readerSurface,
        );
      }
    } catch (_) {
      if (mounted) showNovelFeedback(context, '词典暂时无法打开，请重试');
    }
  }

  bool _nativeImageOpening = false;
  Future<void> _openNativeImage(String href) async {
    final engine = _readium;
    if (engine == null || href.isEmpty || _nativeImageOpening) return;
    _nativeImageOpening = true;
    AppHaptics.play(context, HapticCue.action);
    _cancelExitRequest();
    _stopAutoScroll();
    _suspendListeningFollow();
    try {
      await engine.whenTurnIdle;
      await engine.turns.freezeForRoute();
      final cache = _nativeImages ??= ReaderIllustrationCache(request: engine.imageBytes);
      if (!mounted) return;
      await cache.prepare(context, href, warmRaster: true);
      if (!mounted) return;
      await pushNovelPage<void>(
        context,
        _readerSurface(ReaderIllustrationGallery(urls: [href], initialUrl: href, cache: cache, title: '原书插图')),
        slot: ReaderIllustrationGallery,
        reduceMotion: widget.state.reduceMotion,
      );
    } catch (_) {
      if (mounted) showNovelFeedback(context, '插图暂时无法打开，请重试');
    } finally {
      await engine.turns.thawAfterRoute();
      _nativeImageOpening = false;
    }
  }

  Future<void> _volumeIllustrations() async {
    _cancelExitRequest();
    _clearReaderSelection();
    _stopAutoScroll();
    _suspendListeningFollow();
    await pushNovelPage<void>(
      context,
      _readerSurface(
        ReaderVolumeIllustrationsPage(
          novel: _sourceBook,
          chapter: _chapter,
          repository: widget.repository,
          known: {..._preparedContent, _chapter: ?_currentContent},
          reduceMotion: widget.state.reduceMotion,
        ),
      ),
      slot: ReaderVolumeIllustrationsPage,
      reduceMotion: widget.state.reduceMotion,
    );
  }

  void _illustrationLayoutChanged() {
    _illustrationGeneration++;
    final source = _preparedContent[_chapter];
    if (!mounted || source == null) return;
    final position = _currentPosition(bookmark: true);
    if (position != null) _prepareRestore(position);
    final localized = placeIllustrations(
      _automaticContent[_chapter]?.$2 ?? source,
      widget.state.illustrationsFor(
        widget.novel.id,
        chapterId: _sourceBook.chapters[_chapter].id,
      ),
    ).localized(Locale('zh', _readerRegion ?? 'CN'));
    final content = localized.withHiddenLanguages(
      widget.state.hiddenReaderLanguagesFor(widget.novel.id),
      onlyLanguage: widget.state.onlyReaderLanguageFor(widget.novel.id),
    );
    setState(() {
      _currentContent = content;
      _unfilteredContent = localized;
      _preparedDisplay[_chapter] = (
        spec: _displaySpec,
        chapter: (content: content, unfiltered: localized),
      );
      _content = Future.value((content: content, error: null));
    });
    _prefetchAdjacent();
  }

  Future<void> _openIllustrationLayout([ReaderQuoteSelection? selected]) async {
    final source = _preparedContent[_chapter];
    final anchor = selected?.anchor;
    if (selected != null &&
        (source == null ||
            anchor == null ||
            anchor.paragraph >= source.paragraphs.length)) {
      return;
    }
    _clearReaderSelection();
    _stopAutoScroll();
    _suspendListeningFollow();
    final inserted = await pushNovelPage<bool>(
      context,
      _readerSurface(
        IllustrationLayoutPage(
          novel: _sourceBook,
          chapter: _chapter,
          state: widget.state,
          repository: widget.repository,
          source: source,
          paragraph: anchor?.paragraph,
        ),
      ),
      slot: IllustrationLayoutPage,
      reduceMotion: widget.state.reduceMotion,
    );
    if (mounted && inserted == true) {
      showNovelFeedback(context, '已嵌入段落之后，长按插图可移除');
    }
  }

  Future<void> _removePlacedIllustration(String id) async {
    if (!await confirmNovelAction(
      context,
      title: '移除此处插图？',
      message: '仅移除正文中的排版位置，卷末原图和正文保留。',
      confirmLabel: '移除插图位置',
      reduceMotion: widget.state.reduceMotion,
    )) {
      return;
    }
    try {
      await widget.state.removeIllustration(widget.novel.id, id);
    } catch (_) {
      if (mounted) showNovelFeedback(context, '插图位置移除失败，请重试');
    }
  }

  Future<void> _seekProgress(double fraction) async {
    if (_readium case final engine?) {
      final request = ++_nativeSeekRequest;
      setState(() => _nativeSeekPreview = fraction);
      try {
        await engine.seekProgress(fraction);
      } finally {
        if (mounted && request == _nativeSeekRequest) {
          setState(() => _nativeSeekPreview = null);
        }
      }
      return;
    }
    if (!_ready || (_paginated ? !_paged.ready : !_scroll.hasClients)) return;
    _clearBookmarkLanding();
    if (_paginated) {
      _paged.seek(fraction);
      return;
    }
    final value = fraction.clamp(0.0, 1.0);
    final generation = _contentGeneration;
    final ticket = ++_restoreTicket;
    _restoring = true;
    // A lazy sliver refines its estimate after a large jump. Follow that new
    // extent for a bounded number of frames, including an exact chapter end.
    for (var step = 0; step < 4; step++) {
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket ||
          !_scroll.hasClients) {
        return;
      }
      final maximum = _scrollSeekMaximum;
      _scroll.jumpTo(_scrollChapterOrigin + value * maximum);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket ||
          !_scroll.hasClients) {
        return;
      }
      if ((_scrollSeekMaximum - maximum).abs() < .5) break;
    }
    _restoring = false;
    _savePosition(notify: false);
  }

  void _restoreAfterLayout() {
    if (_paginated) return;
    if (_restoreQueued) return;
    _restoreQueued = true;
    final generation = _contentGeneration;
    final ticket = ++_restoreTicket;
    _restoring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket ||
          !_scroll.hasClients ||
          !_ready) {
        return;
      }
      final saved = _restorePending;
      _restorePending = null;
      int? landingParagraph;
      if (saved != null) {
        final centreBookmark = _bookmarkLandingPending;
        final viewportBottom = centreBookmark
            ? (_scroll.position.viewportDimension -
                      MediaQuery.paddingOf(context).bottom -
                      96)
                  .clamp(_readingInset + 1, double.infinity)
            : null;
        final sameLayout =
            (saved.fontSize - _fontSize).abs() < .01 &&
            (saved.lineHeight - _lineHeight).abs() < .01 &&
            (saved.width - _layoutWidth).abs() < 1 &&
            (saved.textScale - _textScale).abs() < .01 &&
            saved.typeface == _readerFontId;
        final identicalLayout = sameLayout && saved.layout == _layoutKey;
        var anchor =
            saved.paragraphIndex != null &&
                saved.paragraphIndex! >= 0 &&
                saved.paragraphIndex! < _paragraphCount
            ? (index: saved.paragraphIndex!, fraction: saved.paragraphFraction)
            : null;
        for (var step = 0; step < 10; step++) {
          if (!mounted ||
              generation != _contentGeneration ||
              ticket != _restoreTicket ||
              !_scroll.hasClients) {
            return;
          }
          final origin = _scrollChapterOrigin;
          final maximum = _scrollSeekMaximum;
          final paragraph = anchor == null
              ? null
              : _paragraphRegistry.target(
                  anchor,
                  _readingInset,
                  viewportBottom: viewportBottom,
                  trailingSpace: centreBookmark ? 12 : 0,
                );
          final textOffset = saved.textOffset;
          final fromPaged = readerLayoutIsPaginated(saved.layout);
          final precise =
              fromPaged &&
                  !centreBookmark &&
                  anchor != null &&
                  textOffset != null
              ? _paragraphRegistry.matchOffset(
                  anchor.index,
                  textOffset,
                  textOffset + 1,
                  _readingInset,
                )
              : null;
          final target = identicalLayout && step == 0 && !centreBookmark
              ? origin + saved.offset
              : precise ??
                    paragraph?.offset ??
                    (identicalLayout && saved.fraction < .999
                        ? origin + saved.offset
                        : origin + saved.fraction * maximum);
          if (step == 0 &&
              identicalLayout &&
              !centreBookmark &&
              anchor != null &&
              paragraph?.exact != true) {
            final row =
                _currentContent?.readingOrder?.indexOf(anchor.index) ??
                anchor.index;
            if (row >= 0) {
              _scrollStream.restoreParagraph(
                _chapter,
                row,
                anchor.fraction,
                _readingInset,
              );
            }
          }
          _scroll.jumpTo(
            target.clamp(
              _scroll.position.minScrollExtent,
              centreBookmark && paragraph?.exact == true
                  ? maximum.clamp(0.0, double.infinity)
                  : double.infinity,
            ),
          );
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted ||
              generation != _contentGeneration ||
              ticket != _restoreTicket ||
              !_scroll.hasClients) {
            return;
          }
          // Older bookmarks stored only pixels. Resolve that position once,
          // then use the same paragraph-centred refinement as newer bookmarks.
          if (centreBookmark && anchor == null) {
            anchor = _paragraphRegistry.capture(
              _scroll.offset + _readingInset,
              clampToLast: true,
            );
          }
          final refined = anchor == null
              ? null
              : _paragraphRegistry.target(
                  anchor,
                  _readingInset,
                  viewportBottom: viewportBottom,
                  trailingSpace: centreBookmark ? 12 : 0,
                );
          final preciseRefined =
              fromPaged &&
                  !centreBookmark &&
                  anchor != null &&
                  textOffset != null
              ? _paragraphRegistry.matchOffset(
                  anchor.index,
                  textOffset,
                  textOffset + 1,
                  _readingInset,
                )
              : null;
          if (refined?.exact == true &&
              (_scroll.offset -
                          (preciseRefined ?? refined!.offset).clamp(
                            _scroll.position.minScrollExtent,
                            centreBookmark
                                ? _scroll.position.maxScrollExtent.clamp(
                                    0.0,
                                    double.infinity,
                                  )
                                : double.infinity,
                          ))
                      .abs() <
                  .5) {
            break;
          }
          if (anchor == null && (_scrollSeekMaximum - maximum).abs() < .5) {
            break;
          }
        }
        landingParagraph = anchor?.index;
      }
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket) {
        return;
      }
      _restoring = false;
      if (_autoRunning && !_paginated && !_autoScroll.isActive) {
        _autoLast = null;
        _autoScroll.start();
      }
      _revealChapter();
      _landBookmark(saved, paragraphIndex: landingParagraph);
      _savePosition();
    });
  }

  Future<void> _requestExit() async {
    if (_allowExit) return;
    if (_toolsOpen || _catalogueOpen || _findOpen) {
      _cancelExitRequest();
      return;
    }
    if (_selection.value) {
      _clearReaderSelection();
      _cancelExitRequest();
      return;
    }
    final now = DateTime.now();
    if (_exitRequestedAt == null ||
        now.difference(_exitRequestedAt!) > const Duration(seconds: 2)) {
      _exitRequestedAt = now;
      showNovelFeedback(context, '再滑动一次退出阅读', headerVisibility: _chrome);
      return;
    }
    dismissNovelFeedback(context);
    await _exitReader();
  }

  Future<void> _exitReader() async {
    if (_showingMoment || _allowExit) return;
    await _presentReadingMoment();
    if (!mounted) return;
    setState(() => _allowExit = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.pop(context);
  }

  void _cancelExitRequest() {
    if (_exitRequestedAt == null) return;
    _exitRequestedAt = null;
    dismissNovelFeedback(context);
  }

  Future<void> _bookDetails() async {
    if (_detailsOpen || _toolsOpen || _catalogueOpen || _findOpen) {
      return;
    }
    _cancelExitRequest();
    _stopAutoScroll();
    _savePosition(notify: false, finalSave: true);
    _detailsOpen = true;
    Object? chapter;
    try {
      chapter = await pushNovelPage<Object>(
        context,
        DetailPage(
          novel: _sourceBook,
          state: widget.state,
          repository: widget.repository,
          fromCache:
              widget.repository is OfflineNovelRepository &&
              (widget.repository as OfflineNovelRepository).offline,
          onRead: (index) => Navigator.of(context).pop(index),
          onReadTarget: (target) => Navigator.of(context).pop(target),
          onReadFromBeginning: () =>
              Navigator.of(context).pop(_ReaderBookEdge.start),
        ),
        reduceMotion: widget.state.reduceMotion,
        slot: ('reader-details', widget.novel.id),
      );
    } finally {
      _detailsOpen = false;
    }
    if (!mounted) return;
    if (isLocalBook(widget.novel.id) &&
        widget.repository is OfflineNovelRepository) {
      final current = (widget.repository as OfflineNovelRepository).local?.book(
        widget.novel.id,
      );
      if (current == null ||
          current.chapters.length != _sourceBook.chapters.length ||
          current.chapters.indexed.any((entry) {
            final original = _sourceBook.chapters[entry.$1];
            return entry.$2.id != original.id ||
                entry.$2.title != original.title ||
                entry.$2.volumeId != original.volumeId ||
                entry.$2.volumeTitle != original.volumeTitle;
          })) {
        // An editor can delete/regroup/reorder the underlying originals. Its
        // remapped records must not be overwritten by this obsolete directory.
        _sourceChanged = true;
        Navigator.pop(context);
        return;
      }
      setState(() => _readerBook = current);
    }
    if (mounted && chapter is _ReaderBookEdge) {
      _jumpBookEdge(chapter);
    } else if (mounted && chapter is BookReadingTarget) {
      _openBookTarget(chapter, animated: true);
    } else if (mounted && chapter is int && chapter != _chapter) {
      _go(chapter, animateNativeJump: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    _lastDirectoryOrdinal = _directoryOrdinal;
    var chapter = _sourceBook.chapters.isEmpty
        ? const NovelChapter('目录为空', '')
        : _sourceBook.chapters[_chapter];
    if (_authoredDirectory) {
      chapter = NovelChapter(
        _sourceBook.readingTitleFor(_chapter),
        chapter.content,
        id: chapter.id,
        volumeId: chapter.volumeId,
        volumeTitle: chapter.volumeTitle,
      );
    }
    _layoutWidth = MediaQuery.sizeOf(context).width;
    _layoutTypeface = _readerFontId;
    return PopScope<void>(
      canPop: _allowExit,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestExit();
      },
      child: ReaderAppearance(
        state: widget.state,
        bookId: widget.novel.id,
        paintedPalette: _readium?.paintedPalette,
        child: Builder(
          builder: (context) => _readerScaffold(context, chapter),
        ),
      ),
    );
  }

  bool _canHandoff(BuildContext context) {
    final books = LanSyncScope.maybeOf(context)?.books;
    return books?.book(widget.novel.id) != null &&
        books?.isIncompleteBook(widget.novel.id) != true;
  }

  AutoNovelRepository? get _readerOnlineSource => switch (widget.repository) {
    OfflineNovelRepository(remote: final AutoNovelRepository source) => source,
    final AutoNovelRepository source => source,
    _ => null,
  };

  Widget _readerReviewAction(AutoNovelRepository source) {
    final book = _sourceBook;
    final community=source.community(book.id)!;
    final chapter=community.hasChapterReviews && book.chapters.isNotEmpty && _chapter>=0 && _chapter<book.chapters.length?book.chapters[_chapter].id:null;
    return _readerHeaderAction(
      context,
      layerKey: const ValueKey('reader-chrome-reviews'),
      child: ReaderHeaderActionChip(
        key: const ValueKey('reader-reviews'),
        icon: CupertinoIcons.text_bubble,
        label: chapter == null ? '作品评论' : '本章评论',
        onPressed: () {
          if(chapter==null && !community.hasReviews)return;
          final reviews=community.reviews(chapterId:chapter,chapter:chapter==null?null:source.extensions.sourceForBook(book.id)?.chapterKey(book.id,chapter));
          _contentTapSurface.commitPreview();
          unawaited(
            pushNovelPage<void>(
              context,
              WenkuReviewsPage(
                novel: book,
                account: null,
                state: widget.state,
                repository: widget.repository,
                source: reviews,
              ),
              reduceMotion: widget.state.reduceMotion,
              slot: ('reader-reviews', book.id, reviews.chapterId),
            ),
          );
        },
      ),
    );
  }

  double _readerHeaderExtent(BuildContext context) =>
      math.max(46, MediaQuery.textScalerOf(context).scale(16) * 1.25);

  // The secondary action floats independently. It must not extend the title
  // row's full-width blur/shade or change its entrance travel distance.
  Widget _readerHeaderAction(
    BuildContext context, {
    required Key layerKey,
    required ReaderHeaderActionChip child,
  }) => Positioned(
    top: _readerHeaderTop(context) + _readerHeaderExtent(context) + 2,
    left: 0,
    right: 0,
    child: Listener(
      onPointerDown: (_) => _contentTapSurface.commitPreview(),
      child: ReaderChromeLayer(
        key: layerKey,
        animation: _chrome.drive(CurveTween(curve: const Interval(0, .90))),
        interactionThreshold: 0,
        slide: const Offset(0, -1),
        curve: NovelMotion.settle,
        scaleFrom: .96,
        clip: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16 + MediaQuery.viewPaddingOf(context).left,
            0,
            16 + MediaQuery.viewPaddingOf(context).right,
            4,
          ),
          child: Center(child: ControlMaterialScope.chrome(child: child)),
        ),
      ),
    ),
  );

  Widget _readerHeader(BuildContext context) => Listener(
    onPointerDown: (_) => _contentTapSurface.commitPreview(),
    child: ReaderChromeLayer(
      key: const ValueKey('reader-chrome-header'),
      animation: _chrome,
      interactionThreshold: 0,
      slide: const Offset(0, -1),
      child: ControlMaterialScope.chrome(
        child: ActiveListenableBuilder(
          listenable: Listenable.merge([
            widget.state.settingsChanges,
            widget.state.historyChanges,
          ]),
          builder: (context) {
            final safe = MediaQuery.viewPaddingOf(context);
            final canOpenDetails =
                widget.directEntry && widget.state.directReading;
            return Padding(
              padding: EdgeInsets.fromLTRB(
                16 + safe.left,
                _readerHeaderTop(context),
                16 + safe.right,
                16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 46,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: GlassIconButton(
                            key: const ValueKey('reader-back-entry'),
                            icon: CupertinoIcons.back,
                            label: widget.directEntry ? '返回' : '返回详情',
                            onPressed: () {
                              dismissNovelFeedback(context);
                              unawaited(_exitReader());
                            },
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Semantics(
                            button: canOpenDetails,
                            child: JellyTapSurface(
                              key: const ValueKey('reader-title-details'),
                              onTap: canOpenDetails ? _bookDetails : null,
                              haptic: canOpenDetails ? HapticCue.action : null,
                              child: AppText(
                                _sourceBook.title,
                                key: const ValueKey('reader-header-book-title'),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.25,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 46,
                        child: GlassIconButton(
                          key: const ValueKey('reader-listening-entry'),
                          icon: CupertinoIcons.headphones,
                          label: '听书',
                          onPressed: _listening == null ? null : _listen,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );

  void _previewChromeProgress(double value) {
    if (_readium != null) return;
    _pageAdvanceOrigin = null;
    _scrollAdvanceOrigin = null;
    _verifiedReading.resetPending();
    _chromeProgressPending = value;
    final generation = _contentGeneration;
    _chromeProgressFrame ??= SchedulerBinding.instance.scheduleFrameCallback((
      _,
    ) {
      _chromeProgressFrame = null;
      if (!mounted ||
          generation != _contentGeneration ||
          _chromeProgressPending == null) {
        return;
      }
      final target = _chromeProgressPending!.clamp(0.0, 1.0);
      _chromeProgressPending = null;
      if (_paginated) {
        _paged.seek(target);
      } else if (_scroll.hasClients) {
        unawaited(_seekChromeSourceProgress(target, persist: false));
      }
    });
  }

  void _cancelChromeProgress() {
    if (_chromeProgressFrame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    }
    _chromeProgressFrame = null;
    _chromeProgressPending = null;
  }

  void _commitChromeProgress(double value) {
    if (_readium != null) {
      unawaited(_seekProgress(value));
      return;
    }
    _cancelChromeProgress();
    if (mounted) {
      if (_paginated) {
        unawaited(_seekProgress(value));
      } else {
        unawaited(_seekChromeSourceProgress(value, persist: true));
      }
    }
  }

  double? _scrollSourceFraction(double offset) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) {
      return null;
    }
    if (offset <= .5) return 0;
    if (_scroll.position.extentAfter <= .5) return 1;
    final content = _currentContent;
    final anchor = _paragraphRegistry.capture(offset, clampToLast: true);
    if (content == null || anchor == null) return null;
    final row = content.readingOrder?.indexOf(anchor.index) ?? anchor.index;
    return ReaderSourceProgress.of(
      content,
    ).fraction((row: row, fraction: anchor.fraction));
  }

  void _reportChromeSourceProgress(double fraction) {
    final content = _currentContent;
    if (!mounted || content == null) return;
    _chromeSourceProgress.value = (
      chapter: _chapter,
      generation: _contentGeneration,
      content: content,
      fraction: fraction,
    );
  }

  Future<void> _seekChromeSourceProgress(
    double fraction, {
    required bool persist,
  }) async {
    final content = _currentContent;
    if (!_ready || !_scroll.hasClients || content == null) return;
    final value = fraction.clamp(0.0, 1.0);
    final source = ReaderSourceProgress.of(content).anchor(value);
    if (source == null) return;
    final paragraph = content.readingOrder?[source.row] ?? source.row;
    final anchor = (index: paragraph, fraction: source.fraction);
    final generation = _contentGeneration, chapter = _chapter;
    final ticket = ++_restoreTicket;
    _restoring = true;
    _idleSave?.cancel();
    _clearBookmarkLanding();
    for (var step = 0; step < 10; step++) {
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket ||
          chapter != _chapter ||
          !_scroll.hasClients) {
        return;
      }
      final origin = _scrollChapterOrigin, maximum = _scrollSeekMaximum;
      final lastRow =
          (content.readingOrder?.length ?? content.paragraphs.length) - 1;
      final lastParagraph = content.readingOrder?[lastRow] ?? lastRow;
      final tail = _paragraphRegistry.target((
        index: lastParagraph,
        fraction: 1.0,
      ), 0);
      final finalChapter = chapter == _sourceBook.chapters.length - 1;
      final safeEnd = finalChapter
          ? _scroll.position.maxScrollExtent
          : tail?.exact == true
          ? math.max(origin, tail!.offset - _scroll.position.viewportDimension)
          : null;
      final measured = _paragraphRegistry.target(anchor, 0);
      if (value > 0 && step == 0 && measured?.exact != true) {
        _scrollStream.restoreParagraph(
          chapter,
          source.row,
          source.fraction,
          value == 1 ? _scroll.position.viewportDimension : 0,
        );
      }
      final target = value == 0
          ? origin
          : value == 1
          ? safeEnd ?? origin + maximum
          : measured?.offset ?? origin + value * maximum;
      _scroll.jumpTo(target.clamp(origin, safeEnd ?? double.infinity));
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket ||
          chapter != _chapter ||
          !_scroll.hasClients) {
        return;
      }
      final refined = _paragraphRegistry.target(anchor, 0);
      final nextTail = _paragraphRegistry.target((
        index: lastParagraph,
        fraction: 1.0,
      ), 0);
      final nextEnd = finalChapter
          ? _scroll.position.maxScrollExtent
          : nextTail?.exact == true
          ? math.max(
              _scrollChapterOrigin,
              nextTail!.offset - _scroll.position.viewportDimension,
            )
          : null;
      if (value == 0) {
        break;
      }
      if (value == 1) {
        if (nextEnd != null && (_scroll.offset - nextEnd).abs() < .5) break;
      } else if (refined?.exact == true &&
          (_scroll.offset -
                      refined!.offset.clamp(
                        _scrollChapterOrigin,
                        nextEnd ?? double.infinity,
                      ))
                  .abs() <
              .5) {
        break;
      }
    }
    _restoring = false;
    final actual = _scrollSourceFraction(_scroll.offset);
    if (actual != null) _reportChromeSourceProgress(actual);
    if (persist) _savePosition(notify: false);
  }

  void _toggleNightReading() {
    setState(() => _nightIconActivation++);
    final preferences = _readerPreferences;
    final dark = preferences.darkPaper(
      readerAppBrightness(context, widget.state) == Brightness.dark,
    );
    if (!dark) _dayPaper = preferences.paper;
    _applyReaderPreferences(
      preferences.copyWith(
        paper: dark ? _dayPaper ?? ReaderPaper.milk : ReaderPaper.night,
      ),
      true,
    );
  }

  void _jumpAdjacentChapter(int direction) {
    if (!_ready) return;
    _cancelExitRequest();
    _stopAutoScroll();
    _suspendListeningFollow();
    final target = _chapter + direction;
    if (target < 0 || target >= _sourceBook.chapters.length) return;
    if (_readium case final bridge?) {
      final animated = _readerPreferences.pageEffect != ReaderPageEffect.none &&
          !widget.state.reduceMotion && !MediaQuery.disableAnimationsOf(context);
      // Readium already has the publication and the chapter's start locator.
      // The visible locator updates the chapter only after the jump lands.
      unawaited(bridge.go(target, animated: animated));
      return;
    }
    _go(target, turnDirection: _paginated ? direction : 0);
  }

  void _jumpBookEdge(_ReaderBookEdge edge) {
    if (!_ready || _sourceBook.chapters.isEmpty) return;
    _cancelExitRequest();
    _stopAutoScroll();
    _suspendListeningFollow();
    final end = edge == _ReaderBookEdge.end;
    if (_readium case final bridge?) {
      final animated = _readerPreferences.pageEffect != ReaderPageEffect.none &&
          !widget.state.reduceMotion && !MediaQuery.disableAnimationsOf(context);
      unawaited(bridge.goBookEdge(end: end, animated: animated));
      return;
    }
    final chapter = end ? _sourceBook.chapters.length - 1 : 0;
    final fraction = end ? 1.0 : 0.0;
    if (chapter == _chapter) {
      unawaited(_seekProgress(fraction));
      return;
    }
    _go(
      chapter,
      position: ReadingPosition(
        chapter: chapter,
        chapterId: _sourceBook.chapters[chapter].id,
        offset: 0,
        fraction: fraction,
        fontSize: _fontSize,
        width: 0,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
      turnDirection: _paginated ? (end ? 1 : -1) : 0,
    );
  }

  Rect? get _readerDockAnchor {
    if (_chrome.value == 0) return null;
    final box = _readerDockKey.currentContext?.findRenderObject();
    final overlay = Navigator.of(context).overlay?.context.findRenderObject();
    if (box is! RenderBox ||
        overlay is! RenderBox ||
        !box.hasSize ||
        !box.attached) {
      return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(overlay),
      Offset.zero & box.size,
    );
  }

  Widget _readerAction({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    int activation = 0,
  }) => Expanded(
    child: Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: JellyTapSurface(
        key: key,
        onTap: onPressed,
        child: SizedBox(
          height: DockLayout.heightOf(context),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ArchiveIconContact(
                  pressed: false,
                  activation: activation,
                  child: ArchiveIcon(
                    icon,
                    size: DockLayout.iconSize,
                    color: onPressed == null
                        ? Theme.of(context).disabledColor
                        : null,
                  ),
                ),
                const SizedBox(height: DockLayout.labelGap),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ExcludeSemantics(
                      child: AppText(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: DockLayout.labelFontSize,
                          color: onPressed == null
                              ? Theme.of(context).disabledColor
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _readerBottomControls(BuildContext context) => ActiveListenableBuilder(
    listenable: Listenable.merge([
      widget.state.settingsChanges,
      widget.state.historyChanges,
    ]),
    builder: (context) {
      final generation = _contentGeneration;
      final dark = Theme.of(context).brightness == Brightness.dark;
      final dockAnimation = _chrome.drive(
        CurveTween(curve: const Interval(0, .90)),
      );
      final progressAnimation = _chrome.drive(
        CurveTween(curve: const Interval(.10, 1)),
      );
      return ValueListenableBuilder<bool>(
        valueListenable: _followPrompt,
        builder: (context, follow, controls) => ReaderFollowDock(
          visible: _listening != null && follow,
          chrome: _chrome,
          hiddenExtent: math.max(
            0,
            MediaQuery.viewPaddingOf(context).bottom +
                _readerPreferences.marginBottom +
                ReaderScrollLocation.extentOf(context) -
                readerDockBottomPadding(context) -
                (LocalPlatform.ios ? 0 : readerDockPaintPadding.bottom),
          ),
          reduceMotion: widget.state.reduceMotion,
          onEnable: _enableListeningFollow,
          controls: controls!,
        ),
        child: Listener(
          onPointerDown: (_) => _contentTapSurface.commitPreview(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_autoPaused)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassTextButton(
                      key: const ValueKey('reader-auto-resume'),
                      onPressed: _startAutoScroll,
                      child: AppText(_paginated ? '继续自动翻页' : '继续自动滚动'),
                    ),
                  ),
                ReaderChromeLayer(
                  animation: progressAnimation,
                  interactionThreshold: 0,
                  maintainSize: true,
                  slide: const Offset(0, 1.28),
                  curve: NovelMotion.settle,
                  scaleFrom: .90,
                  clip: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: DockLayout.widthFor(5) - 32,
                    ),
                    child: ReaderChromeValueBuilder(
                      visibility: progressAnimation,
                      valueListenable: _chromeSourceProgress,
                      builder: (context, source) {
                        final sourceFraction = _readium != null
                            ? (_nativeSeekPreview ?? _nativeFraction)
                            : !_paginated &&
                                  source?.chapter == _chapter &&
                                  source?.generation == _contentGeneration &&
                                  identical(source?.content, _currentContent)
                            ? source?.fraction
                            : null;
                        return ReaderChapterProgress(
                          key: ValueKey((
                            'reader-chrome-progress',
                            _sourceBook.chapters.isEmpty
                                ? 0
                                : _sourceBook.chapters[_chapter].id,
                          )),
                          compact: true,
                          chapterLabel: _readium?.chapterTitle ??
                              (_sourceBook.chapters.isEmpty
                                  ? '目录为空'
                                  : _chapterLabel(_chapter)),
                          position: _paginated || sourceFraction != null
                              ? _currentPosition()
                              : null,
                          progressFraction: sourceFraction,
                          onFind: _findInChapter,
                          onSeek: _commitChromeProgress,
                          onPrevious: _chapter > 0
                              ? () => _jumpAdjacentChapter(-1)
                              : null,
                          onNext: _chapter + 1 < _sourceBook.chapters.length
                              ? () => _jumpAdjacentChapter(1)
                              : null,
                          onBookStart: _sourceBook.chapters.isEmpty
                              ? null
                              : () => _jumpBookEdge(_ReaderBookEdge.start),
                          onBookEnd: _sourceBook.chapters.isEmpty
                              ? null
                              : () => _jumpBookEdge(_ReaderBookEdge.end),
                          onPreview: (value) {
                            if (generation == _contentGeneration) {
                              _previewChromeProgress(value);
                            }
                          },
                          onCommitted: (value) {
                            if (generation == _contentGeneration) {
                              _commitChromeProgress(value);
                            }
                          },
                          onPreviewChanged: (active) {
                            if (generation != _contentGeneration) return;
                            _chromeProgressActive = active;
                            _typographyPreviewing = active;
                            if (active) {
                              _clearReaderSelection();
                              _stopAutoScroll();
                              _suspendListeningFollow();
                              _clearBookmarkLanding();
                            }
                          },
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                ReaderChromeLayer(
                  animation: dockAnimation,
                  interactionThreshold: 0,
                  maintainSize: true,
                  slide: const Offset(0, 1),
                  curve: NovelMotion.settle,
                  scaleFrom: .96,
                  clip: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: DockLayout.widthFor(6),
                    ),
                    child: GlassMenuAnchor(
                      child: KeyedSubtree(
                        key: _readerDockKey,
                        child: LiquidGlass(
                          key: const ValueKey('reader-liquid-dock'),
                          radius: DockLayout.heightOf(context) / 2,
                          thickness: 16,
                          padding: const EdgeInsets.symmetric(
                            horizontal: DockLayout.horizontalInset,
                          ),
                          child: Row(
                            children: [
                              _readerAction(
                                key: const ValueKey('reader-catalogue-entry'),
                                icon: CupertinoIcons.list_bullet,
                                label: '目录',
                                onPressed: _sourceBook.chapters.isEmpty
                                    ? null
                                    : _catalogue,
                              ),
                              _readerAction(
                                key: const ValueKey('reader-bookmarks-entry'),
                                icon: CupertinoIcons.bookmark,
                                label: '书签',
                                onPressed: () => _settings(
                                  bookmarks: true,
                                  scope: ReaderToolsScope.bookmarks,
                                ),
                              ),
                              _readerAction(
                                key: const ValueKey('reader-settings-entry'),
                                icon: CupertinoIcons.textformat,
                                label: '外观',
                                onPressed: () => _settings(
                                  scope: ReaderToolsScope.appearance,
                                ),
                              ),
                              _readerAction(
                                key: const ValueKey('reader-operations-entry'),
                                icon: CupertinoIcons.slider_horizontal_3,
                                label: '操作',
                                onPressed: () => _settings(
                                  scope: ReaderToolsScope.operations,
                                ),
                              ),
                              _readerAction(
                                key: const ValueKey('reader-find-entry'),
                                icon: CupertinoIcons.search,
                                label: '查找',
                                onPressed: _sourceBook.chapters.isEmpty
                                    ? null
                                    : _findInChapter,
                              ),
                              _readerAction(
                                key: const ValueKey('reader-night-entry'),
                                icon: dark
                                    ? CupertinoIcons.sun_max
                                    : CupertinoIcons.moon,
                                label: dark ? '日间' : '夜读',
                                activation: _nightIconActivation,
                                onPressed: _toggleNightReading,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  Widget _readerScrollInformation({bool footer = false}) => ActiveListenableBuilder(
    listenable: widget.state.readerSettingsChanges,
    builder: (context) {
      if (_paginated && _readium == null) return const SizedBox.shrink();
      final preferences = _readerPreferences;
      if (footer &&
          !preferences.showChapterInfo &&
          !preferences.showReadingProgress)
        return const SizedBox.shrink();
      if (!footer && !preferences.showReaderStatus) {
        return const SizedBox.shrink();
      }
      final safe = MediaQuery.viewPaddingOf(context);
      final generation = _contentGeneration, chapterIndex = _chapter;
      final statusInsets = !footer && preferences.hideSystemStatus
          ? ReaderStatusFooter.horizontalInsetsFor(
              context,
              extra: preferences.statusSideInset,
              fontSize: preferences.statusFontSize,
            )
          : EdgeInsets.zero;
      return Positioned(
        top: footer ? null : preferences.statusTopOffset,
        bottom: footer ? safe.bottom + preferences.marginBottom : null,
        left: safe.left,
        right: safe.right,
        height: footer
            ? ReaderScrollLocation.extentOf(context)
            : ReaderStatusFooter.heightFor(
                context,
                fontSize: preferences.statusFontSize,
              ),
        child: ReaderLocationLayer(
          chrome: _chrome,
          interactive: !footer,
          child: RepaintBoundary(
            child: !footer
                ? Padding(
                    padding: EdgeInsets.only(
                      left: math.max(
                        preferences.leftMargin,
                        statusInsets.left - safe.left,
                      ),
                      right: math.max(
                        preferences.rightMargin,
                        statusInsets.right - safe.right,
                      ),
                    ),
                    child: ReaderStatusFooter(
                      compact: true,
                      statusBand: true,
                      fontSize: preferences.statusFontSize,
                      ink: Theme.of(context).colorScheme.onSurface,
                      showBattery: true,
                    ),
                  )
                : ReaderScrollLocation(
                    key: ValueKey(
                      'reader-scroll-${footer ? 'footer' : 'location'}-$_contentGeneration',
                    ),
                    controller: _scroll,
                    externalProgress: _readium?.progress,
                    title:
                        _readium?.chapterTitle ??
                        _chapterLabel(_chapter, numbered: true),
                    showTitle: preferences.showChapterInfo,
                    showProgress: preferences.showReadingProgress,
                    bookTitle: null,
                    footer: footer,
                    showClock: !footer,
                    showBattery: preferences.hideSystemStatus,
                    statusFontSize: footer ? null : preferences.statusFontSize,
                    statusBand: !footer,
                    transparentPaper:
                        preferences.backgroundImage != null || _readium != null,
                    chrome: _chrome,
                    reduceMotion: widget.state.reduceMotion,
                    sourceFraction: _scrollSourceFraction,
                    onFractionChanged: !footer
                        ? null
                        : (value) {
                            if (generation == _contentGeneration &&
                                chapterIndex == _chapter) {
                              _reportChromeSourceProgress(value);
                            }
                          },
                    sourceTitle: _readium == null && _authoredDirectory
                        ? (offset) {
                            final anchor = _paragraphRegistry.capture(
                              offset + _readingInset,
                              clampToLast: true,
                            );
                            if (anchor == null) return null;
                            final textOffset =
                                _paragraphRegistry.captureTextOffset(
                                  anchor.index,
                                  offset + _readingInset,
                                ) ??
                                0;
                            return readerInformationTitle(
                              _sourceBook.readingTitleFor(
                                _chapter,
                                paragraph: anchor.index,
                                offset: textOffset,
                              ),
                              _sourceBook.directoryIndexFor(
                                    _chapter,
                                    paragraph: anchor.index,
                                    offset: textOffset,
                                  ) +
                                  1,
                            );
                          }
                        : null,
                    margin: EdgeInsets.only(
                      left: math.max(
                        preferences.leftMargin,
                        statusInsets.left - safe.left,
                      ),
                      right: math.max(
                        preferences.rightMargin,
                        statusInsets.right - safe.right,
                      ),
                    ),
                    ink: Theme.of(context).colorScheme.onSurface,
                    paper: _readium?.pagePaper ?? Theme.of(context).colorScheme.surface,
                  ),
          ),
        ),
      );
    },
  );

  Widget _readerScaffold(
    BuildContext context,
    NovelChapter chapter,
  ) => Scaffold(
    // The catalogue owns the keyboard inset; keep the obscured article and
    // its saved scroll geometry fixed while searching in the drawer.
    resizeToAvoidBottomInset: false,
    body: Atmosphere(
      shareGlass: true,
      archiveBackdrop: false,
      child: Stack(
        children: [
          ReaderScreenBinding(
            state: widget.state,
            bookId: widget.novel.id,
            onPage: _pageBy,
            readerOverlayOpen: () =>
                _toolsOpen || _catalogueOpen || _findOpen || _noteOpen,
          ),
          Positioned.fill(
            child: NativeGlassGroup(
              enabled: false,
              inherit: false,
              child: ReaderArticleBoundary(
                key: const ValueKey('reader-article-boundary'),
                child: ColoredBox(
                  color: readerFollowsSystemPalette(widget.state, _readerPreferences)
                      ? Theme.of(context).colorScheme.surface
                      : _readium?.pagePaper ?? Theme.of(context).colorScheme.surface,
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                          _pageBy(1),
                      const SingleActivator(LogicalKeyboardKey.space): () =>
                          _pageBy(1),
                      const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                          _pageBy(-1),
                      const SingleActivator(LogicalKeyboardKey.home): () =>
                          _seekProgress(0),
                      const SingleActivator(LogicalKeyboardKey.end): () =>
                          _seekProgress(1),
                      const SingleActivator(
                        LogicalKeyboardKey.keyF,
                        control: true,
                      ): _findInChapter,
                      const SingleActivator(
                        LogicalKeyboardKey.keyF,
                        meta: true,
                      ): _findInChapter,
                    },
                    child: Focus(
                      autofocus: true,
                      child: Semantics(
                        customSemanticsActions: {
                          const CustomSemanticsAction(label: '切换阅读控件'):
                              _toggleChrome,
                        },
                        child: ReaderResumeTransition(
                          animation: _resumeArticle,
                          child: _readium != null
                            ? _nativeBody(context)
                            : ReaderSelection(
                                controller: _selection,
                                vertical: _readerMode == ReaderMode.vertical,
                                onBookmark: _saveQuote,
                                onDictionary: _lookupQuote,
                                onIllustrations: _volumeIllustrations,
                                onSelect: () {
                                  _stopAutoScroll();
                                  _suspendListeningFollow();
                                },
                                child: ReaderTouchSurface(
                                  canRecord: () =>
                                      _activityEligible && !_selection.value,
                                  child: ReaderTapSurface(
                                    key: const ValueKey('reader-content-tap'),
                                    controller: _contentTapSurface,
                                    onTapUp: _contentTap,
                                    onPreview: _previewContentTap,
                                    child: _article(context, chapter),
                                  ),
                                ),
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: ReaderChromeLayer(
              key: const ValueKey('reader-chrome-edge-blur'),
              animation: _chrome,
              child: ReaderEdgeBlur(
                animation: _chrome,
                topInset:
                    _readerHeaderTop(context) -
                    MediaQuery.viewPaddingOf(context).top,
                headerExtent: _readerHeaderExtent(context),
                compact: _hideSystemStatus,
                blurBottom: true,
              ),
            ),
          ),
          if (LocalPlatform.readerAppearance)
            Positioned(
              left: 0,
              width: 20,
              top: MediaQuery.paddingOf(context).top + 80,
              bottom: MediaQuery.paddingOf(context).bottom + 116,
              child: ReaderBrightnessGesture(
                state: widget.state,
                bookId: widget.novel.id,
                onChanged: _applyReaderPreferences,
                onExitSwipe: LocalPlatform.ios ? _requestExit : null,
              ),
            ),
          _readerScrollInformation(),
          if (_usesOnlineChapterTitles && !_paginated)
            FutureBuilder<Object?>(
              future: _content,
              builder: (context, snapshot) => _readerScrollInformation(footer: true),
            )
          else
            _readerScrollInformation(footer: true),
          Positioned(top: 0, left: 0, right: 0, child: _readerHeader(context)),
          if (_canHandoff(context))
            _readerHeaderAction(
              context,
              layerKey: const ValueKey('reader-chrome-handoff'),
              child: ReaderHeaderActionChip(
                key: const ValueKey('reader-header-handoff'),
                icon: CupertinoIcons.device_laptop,
                label: '在其他设备上续读',
                onPressed: _openHandoff,
              ),
            )
          else if (_readerOnlineSource case final source?
              when source.community(_sourceBook.id)?.hasReviews==true ||
                  source.community(_sourceBook.id)?.hasChapterReviews==true)
            _readerReviewAction(source),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                MediaQuery.paddingOf(context).left,
                0,
                MediaQuery.paddingOf(context).right,
                readerDockBottomPadding(context) -
                    (LocalPlatform.ios ? readerDockPaintPadding.bottom : 0),
              ),
              child: Padding(
                key: const ValueKey('reader-chrome-dock'),
                padding: readerDockPaintPadding,
                child: _readerBottomControls(context),
              ),
            ),
          ),
          if (_readium != null)
            Positioned.fill(
              child: ValueListenableBuilder(
                valueListenable: _nativeSelection,
                builder: (context, selected, _) => selected == null
                    ? const SizedBox.shrink()
                    : ReaderSelectionOverlay(
                        handles: selected.handles,
                        onMove: _readium!.moveSelection,
                        onDismiss: _clearReaderSelection,
                        bounds: selected.bounds,
                        onAction: (action) => _nativeAction(action, selected.text),
                      ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _scrollHeading(
    int index,
    ReaderPreferences prefs,
    Color ink, {
    bool continuation = false,
    bool showTitle = true,
  }) => Padding(
    padding: EdgeInsets.fromLTRB(
      prefs.leftMargin,
      continuation ? 24 : 0,
      prefs.rightMargin,
      28,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            AppText(
              _authoredDirectory
                  ? '目录 ${_sourceBook.directoryIndexFor(index) + 1} / ${_sourceBook.directory.length}'
                  : '第 ${index + 1} 章',
              style: TextStyle(
                color: ink.withValues(alpha: .65),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: ArchiveCode(
                  _authoredDirectory
                      ? 'EPUB / TEXT'
                      : 'CH.${(index + 1).toString().padLeft(3, '0')} / TEXT',
                  color: ink.withValues(alpha: .65),
                ),
              ),
            ),
          ],
        ),
        if (showTitle) ...[
          const SizedBox(height: 12),
          AppText(
            _sourceBook.readingTitleFor(index),
            key: ValueKey(
              index == _chapter
                  ? 'reader-chapter-title'
                  : 'reader-chapter-title-$index',
            ),
            style: TextStyle(
              color: ink,
              fontSize: 23,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    ),
  );

  Widget _scrollFailure(int chapter, Object? error, VoidCallback retry) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      AppText(error is FormatException ? error.message : '章节加载失败'),
      if (error case final LocalTextReferenceFailure failure)
        if (widget.repository case final OfflineNovelRepository repo
            when repo.local != null)
          LocalTextRecovery(
            books: repo.local!,
            bookId: failure.bookId,
            onChanged: retry,
          ),
      GlassTextButton(onPressed: retry, child: const AppText('重试')),
      if (widget.repository case OfflineNovelRepository(
        offline: false,
        remote: AutoNovelRepository(
          novalPie: final source?,
          novalPieSession: final session?,
        ),
      ) when source.owns(widget.novel.id))
        GlassTextButton(
          onPressed: () async {
            final result = await pushNovelPage<bool>(
              context,
              NovalPieChapterPage(
                session: session,
                page: source.siteChapter(
                  widget.novel.id,
                  _sourceBook.chapters[chapter].id,
                ),
              ),
              reduceMotion: widget.state.reduceMotion,
            );
            if (mounted && result == true) retry();
          },
          child: const AppText('打开官网本章'),
        ),
    ],
  );

  Widget _scrollParagraph(
    BuildContext context,
    int chapter,
    ReaderContent content,
    int row,
    TextStyle style,
  ) {
    final prefs = _readerPreferences, paragraphs = content.paragraphs;
    final index = content.readingOrder?[row] ?? row;
    final registry = _scrollStream.registryFor(chapter)!;
    final cacheKey = (chapter, index, content, registry);
    if (_paragraphWidgets.remove(cacheKey) case final cached?) {
      _paragraphWidgets[cacheKey] = cached;
      return cached;
    }
    final body = _paragraphContent(
      paragraphs,
      index,
      style,
      content: content,
      sourceChapter: chapter,
    );
    Widget prose = Padding(
      padding: EdgeInsets.only(
        top: (content.formats[index] ?? const ReaderRichParagraph()).gapBefore(
          row == 0
              ? null
              : (content.formats[content.readingOrder?[row - 1] ?? row - 1] ??
                    const ReaderRichParagraph()),
          font: MediaQuery.textScalerOf(context).scale(style.fontSize ?? 19),
          lineHeight: style.height ?? 1.72,
          width:
              MediaQuery.sizeOf(context).width -
              prefs.leftMargin -
              prefs.rightMargin,
          defaultGap: prefs.paragraphGap,
          overrideGap: prefs.paragraphGapOverride,
        ),
        bottom: row + 1 == (content.readingOrder?.length ?? paragraphs.length)
            ? prefs.paragraphGap
            : 0,
      ),
      child: ValueListenableBuilder<int?>(
        valueListenable: _bookmarkLanding,
        child: _listening == null
            ? body
            : ListeningParagraphHighlight(
                controller: _listening!,
                novelId: widget.novel.id,
                chapter: chapter,
                chapterId: _sourceBook.chapters[chapter].id,
                paragraph: index,
                onDoubleTap: () =>
                    _doubleTapListeningParagraph(index, sourceChapter: chapter),
                interactive:
                    readerIllustrationUrl(paragraphs[index]) == null &&
                    paragraphs[index].trim() != '[插图]' &&
                    hasSpeechText(paragraphs[index]),
                child: body,
              ),
        builder: (context, selected, child) =>
            selected == index && chapter == _chapter
            ? ReaderLandingHighlight(
                reduceMotion: widget.state.reduceMotion,
                child: child!,
              )
            : child!,
      ),
    );
    if (chapter == _scrollStream.originChapter) {
      prose = LoadedContentItem(
        key: ValueKey('reader-paragraph-reveal-$index'),
        index: row - _chapterRevealFirst,
        animation: _chapterReveal,
        placeholder: const LoadingSkeleton(layout: SkeletonLayout.reader),
        child: prose,
      );
    }
    final child = Padding(
      padding: EdgeInsets.only(
        left: prefs.leftMargin,
        right: prefs.rightMargin,
      ),
      child: content.inlineOwners.containsKey(index)
          ? body
          : ReaderParagraph(
              key: ValueKey('paragraph-anchor-$chapter-$index'),
              registry: registry,
              index: index,
              textOffset: prefs.indent ? readerIndentLength : 0,
              child: prose,
            ),
    );
    if (_paragraphWidgets.length >= 96) {
      _paragraphWidgets.remove(_paragraphWidgets.keys.first);
    }
    return _paragraphWidgets[cacheKey] = child;
  }

  Widget _scrollArticle(
    ReaderPreferences prefs,
    Color ink,
    TextStyle style,
    ReaderContent? content,
    Object? error,
  ) {
    final safe = MediaQuery.viewPaddingOf(context);
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        if (notification is ScrollStartNotification) {
          _idleSave?.cancel();
          if (notification.dragDetails != null) {
            _scrollAdvanceOrigin = notification.metrics.pixels;
            _chapterOverscroll = 0;
            _cancelExitRequest();
            _stopAutoScroll();
            _suspendListeningFollow(userDrag: true);
            _clearBookmarkLanding();
            _restoreTicket++;
            _restorePending = null;
            _restoring = false;
            _revealChapter();
          }
        } else if (notification is OverscrollNotification &&
            notification.dragDetails != null) {
          final delta = notification.overscroll;
          if (_chapterOverscroll.sign != delta.sign) _chapterOverscroll = 0;
          _chapterOverscroll += delta;
        } else if (notification is ScrollEndNotification) {
          final origin = _scrollAdvanceOrigin;
          _scrollAdvanceOrigin = null;
          if (origin != null &&
              _activityEligible &&
              (notification.metrics.pixels - origin).abs() >=
                  math.max(
                    80.0,
                    notification.metrics.viewportDimension * .35,
                  )) {
            _verifiedReading.advance();
          }
          final direction = _chapterOverscroll.abs() >= 36
              ? _chapterOverscroll.sign.toInt()
              : 0;
          _chapterOverscroll = 0;
          if (prefs.chapterEntrance && direction != 0) {
            _continueChapter(direction);
          } else if (direction > 0 &&
              notification.metrics.extentAfter < 1 &&
              _chapter == _sourceBook.chapters.length - 1) {
            unawaited(_completeReadingAtEnd());
          } else {
            _saveWhenIdle();
          }
        }
        return false;
      },
      child: Padding(
        padding: _readerViewportInsets(context, prefs),
        child: ClipRect(
          key: const ValueKey('reader-scroll-safe-viewport'),
          child: content == null
              ? CustomScrollView(
                  key: const ValueKey('reader-scroll'),
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: _scrollHeading(_chapter, prefs, ink),
                    ),
                    SliverToBoxAdapter(
                      child: error == null
                          ? Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: prefs.leftMargin,
                              ),
                              child: const ReaderSkeleton(),
                            )
                          : _scrollFailure(
                              _chapter,
                              error,
                              () => setState(() {
                                _content = _loadContent();
                              }),
                            ),
                    ),
                  ],
                )
              : ReaderScrollStream<_PreparedReaderChapter>(
                  controller: _scrollStream,
                  scroll: _scroll,
                  deferPreparation: true,
                  continuous: !prefs.chapterEntrance,
                  identity: _contentGeneration,
                  geometry: (
                    prefs.layoutKey,
                    _displaySpec,
                    _fontSize,
                    _lineHeight,
                    _readerFontId,
                    _layoutWidth,
                    _layoutTextScale,
                    prefs.hideSystemStatus,
                    prefs.showStatusInfo,
                  ),
                  chapter: _chapter,
                  data: (
                    content: content,
                    unfiltered: _unfilteredContent ?? content,
                  ),
                  chapterCount: _sourceBook.chapters.length,
                  readingInset: _readingInset,
                  canAdopt: () =>
                      !_restoring &&
                      !_chromeProgressActive &&
                      !_selection.value &&
                      !_toolsOpen &&
                      !_catalogueOpen &&
                      !_findOpen &&
                      !_noteOpen &&
                      _listeningScrollSceneActive,
                  rowCount: (data) =>
                      data.content.readingOrder?.length ??
                      data.content.paragraphs.length,
                  load: _prepareDisplayContent,
                  onChapterChanged: _adoptScrollChapter,
                  pendingBuilder: (context, chapter, error, retry) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 12,
                    ),
                    child: error != null
                        ? _scrollFailure(chapter, error, retry)
                        : !isLocalBook(widget.novel.id)
                        ? const SizedBox(height: 72, child: ReaderLoadingIndicator())
                        : const SizedBox(
                            height: 72,
                            child: LoadingSkeleton(
                              layout: SkeletonLayout.inline,
                              label: '正在接续章节',
                            ),
                          ),
                  ),
                  itemBuilder: (context, chapter, data, row) {
                    if (row < 0) {
                      if (_usesOnlineChapterTitles) {
                        return const SizedBox.shrink();
                      }
                      return _scrollHeading(
                        chapter,
                        prefs,
                        ink,
                        continuation: chapter != _scrollStream.originChapter,
                        showTitle:
                            !isLocalBook(widget.novel.id) ||
                            !readerHasLeadingChapterTitle(
                              data.content,
                              appText(
                                context,
                                _sourceBook.readingTitleFor(chapter),
                              ),
                            ),
                      );
                    }
                    final count =
                        data.content.readingOrder?.length ??
                        data.content.paragraphs.length;
                    if (row < count) {
                      return _scrollParagraph(
                        context,
                        chapter,
                        data.content,
                        row,
                        style,
                      );
                    }
                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                        0,
                        12,
                        0,
                        chapter + 1 == _sourceBook.chapters.length
                            ? 48 +
                                  prefs.marginBottom +
                                  (LocalPlatform.ios ? safe.bottom : 0)
                            : 12,
                      ),
                      child: chapter + 1 < _sourceBook.chapters.length
                          ? Center(
                              child: prefs.chapterEntrance
                                  ? GlassTextButton(
                                      onPressed: () => _continueChapter(1),
                                      child: const AppText('下一章'),
                                    )
                                  : const SizedBox(width: 30, child: Divider()),
                            )
                          : const Center(
                              child: AppText(
                                '已读至当前目录末章',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                    );
                  },
                ),
        ),
      ),
    );
  }

  bool get _usesOnlineChapterTitles =>
      SourceExtensions.owns(widget.novel.id) ||
      AutoNovelRepository.isBookId(widget.novel.id) ||
      NovalPieRepository.isBookId(widget.novel.id);

  String _chapterLabel(
    int index, {
    ReaderTextAnchor? anchor,
    bool numbered = false,
  }) {
    if (_usesOnlineChapterTitles) {
      final content = index == _chapter
          ? _currentContent
          : _cachedDisplay(index)?.content;
      if (content != null && content.formats[0]?.alignment == 'center') {
        return content.paragraphs.first;
      }
      return _sourceBook.chapters[index].title;
    }
    final paragraph = anchor?.paragraph ?? 0;
    final offset = anchor?.offset ?? 0;
    final title = _sourceBook.readingTitleFor(index, paragraph: paragraph, offset: offset);
    return numbered
        ? readerInformationTitle(
            title,
            _sourceBook.directoryIndexFor(index, paragraph: paragraph, offset: offset) + 1,
          )
        : title;
  }

  Widget _article(BuildContext context, NovelChapter chapter) => AnimatedBuilder(
    animation: widget.state.readerSettingsChanges,
    builder: (context, child) =>
        FutureBuilder<({ReaderContent? content, Object? error})>(
          future: _content,
          builder: (context, snapshot) {
            final prefs = _readerPreferences;
            final ink = readerArticleInk(context);
            final chapterIndex = _chapter;
            _layoutKey =
                _currentContent?.layoutKey(prefs.layoutKey) ?? prefs.layoutKey;
            _layoutTextScale =
                MediaQuery.textScalerOf(context).scale(_fontSize) / _fontSize;
            // Scroll offsets are relative to the inset, clipped viewport, not the
            // status bar. Keep that band clear even after all glass is hidden.
            _readingInset = _scrollReadingInset(prefs);
            final content = _currentContent;
            final ready = content != null;
            final online = !isLocalBook(widget.novel.id);
            final failed =
                snapshot.connectionState == ConnectionState.done &&
                (snapshot.hasError || snapshot.data?.error != null);
            _ready = ready;
            if (ready) {
              _restoreAfterLayout();
              _scheduleChromeHint();
            }
            final paragraphs = ready ? content.paragraphs : const <String>[];
            _paragraphCount = paragraphs.length;
            // Pagination must measure the exact resolved style that Text paints,
            // including the theme's leading distribution and fallback metrics.
            // Android emoji/CJK fallback otherwise makes the final line taller
            // than the fragment measured with a standalone partial TextStyle.
            final paragraphStyle = DefaultTextStyle.of(context).style
                .merge(
                  TextStyle(
                    fontFamily: _readerFontFamily ?? 'Roboto',
                    fontSize: _fontSize,
                    height: _lineHeight,
                    letterSpacing: prefs.letterSpacing,
                    fontWeight: prefs.textWeight.weight,
                    color: ink,
                  ),
                )
                .copyWith(inherit: false);
            final rowSpec = (
              _contentGeneration,
              paragraphStyle,
              prefs.indent,
              prefs.justify,
              prefs.paragraphGap,
              prefs.paragraphGapOverride,
              _fontSize,
              _listening,
              _chapterRevealFirst,
              _illustrationsRefreshing,
              widget.state.reduceMotion,
            );
            if (_paragraphWidgetSpec != rowSpec) {
              _paragraphWidgetSpec = rowSpec;
              _paragraphWidgets.clear();
            }
            // Share the same viewport with scrolling and the Readium surface.
            final viewportInsets = _readerViewportInsets(context, prefs);
            final pagedPadding = viewportInsets.copyWith(
              left: viewportInsets.left + prefs.leftMargin,
              right: viewportInsets.right + prefs.rightMargin,
            );
            ReaderPagedChapter? adjacent(int direction) {
              final index = _chapter + direction;
              if (index < 0 || index >= _sourceBook.chapters.length) {
                return null;
              }
              final display = _cachedDisplay(index);
              if (display == null) return null;
              return ReaderPagedChapter(
                key: (widget.novel.id, index),
                content: display.content,
                title: _chapterLabel(index, numbered: true),
                titleForAnchor: (anchor) =>
                    _chapterLabel(index, anchor: anchor, numbered: true),
                pageBuilder: (page) => _pagedLeaf(
                  page,
                  paragraphStyle,
                  source: display.content,
                  sourceChapter: index,
                ),
                pageBuilderKey: (
                  display.content,
                  paragraphStyle,
                  prefs.indent,
                  prefs.justify,
                  prefs.paragraphGap,
                  prefs.paragraphGapOverride,
                  _listening,
                ),
              );
            }

            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: novelSystemUiStyle(
                Theme.of(context).brightness,
              ),
              child: ReaderBackground(
                store: widget.state.backgrounds,
                preferences: prefs,
                paper: Theme.of(context).colorScheme.surface,
                reduceMotion: widget.state.reduceMotion,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DefaultTextStyle.merge(
                      style: TextStyle(color: ink),
                      child: online && !ready && !failed
                          ? const ReaderLoadingIndicator()
                          : _paginated && !ready && !failed
                          ? ReaderPageSkeleton(
                              title: _chapterLabel(chapterIndex),
                              padding: pagedPadding,
                              style: paragraphStyle,
                              vertical: prefs.mode == ReaderMode.vertical,
                              margin: prefs.bindingMargin,
                            )
                          : _paginated && ready
                          ? ReaderPagedView(
                              key: const ValueKey('reader-pages'),
                              chapterKey: (widget.novel.id, _chapter),
                              chapterTurnDirection: _chapterTurnDirection,
                              previousChapter: adjacent(-1),
                              nextChapter: adjacent(1),
                              onChapterTurned: _adoptPagedChapter,
                              content: content,
                              controller: _paged,
                              preferences: prefs,
                              paper: Theme.of(context).colorScheme.surface,
                              style: paragraphStyle,
                              title: chapter.title,
                              useReaderLoadingIndicator: online,
                              bookTitle: _sourceBook.title,
                              chrome: _chrome,
                              titleForAnchor: (anchor) =>
                                  _chapterLabel(
                                    chapterIndex,
                                    anchor: anchor,
                                    numbered: true,
                                  ),
                              position: _restorePending,
                              preservePositionStart: _restoreAlignStart,
                              padding: pagedPadding,
                              reduceMotion: widget.state.reduceMotion,
                              onReady: _pagedReady,
                              onChanged: _pagedReadingChanged,
                              onUserScroll: () {
                                _armPageAdvance();
                                _chapterSwitchTicket++;
                                _pendingChapter.value = null;
                                _cancelExitRequest();
                                _stopAutoScroll();
                                _suspendListeningFollow(userDrag: true);
                                _clearBookmarkLanding();
                              },
                              onBoundary: _pageBy,
                              pageBuilder: (page) => _pagedLeaf(
                                page,
                                paragraphStyle,
                                source: content,
                                sourceChapter: chapterIndex,
                              ),
                              pageBuilderKey: rowSpec,
                              backgroundBuilder: (child) => ReaderBackground(
                                store: widget.state.backgrounds,
                                preferences: prefs,
                                paper: Theme.of(context).colorScheme.surface,
                                reduceMotion: widget.state.reduceMotion,
                                child: child,
                              ),
                            )
                          : _scrollArticle(
                              prefs,
                              ink,
                              paragraphStyle,
                              content,
                              snapshot.data?.error ?? snapshot.error,
                            ),
                    ),
                    if (online && ready)
                      ValueListenableBuilder<int?>(
                        valueListenable: _pendingChapter,
                        builder: (context, pending, _) => pending == null
                            ? const SizedBox.shrink()
                            : const IgnorePointer(
                                child: Align(
                                  alignment: Alignment(0, .7),
                                  child: SizedBox.square(
                                    dimension: 60,
                                    child: ReaderLoadingIndicator(),
                                  ),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
  );

  Future<void> _settings({
    bool bookmarks = false,
    String? initialTab,
    ReaderToolsScope scope = ReaderToolsScope.all,
    bool fromDock = true,
  }) async {
    _cancelExitRequest();
    if (_toolsOpen || _catalogueOpen || _findOpen) return;
    _clearReaderSelection();
    _stopAutoScroll();
    _toolsOpen = true;
    _followTicket++;
    _followScroll.cancel();
    final position = _currentPosition();
    final anchor = fromDock ? _readerDockAnchor : null;
    final dock = !fromDock || _chrome.value == 0
        ? null
        : _readerDockKey.currentContext;
    final maxHeight = math.min(760.0, MediaQuery.sizeOf(context).height * .86);

    Future<ReaderToolAction?> openTools(
      BuildContext menuContext, {
      String? appearanceCategory,
    }) async {
      final preview = ValueNotifier(false);
      final isCategory = appearanceCategory != null;
      try {
        return await showJellySheet<ReaderToolAction>(
          context: menuContext,
          anchor: anchor,
          sourceContext: dock,
          stackOnParentSheet: isCategory,
          reduceMotion: widget.state.effectiveReduceMotion,
          previewing: preview,
          maxWidth: 720,
          maxHeight: maxHeight,
          surfaceWrapper: _readerSurface,
          builder: (context) => ReaderTools(
            novel: _sourceBook,
            state: widget.state,
            position: position,
            onAddBookmark: _addBookmark,
            rangeContextResolver: _annotationRangeContext,
            onFontSize: (value) => _applyTypography(fontSize: value),
            onLineHeight: (value) => _applyTypography(lineHeight: value),
            onFontPreview: (value) =>
                _applyTypography(fontSize: value, persist: false),
            onLineHeightPreview: (value) =>
                _applyTypography(lineHeight: value, persist: false),
            onPreviewChanged: (value) {
              _typographyPreviewing = value;
              preview.value = value;
            },
            onReset: () async {
              await _applyTypography(fontSize: 19, lineHeight: 1.72);
              if (!mounted) return;
              await _applyReaderPreferences(
                _readerPreferences.copyWith(
                  margin: 26,
                  marginTop: ReaderPreferences.defaultVerticalMargin,
                  marginBottom: ReaderPreferences.defaultVerticalMargin,
                  paragraphGap: 12,
                  paragraphGapOverride: false,
                  letterSpacing: .1,
                  textWeight: ReaderTextWeight.regular,
                  indent: false,
                  justify: false,
                ),
                true,
              );
            },
            initialBookmarks: bookmarks,
            initialTab: appearanceCategory ?? initialTab,
            scope: scope,
            appearanceCategoryRoute: isCategory,
            onAppearanceCategory:
                !isCategory && scope == ReaderToolsScope.appearance
                ? (category, categoryContext) async {
                    final action = await openTools(
                      categoryContext,
                      appearanceCategory: category,
                    );
                    if (action != null && categoryContext.mounted) {
                      Navigator.pop(categoryContext, action);
                    }
                  }
                : null,
            canHandoff: _canHandoff(context),
            listeningBuilder: _listening == null
                ? null
                : (sheetContext) => ListeningPanel(
                    controller: _listening!,
                    novel: _sourceBook,
                    chapter: _chapter,
                    paragraph: position?.paragraphIndex ?? 0,
                    embedded: true,
                    languages: _unfilteredContent?.languages ?? const {},
                    onOpenReader: (target) async {
                      final route = ModalRoute.of(sheetContext);
                      Navigator.pop(sheetContext);
                      if (route != null) await route.completed;
                      if (mounted) await _openListeningReader(target);
                    },
                  ),
            onPreferencesChanged: _applyReaderPreferences,
            onApplyToAllChanged: _applyAppearanceScope,
            onReaderTypefaceChanged: _applyReaderTypeface,
            languages: _unfilteredContent?.languages ?? const {},
            onHiddenLanguagesChanged: _applyHiddenLanguages,
            onIllustrations: isLocalBook(widget.novel.id)
                ? null
                : () => Navigator.pop(context, const ReaderOpenIllustrations()),
          ),
        );
      } finally {
        _typographyPreviewing = false;
        preview.dispose();
      }
    }

    try {
      final action = await openTools(context);
      if (!mounted) return;
      await _handleReaderAction(action);
      if (mounted && _readium != null) {
        _nativeMarksKey = null;
        setState(() {});
      }
    } finally {
      _toolsOpen = false;
      _typographyPreviewing = false;
      _listeningTarget = null;
      if (mounted) _listeningChanged();
      _savePosition(notify: false);
    }
  }

  Future<void> _handleReaderAction(ReaderToolAction? action) async {
    switch (action) {
      case ReaderEnterFocus():
        _showChrome(false);
      case ReaderSeekProgress(:final fraction):
        await _seekProgress(fraction);
      case ReaderSeekBookProgress(:final chapter, :final fraction):
        if (chapter == _chapter) {
          await _seekProgress(fraction);
        } else {
          _go(
            chapter,
            position: ReadingPosition(
              chapter: chapter,
              chapterId: _sourceBook.chapters[chapter].id,
              offset: 0,
              fraction: fraction,
              contentRevision: 'current',
              fontSize: _fontSize,
              width: 0,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
      case ReaderOpenBookmark(:final bookmark):
        final chapter = widget.state.chapterForPosition(
          _sourceBook,
          bookmark.position,
        );
        if (chapter != null) {
          if (_readium != null && await _readium!.openBookmark(bookmark.id)) {
            _nativeLocationChanging = true;
            _go(chapter, position: bookmark.position, highlightBookmark: true);
            _nativeLocationChanging = false;
          } else {
            _go(chapter, position: bookmark.position, highlightBookmark: true);
          }
        }
      case ReaderOpenFind():
        // The settings surface has fully collapsed before opening the next.
        _toolsOpen = false;
        await _findInChapter();
      case ReaderOpenListening():
        _toolsOpen = false;
        await _settings(scope: ReaderToolsScope.listening, fromDock: false);
      case ReaderStartAutoScroll():
        _toolsOpen = false;
        _startAutoScroll();
      case ReaderOpenIllustrations():
        _toolsOpen = false;
        await _openIllustrationLayout();
      case ReaderOpenHandoff():
        _toolsOpen = false;
        await _openHandoff();
      case null:
        break;
    }
  }

  Future<void> _openHandoff() async {
    if (_toolsOpen || _catalogueOpen || _findOpen || _detailsOpen) return;
    final sync = LanSyncScope.maybeOf(context);
    final position = _currentPosition();
    if (sync == null || position == null || !_canHandoff(context)) return;
    _cancelExitRequest();
    _clearReaderSelection();
    _stopAutoScroll();
    _followTicket++;
    _followScroll.cancel();
    _toolsOpen = true;
    try {
      await showJellySheet<void>(
        context: context,
        reduceMotion: widget.state.reduceMotion,
        surfaceWrapper: _readerSurface,
        builder: (_) => LanSendBookSheet(
          sync: sync,
          book: _sourceBook,
          position: position,
          locator: _readium?.locator?.toJson(),
          reduceMotion: widget.state.reduceMotion,
        ),
      );
    } finally {
      _toolsOpen = false;
      if (mounted) _savePosition(notify: false);
    }
  }

  void _showFindMatch(ReaderMatch match) {
    if (_readium != null &&
        _currentContent != null &&
        match.paragraph < _currentContent!.paragraphs.length) {
      final text = _currentContent!.paragraphs[match.paragraph];
      final first = match.start.clamp(0, text.length),
          last = match.end.clamp(0, text.length);
      final selected = text.substring(first, last);
      final before = text.substring(math.max(0, first - 100), first);
      final after = text.substring(last, math.min(text.length, last + 100));
      final mark = _readium!.mark(
        id: 'search',
        chapter: _chapter,
        text: selected,
        before: before,
        after: after,
      );
      unawaited(
        _readium!.decorations('wenku-search', [if (mark != null) mark]),
      );
      unawaited(
        _readium!.go(_chapter, text: selected, before: before, after: after),
      );
    }
    _highlightTimer?.cancel();
    _findMatch.value = ReaderMatch(
      match.paragraph,
      match.start,
      match.end,
      chapter: _chapter,
    );
    _highlightTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        _findMatch.value = null;
        if (_readium != null)
          unawaited(_readium!.decorations('wenku-search', []));
      }
    });
  }

  Future<void> _findInChapter({bool wholeBook = false}) async {
    _cancelExitRequest();
    if (_sourceBook.chapters.isEmpty ||
        _findOpen ||
        _toolsOpen ||
        _catalogueOpen) {
      return;
    }
    _stopAutoScroll();
    _clearBookmarkLanding();
    _suspendListeningFollow();
    if (_readium == null) {
      _chapterSwitchTicket++;
      _pendingChapter.value = null;
    }
    _findOpen = true;
    final generation = _contentGeneration;
    try {
      final content = _currentContent ?? (await _content).content;
      if (!mounted || generation != _contentGeneration ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      if (content == null) {
        showNovelFeedback(context, '当前章节未能加载，暂时无法查找');
        return;
      }
      final result = await showJellySheet<Object>(
        context: context,
        anchor: _readerDockAnchor,
        sourceContext: _chrome.value == 0
            ? null
            : _readerDockKey.currentContext,
        reduceMotion: widget.state.reduceMotion,
        surfaceWrapper: _readerSurface,
        builder: (sheet) => ReaderSearchPanel(
          content: content,
          novel: _sourceBook,
          repository: widget.repository,
          locale: Locale('zh', _readerRegion ?? 'CN'),
          wholeBook: wholeBook,
        ),
      );
      if (!mounted || result == null || generation != _contentGeneration) {
        return;
      }
      if (result is! ReaderMatch) return;
      final match = result;
      if (match.chapter != null && match.chapter != _chapter) {
        final chapter = match.chapter!;
        _go(
          chapter,
          findMatch: match,
          position: ReadingPosition(
            chapter: chapter,
            chapterId: _sourceBook.chapters[chapter].id,
            offset: 0,
            fraction: 0,
            fontSize: _fontSize,
            width: 0,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
            paragraphIndex: match.paragraph,
            textOffset: match.start,
          ),
        );
        _showChrome(true);
        return;
      }
      _showFindMatch(match);
      if (_readium != null) {
        _showChrome(true);
        return;
      }
      // A manual drag can interrupt lazy positioning before it completes.
      // Expiration belongs to selection, not to successful restoration.
      if (_paginated) {
        _paged.reveal(ReaderTextAnchor(match.paragraph, match.start));
        _saveWhenIdle();
        _showChrome(true);
        return;
      }
      final ticket = ++_restoreTicket;
      _restoring = true;
      for (var step = 0; step < 20; step++) {
        if (!mounted ||
            generation != _contentGeneration ||
            ticket != _restoreTicket ||
            !_scroll.hasClients) {
          return;
        }
        final precise = _paragraphRegistry.matchOffset(
          match.paragraph,
          match.start,
          match.end,
          _readingInset + 8,
        );
        final estimate = _paragraphRegistry.target((
          index: match.paragraph,
          fraction: 0,
        ), _readingInset + 8);
        final target = precise ?? estimate?.offset;
        if (target == null) break;
        _scroll.jumpTo(
          target.clamp(_scroll.position.minScrollExtent, double.infinity),
        );
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted ||
            generation != _contentGeneration ||
            ticket != _restoreTicket ||
            !_scroll.hasClients) {
          return;
        }
        final refined = _paragraphRegistry.matchOffset(
          match.paragraph,
          match.start,
          match.end,
          _readingInset + 8,
        );
        if (refined != null &&
            (_scroll.offset -
                        refined.clamp(
                          _scroll.position.minScrollExtent,
                          _scroll.position.maxScrollExtent,
                        ))
                    .abs() <
                1) {
          break;
        }
      }
      if (!mounted ||
          generation != _contentGeneration ||
          ticket != _restoreTicket) {
        return;
      }
      _restoring = false;
      _savePosition(notify: false);
      _showChrome(true);
    } finally {
      _findOpen = false;
    }
  }
}
