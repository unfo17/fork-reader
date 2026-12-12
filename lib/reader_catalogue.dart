import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'app_search_field.dart';
import 'catalog.dart';
import 'offline_cache.dart';
import 'library_state.dart' show ReadingPosition;
import 'library_reflow.dart';

double directoryTitleIndent(int depth) => depth.clamp(0, 4) * 12.0;

class CatalogueOrderButton extends StatelessWidget {
  const CatalogueOrderButton({
    super.key,
    required this.reversed,
    required this.onPressed,
  });

  final bool reversed;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => GlassIconButton(
    icon: reversed ? CupertinoIcons.sort_up : CupertinoIcons.sort_down,
    label: reversed ? '目录倒序，切换为正序' : '目录正序，切换为倒序',
    haptic: HapticCue.selection,
    onPressed: onPressed,
  );
}

/// A bounded, lazy chapter picker using the existing glass drawer. The current
/// chapter is the scroll origin, so locating it never lays out earlier rows.
class ReaderCatalogue extends StatefulWidget {
  const ReaderCatalogue({
    super.key,
    required this.novel,
    required this.currentChapter,
    this.cache,
    this.position,
    this.onProgressPreview,
    this.onProgressCommitted,
    this.onPreviewChanged,
    this.canHandoff = false,
    this.initialReversed = false,
    this.onOrderChanged,
    this.reduceMotion = false,
    this.titleForChapter,
  });
  final Novel novel;
  final int currentChapter;
  final OfflineCacheStore? cache;
  final ReadingPosition? position;
  final ValueChanged<double>? onProgressPreview, onProgressCommitted;
  final ValueChanged<bool>? onPreviewChanged;
  final bool canHandoff;
  final bool initialReversed;
  final ValueChanged<bool>? onOrderChanged;
  final bool reduceMotion;
  final String Function(int chapter)? titleForChapter;

  @override
  State<ReaderCatalogue> createState() => _ReaderCatalogueState();
}

