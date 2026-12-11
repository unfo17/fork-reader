import 'package:flutter/material.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import 'app_language.dart' show AppText;
import 'archive_shelf_geometry.dart';
import 'book_grid_density.dart';

/// The small and full-page wait states share the same Material 3 geometry.
class AppLoadingIndicator extends StatelessWidget {
  const AppLoadingIndicator({
    super.key,
    this.size = 40,
    this.label = '正在加载',
    this.color,
    this.reduceMotion = false,
  });

  final double size;
  final String label;
  final Color? color;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final ink =
        color ??
        ProgressIndicatorTheme.of(context).color ??
        Theme.of(context).colorScheme.primary;
    final animate =
        !reduceMotion &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    return IgnorePointer(
      child: Center(
        child: Semantics(
          label: label,
          liveRegion: true,
          child: SizedBox.square(
            dimension: size,
            child: animate
                ? FittedBox(
                    child: SizedBox.square(
                      dimension: 48,
                      child: ExpressiveLoadingIndicator(color: ink),
                    ),
                  )
                : CustomPaint(painter: _StaticLoadingShape(ink)),
          ),
        ),
      ),
    );
  }
}

class _StaticLoadingShape extends CustomPainter {
  const _StaticLoadingShape(this.color);
  static final _shape = MaterialShapes.softBurst.toPath();
  static final _bounds = _shape.getBounds();
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = size.shortestSide * (38 / 48) / _bounds.longestSide;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..translate(-_bounds.center.dx, -_bounds.center.dy)
      ..drawPath(_shape, Paint()..color = color)
      ..restore();
  }

  @override
  bool shouldRepaint(_StaticLoadingShape oldDelegate) =>
      color != oldDelegate.color;
}

class ReaderLoadingIndicator extends StatelessWidget {
  const ReaderLoadingIndicator({super.key});

  @override
  Widget build(BuildContext context) =>
      const AppLoadingIndicator(size: 48, label: '正在加载阅读页面');
}

class LibraryLoading extends StatelessWidget {
  const LibraryLoading({super.key, this.header});
  final Widget? header;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      24,
      MediaQuery.paddingOf(context).top + 76,
      24,
      MediaQuery.paddingOf(context).bottom + 120,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) header!,
        const SizedBox(
          height: 164,
          child: AppLoadingIndicator(label: '正在翻开文库'),
        ),
      ],
    ),
  );
}

class ArchiveShelfLoading extends StatelessWidget {
  const ArchiveShelfLoading({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: ArchiveShelfGeometry.maxViewportWidth,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cover = ArchiveShelfGeometry.coverFor(constraints.maxWidth);
          return SizedBox(
            width: double.infinity,
            height: ArchiveShelfGeometry.rowHeight(
              cover,
              ArchiveShelfGeometry.bodyHeight(cover),
            ),
            child: const AppLoadingIndicator(label: '正在加载立体书架'),
          );
        },
      ),
    ),
  );
}

class SearchLoading extends StatelessWidget {
  const SearchLoading({super.key, this.status});
  final String? status;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      22,
      MediaQuery.paddingOf(context).top + 76,
      22,
      0,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (status case final text?)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: AppText(text, textAlign: TextAlign.center),
          ),
        SizedBox(
          height: 152,
          child: AppLoadingIndicator(label: status ?? '正在搜索书籍'),
        ),
      ],
    ),
  );
}

class BookCollectionLoading extends StatelessWidget {
  const BookCollectionLoading({super.key, this.label = '正在载入书籍'});
  final String label;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 86, child: AppLoadingIndicator(size: 34, label: label));
}

class DetailLoading extends StatelessWidget {
  const DetailLoading({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 310, child: AppLoadingIndicator(label: '正在打开这本书'));
}

class InlineLoading extends StatelessWidget {
  const InlineLoading({
    super.key,
    this.width = double.infinity,
    this.height = 18,
    this.label = '正在加载信息',
  });
  final double width;
  final double height;
  final String label;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: AppLoadingIndicator(size: 18, label: label),
  );
}

class ReaderLoading extends StatelessWidget {
  const ReaderLoading({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 300, child: ReaderLoadingIndicator());
}

class BookRowLoading extends StatelessWidget {
  const BookRowLoading({super.key, this.label = '正在载入书籍'});
  final String label;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 102, child: AppLoadingIndicator(size: 28, label: label));
}

class BookGridLoading extends StatelessWidget {
  const BookGridLoading({super.key, this.label = '正在载入书籍'});
  final String label;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: BookGridScope.of(context)?.rowHeight,
    child: AppLoadingIndicator(size: 28, label: label),
  );
}
