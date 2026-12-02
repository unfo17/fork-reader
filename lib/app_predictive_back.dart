import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Previews returning within the current route, such as from a search panel.
/// The surrounding PopScope still owns legacy back and blocks route dismissal.
class AppPredictiveBackPreview extends StatefulWidget {
  const AppPredictiveBackPreview({
    super.key,
    required this.enabled,
    required this.onCommit,
    required this.child,
    this.builder,
    this.reverseController,
    this.onStart,
    this.onCancel,
  });

  final bool enabled;
  final VoidCallback onCommit;
  final Widget child;
  final Widget Function(BuildContext, Animation<double>, Widget)? builder;
  // An already visible local panel can close along its own animation.
  final AnimationController? reverseController;
  final VoidCallback? onStart;
  final VoidCallback? onCancel;

  @override
  State<AppPredictiveBackPreview> createState() =>
      _AppPredictiveBackPreviewState();
}

class _AppPredictiveBackPreviewState extends State<AppPredictiveBackPreview>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _progress = AnimationController(vsync: this);
  ModalRoute<dynamic>? _route;
  bool _tracking = false;
  int _gesture = 0;
  double _reverseFrom = 1;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    final route = _route;
    if (!widget.enabled ||
        event.isButtonEvent ||
        route == null ||
        !route.isCurrent ||
        route.animation?.isCompleted != true ||
        route.popDisposition != RoutePopDisposition.doNotPop) {
      return false;
    }
    _tracking = true;
    _gesture++;
    _reverseFrom = widget.reverseController?.value ?? 1;
    widget.onStart?.call();
    _seek(event.progress);
    return true;
  }

  void _seek(double fraction) {
    _progress.value = fraction;
    widget.reverseController?.value = _reverseFrom * (1 - fraction);
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) {
    if (_tracking && widget.enabled && _route?.isCurrent == true) {
      _seek(event.progress);
    }
  }

  @override
  void handleCancelBackGesture() {
    if (!_tracking) return;
    _tracking = false;
    final reverseController = widget.reverseController;
    if (!widget.enabled ||
        _route?.isCurrent != true ||
        MediaQuery.disableAnimationsOf(context)) {
      _progress.reset();
      if (widget.enabled) reverseController?.value = 1;
      widget.onCancel?.call();
    } else {
      final gesture = _gesture;
      final restore =
          reverseController?.forward() ??
          _progress.animateBack(
            0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          );
      restore.whenCompleteOrCancel(() {
        if (!mounted || gesture != _gesture) return;
        _progress.reset();
        widget.onCancel?.call();
      });
    }
  }

  @override
  void handleCommitBackGesture() {
    if (!_tracking) return;
    if (!widget.enabled || _route?.isCurrent != true) {
      handleCancelBackGesture();
      return;
    }
    _tracking = false;
    _progress.reset();
    widget.onCommit();
  }

  @override
  void dispose() {
    _gesture++;
    WidgetsBinding.instance.removeObserver(this);
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder?.call(context, _progress, widget.child) ?? widget.child;
}

/// Drives an existing route controller without replacing its content subtree.
mixin AppPredictiveBackRoute<T> on ModalRoute<T> {
  _RouteBackGesture? _backGesture;

  SwipeEdge? get predictiveBackEdge => _backGesture?.edge;

  double predictiveBackProgress(double fraction) => fraction;

  @override
  void install() {
    super.install();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final gesture = _backGesture = _RouteBackGesture(this);
      WidgetsBinding.instance.addObserver(gesture);
    }
  }

  void _restoreAfterBack() => controller!.forward();

  @override
  void dispose() {
    final gesture = _backGesture;
    if (gesture != null) {
      WidgetsBinding.instance.removeObserver(gesture);
      gesture.finish();
    }
    super.dispose();
  }
}

class _RouteBackGesture with WidgetsBindingObserver {
  _RouteBackGesture(this.route);

  final AppPredictiveBackRoute<dynamic> route;
  NavigatorState? _navigator;
  Animation<double>? _settling;
  SwipeEdge? edge;

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    if (event.isButtonEvent ||
        _navigator != null ||
        !route.isCurrent ||
        !route.popGestureEnabled) {
      return false;
    }
    final navigator = route.navigator;
    if (navigator == null || navigator.userGestureInProgress) return false;
    _navigator = navigator;
    edge = event.swipeEdge;
    route.handleStartBackGesture(
      progress: 1 - route.predictiveBackProgress(event.progress),
    );
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) {
    if (_navigator != null && _settling == null) {
      route.handleUpdateBackGestureProgress(
        progress: 1 - route.predictiveBackProgress(event.progress),
      );
    }
  }

  @override
  void handleCancelBackGesture() => _settle(commit: false);

  @override
  void handleCommitBackGesture() => _settle(commit: true);

  void _settle({required bool commit}) {
    final navigator = _navigator;
    if (navigator == null || _settling != null) return;
    if (!route.isCurrent) {
      finish();
      return;
    }
    final motion = _settling = route.animation!;
    motion.addStatusListener(_finishAtRest);
    // A form may have become busy since the swipe started.
    if (commit && route.popDisposition == RoutePopDisposition.pop) {
      navigator.pop();
    } else {
      route._restoreAfterBack();
    }
    // A zero-duration animation can already be at its endpoint.
    _finishAtRest(motion.status);
  }

  void _finishAtRest(AnimationStatus status) {
    if (status.isCompleted || status.isDismissed) finish();
  }

  void finish() {
    _settling?.removeStatusListener(_finishAtRest);
    _settling = null;
    edge = null;
    final navigator = _navigator;
    _navigator = null;
    if (navigator != null && navigator.mounted) {
      navigator.didStopUserGesture();
    }
  }
}