class _ReaderCatalogueState extends State<ReaderCatalogue>
    with SingleTickerProviderStateMixin {
  final _rowReflow = LibraryReflowController();
  late final _orderMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _center = GlobalKey();
  final _searchFocus = FocusNode();
  bool _searchOpen = false;
  late bool _reversed = widget.initialReversed;
  Set<int>? _matches;
  late final _entries = widget.novel.directory;
  late final _layout = widget.novel.directoryLayout;
  late final _current = widget.novel.directoryIndexFor(
    widget.currentChapter,
    paragraph: widget.position?.paragraphIndex ?? 0,
    offset: widget.position?.textOffset ?? 0,
  );
  late final Set<String> _currentGroups = {
    for (final volume in _layout.volumes)
      if (volume.contains(_current)) volume.key,
  };
  late final Set<String> _expanded = {..._currentGroups};

  @override
  void initState() {
    super.initState();
    _orderMotion.addStatusListener((status) {
      if (status == AnimationStatus.completed && _rowReflow.active && mounted) {
        setState(_rowReflow.finish);
      }
    });
  }

  void _changeRows(VoidCallback change) {
    final motion =
        !widget.reduceMotion && !MediaQuery.disableAnimationsOf(context);
    if (motion) _rowReflow.begin(_orderMotion);
    setState(change);
    if (motion) _orderMotion.forward(from: 0);
  }

  void _filterChanged(String query) {
    setState(() => _matches = _layout.matches(query));
    _resetScrollAfterFrame();
  }

  void _toggleOrder() {
    _changeRows(() => _reversed = !_reversed);
    widget.onOrderChanged?.call(_reversed);
    _resetScrollAfterFrame();
  }

  void _locateCurrentChapter() {
    _searchFocus.unfocus();
    _search.clear();
    setState(() {
      _searchOpen = false;
      _matches = null;
      _expanded.addAll(_currentGroups);
    });
    _resetScrollAfterFrame();
  }

  void _resetScrollAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    _rowReflow.dispose();
    _orderMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final available = math.max(
      0.0,
      media.size.height - media.padding.vertical - media.viewInsets.bottom - 40,
    );
    final height = math.min(media.size.height * .64, available);
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        // Keep the input mounted when the keyboard makes the drawer shorter.
        builder: (context, constraints) => SingleChildScrollView(
          primary: false,
          child: SizedBox(
            height: constraints.maxHeight < 210 ? 300 : constraints.maxHeight,
            child: _contents(context),
          ),
        ),
      ),
    );
  }

  void _toggleSearch() {
    setState(() => _searchOpen = !_searchOpen);
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen) _searchFocus.requestFocus();
      });
    } else {
      _searchFocus.unfocus();
      _search.clear();
      _filterChanged('');
    }
  }

  Widget _searchBar(BuildContext context) {
    final child = _searchOpen
        ? Padding(
            padding: const EdgeInsets.only(top: 10),
            child: AppSearchField(
              inputKey: const ValueKey('reader-chapter-search'),
              controller: _search,
              focusNode: _searchFocus,
              hint: '搜索章节名或输入章序',
              onChanged: _filterChanged,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
            ),
          )
        : const SizedBox.shrink();
    if (widget.reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.topCenter,
      child: child,
    );
  }

  Widget _contents(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: AppText(
                '目录',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            GlassIconButton(
              key: const ValueKey('reader-catalogue-search-toggle'),
              icon: CupertinoIcons.search,
              label: _searchOpen ? '收起搜索' : '搜索目录',
              onPressed: _toggleSearch,
            ),
            GlassIconButton(
              key: const ValueKey('reader-catalogue-locate-current'),
              icon: CupertinoIcons.location,
              label: '定位当前章节',
              onPressed: _entries.isEmpty ? null : _locateCurrentChapter,
            ),
            CatalogueOrderButton(
              key: const ValueKey('reader-catalogue-order'),
              reversed: _reversed,
              onPressed: _entries.length < 2 ? null : _toggleOrder,
            ),
            GlassIconButton(
              icon: CupertinoIcons.xmark,
              label: '关闭目录',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        _searchBar(context),
        const SizedBox(height: 10),
        Expanded(child: _chapters(context)),
      ],
    ),
  );

  Widget _chapters(BuildContext context) {
    if (_entries.isEmpty || _matches?.isEmpty == true) {
      return const Center(child: AppText('没有匹配的章节'));
    }
    final rows = _layout
        .rows(expanded: _expanded, reversed: _reversed, matches: _matches)
        .toList();
    var current = rows.indexWhere((row) => row.chapter == _current);
    if (current < 0 && _matches == null) {
      current = rows.lastIndexWhere(
        (row) => row.volume?.contains(_current) == true,
      );
    }
    Widget row(int index) => LibraryReflowPart(
      id: rows[index].volume != null
          ? ('volume', rows[index].volume!.key)
          : ('chapter', rows[index].chapter!),
      child: rows[index].volume != null
          ? _volumeRow(
              context,
              rows[index].volume!,
              chapter: rows[index].chapter,
              current: index == current,
            )
          : _row(context, rows[index].chapter!),
    );
    final origin = current < 0 || _matches != null ? 0 : current;
    return LibraryReflowScope(
      controller: _rowReflow,
      enabled: !widget.reduceMotion && !MediaQuery.disableAnimationsOf(context),
      generation: _rowReflow.generation,
      active: _rowReflow.active,
      child: LibraryReflowClip(
        controller: _rowReflow,
        child: CustomScrollView(
          key: const ValueKey('reader-catalogue-scroll'),
          clipBehavior: _rowReflow.active ? Clip.none : Clip.hardEdge,
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          center: _center,
          anchor: origin > 0 ? .22 : 0,
          slivers: [
            SliverList.builder(
              itemCount: origin,
              itemBuilder: (context, index) => row(origin - index - 1),
            ),
            SliverList.builder(
              key: _center,
              itemCount: rows.length - origin,
              itemBuilder: (context, index) => row(origin + index),
            ),
          ],
        ),
      ),
    );
  }

  Widget _volumeRow(
    BuildContext context,
    NovelVolume volume, {
    int? chapter,
    required bool current,
  }) {
    final expanded =
        _expanded.contains(volume.key) || _search.text.trim().isNotEmpty;
    final searching = _matches != null;
    final VoidCallback? toggle = searching
        ? null
        : () => _changeRows(() {
            if (!_expanded.add(volume.key)) _expanded.remove(volume.key);
          });
    final unit = widget.novel.navigation?.entries.isNotEmpty == true
        ? '项'
        : '章';
    return Semantics(
      expanded: expanded,
      selected: current,
      child: JellyTapSurface(
        key: ValueKey('reader-volume-${volume.key}'),
        onTap: chapter == null ? toggle : () => _selectEntry(context, chapter),
        child: Container(
          decoration: BoxDecoration(
            color: current
                ? Theme.of(context).colorScheme.onSurface.withValues(alpha: .06)
                : null,
            borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
          ),
          padding: EdgeInsets.fromLTRB(
            volume.depth == 0 ? 10 : 55 + directoryTitleIndent(volume.depth),
            4,
            10,
            4,
          ),
          child: Row(
            children: [
              Expanded(
                child: AppText(
                  volume.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (current)
                    const AppText('正在阅读', style: TextStyle(fontSize: 10)),
                  AppText(
                    '${_layout.chapterCountIn(volume)} $unit',
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              DirectoryGroupChevron(
                title: volume.title,
                expanded: expanded,
                reduceMotion: widget.reduceMotion,
                onTap: toggle,
                iconSize: 12,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _selectEntry(BuildContext context, int index) {
    final entry = _entries[index];
    FocusScope.of(context).unfocus();
    Navigator.pop(
      context,
      widget.novel.navigation?.entries.isNotEmpty == true
          ? entry.target
          : entry.chapter,
    );
  }

  Widget _row(BuildContext context, int index) {
    final entry = _entries[index];
    final number = _layout.numberOf(index);
    final chapter = widget.novel.chapters[entry.chapter];
    final current = index == _current;
    return Semantics(
      selected: current,
      child: JellyTapSurface(
        key: ValueKey('reader-chapter-$index'),
        onTap: () => _selectEntry(context, index),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
          decoration: BoxDecoration(
            color: current
                ? Theme.of(context).colorScheme.onSurface.withValues(alpha: .06)
                : null,
            borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
          ),
          child: Row(
            children: [
              if (number != null) ...[
                SizedBox(
                  width: 38,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AppText(
                      '$number',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 7),
              ],
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: directoryTitleIndent(_layout.depthOf(index)),
                  ),
                  child: AppText(
                    widget.titleForChapter?.call(entry.chapter) ?? entry.title,
                    style: const TextStyle(fontSize: 14, height: 1.45),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (current)
                    const AppText('正在阅读', style: TextStyle(fontSize: 10)),
                  if (widget.cache case final OfflineCacheStore cache)
                    AnimatedBuilder(
                      animation: cache.bookChanges(widget.novel.id),
                      builder: (context, _) =>
                          cache
                                  .book(widget.novel.id)
                                  ?.chapterBytes
                                  .containsKey(chapter.id) ==
                              true
                          ? const AppText('已缓存', style: TextStyle(fontSize: 10))
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DirectoryGroupChevron extends StatelessWidget {
  const DirectoryGroupChevron({
    super.key,
    required this.title,
    required this.expanded,
    required this.reduceMotion,
    required this.onTap,
    required this.iconSize,
    this.color,
  });

  final String title;
  final bool expanded, reduceMotion;
  final VoidCallback? onTap;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) => GlassIconButton.custom(
    label: expanded ? '收起$title' : '展开$title',
    onPressed: onTap,
    liveGlass: false,
    transparent: true,
    child: Align(
      alignment: Alignment.centerRight,
      child: AnimatedRotation(
        turns: expanded ? .25 : 0,
        duration: reduceMotion || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : NovelMotion.enter,
        curve: NovelMotion.ease,
        child: ArchiveIcon(
          CupertinoIcons.chevron_right,
          size: iconSize,
          color: color,
        ),
      ),
    ),
  );
}
