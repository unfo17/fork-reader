import 'package:flutter/material.dart';
import 'flutter_readium.dart';

class ReadiumReaderWidget extends StatelessWidget {
  const ReadiumReaderWidget({
    required this.publication,
    this.loadingWidget = const Center(child: CircularProgressIndicator()),
    this.initialLocator,
    EdgeInsets appContentPadding = EdgeInsets.zero,
    this.shouldShowControls,
    this.onReaderTap,
    this.onReaderDrag,
    this.onFootnote,
    this.onBookLinkActivated,
    this.onUserNavigation,
    this.onExternalLinkActivated,
    this.onTextSelected,
    this.onSelectionAction,
    this.onDecorationInteraction,
    this.onImageTapped,
    this.selectionActions = const [],
    this.allowedDefaultActions,
    this.goBackwardSemanticLabel = 'Go Backward',
    this.goForwardSemanticLabel = 'Go Forward',
    this.toggleShowControlsSemanticLabel = 'Toggle show controls',
    this.verticalScroll = false,
    super.key,
  });

  final Publication publication;
  final Widget loadingWidget;
  final Locator? initialLocator;
  final ValueNotifier<bool>? shouldShowControls;
  final ValueChanged<Offset>? onReaderTap;
  final ValueChanged<Map<String, dynamic>>? onReaderDrag;
  final ValueChanged<String>? onFootnote;
  final ValueChanged<String>? onBookLinkActivated;
  final VoidCallback? onUserNavigation;
  final Function(String)? onExternalLinkActivated;
  final ValueChanged<TextSelectionEvent>? onTextSelected;
  final ValueChanged<SelectionActionEvent>? onSelectionAction;
  final ValueChanged<DecorationInteractionEvent>? onDecorationInteraction;
  final ValueChanged<ImageTapEvent>? onImageTapped;
  final List<SelectionAction> selectionActions;
  final Set<DefaultSelectionAction>? allowedDefaultActions;
  final String goBackwardSemanticLabel;
  final String goForwardSemanticLabel;
  final String toggleShowControlsSemanticLabel;
  final bool verticalScroll;

  @override
  Widget build(final BuildContext context) =>
      Center(child: Text('ReaderWidget is not available on this platform.'));
}
