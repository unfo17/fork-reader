import 'package:flutter/material.dart';
import 'app_ui.dart';

/// A transfer keeps its stop action in place while the indicator is visible.
class ArchiveTransferButton extends StatefulWidget {
  const ArchiveTransferButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.working = false,
    this.completed = false,
    this.value,
    this.status,
    this.reduceMotion = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool working, completed, reduceMotion;
  final double? value;
  final String? status;

  @override
  State<ArchiveTransferButton> createState() => _ArchiveTransferButtonState();
}

class _ArchiveTransferButtonState extends State<ArchiveTransferButton>
    with TickerProviderStateMixin {
  late final _fill = AnimationController(vsync: this);
  late final _finish = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 720),
  );
  bool get _still =>
      widget.reduceMotion || MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ArchiveTransferButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.working && !widget.working && widget.completed && !_still) {
      _finish.forward(from: 0);
    } else if (widget.working || _still) {
      _finish.value = 1;
    }
    _sync();
  }

  void _sync() {
    final target = widget.value?.clamp(0.0, 1.0) ?? 0;
    if (_still || !widget.working) {
      _fill.value = target;
    } else if (_fill.value != target) {
      _fill.animateTo(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    if (_still) _finish.value = 1;
  }

  @override
  void dispose() {
    _fill.dispose();
    _finish.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = widget.onPressed == null
        ? theme.disabledColor
        : theme.colorScheme.onSurface;
    final value = widget.value;
    final semanticValue = [
      if (widget.working && value != null)
        '${(value.clamp(0, 1) * 100).floor()}%',
      if (widget.status case final status?) appText(context, status),
    ].join(' · ');
    return MergeSemantics(
      child: Semantics(
        value: semanticValue.isEmpty ? null : semanticValue,
        child: GlassIconButton.custom(
          // A finger pressed on Stop must not activate Delete/Install if the
          // transfer completes before it lifts. Keep the mark's animation in
          // this parent, but give each action phase its own gesture identity.
          key: ValueKey((widget.working, widget.completed)),
          label: widget.label,
          onPressed: widget.onPressed,
          child: RepaintBoundary(
            child: SizedBox.square(
              dimension: 30,
              child: widget.working
                  ? value == null
                        ? AppLoadingIndicator(
                            size: 28,
                            label: widget.status ?? '正在传输',
                            color: ink,
                            reduceMotion: widget.reduceMotion,
                          )
                        : Stack(
                            alignment: Alignment.center,
                            children: [
                              SizedBox.square(
                                dimension: 28,
                                child: AnimatedBuilder(
                                  animation: _fill,
                                  builder: (context, _) =>
                                      CircularProgressIndicator(
                                        value: _fill.value,
                                        color: ink,
                                        backgroundColor: theme
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        strokeWidth: 2,
                                        strokeCap: StrokeCap.round,
                                        trackGap: 2,
                                      ),
                                ),
                              ),
                              SizedBox.square(
                                dimension: 7,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: ink,
                                    borderRadius: BorderRadius.circular(1.2),
                                  ),
                                ),
                              ),
                            ],
                          )
                  : AnimatedBuilder(
                      animation: _finish,
                      builder: (context, icon) => CustomPaint(
                        painter: _TransferCompletionPainter(
                          finish: _finish,
                          ink: ink,
                        ),
                        child: Opacity(
                          opacity: Curves.easeOut.transform(
                            ((_finish.value - .65) / .35).clamp(0, 1),
                          ),
                          child: icon,
                        ),
                      ),
                      child: ArchiveIcon(widget.icon, size: 21, color: ink),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransferCompletionPainter extends CustomPainter {
  _TransferCompletionPainter({required this.finish, required this.ink})
    : super(repaint: finish);
  final Animation<double> finish;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    if (finish.value >= 1) return;
    final centre = size.center(Offset.zero);
    final reveal = Curves.easeOut.transform((finish.value / .3).clamp(0, 1));
    final fade = 1.0 - ((finish.value - .65) / .35).clamp(0, 1);
    final path = Path()
      ..moveTo(centre.dx - 5, centre.dy)
      ..lineTo(centre.dx - 1.2, centre.dy + 3.8)
      ..lineTo(centre.dx + 6, centre.dy - 4.5);
    final metric = path.computeMetrics().single;
    final pen = Paint()
      ..color = ink.withValues(alpha: fade)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(metric.extractPath(0, metric.length * reveal), pen);
  }

  @override
  bool shouldRepaint(_TransferCompletionPainter old) =>
      old.ink != ink || old.finish != finish;
}
