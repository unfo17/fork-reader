import 'package:flutter/foundation.dart';

import 'library_state.dart';
import 'network_status.dart';

/// Stable page identities: changing dock membership never renumbers the pages
/// or disposes their reading/search/scroll state.
class HomeNavigation extends ChangeNotifier {
  HomeNavigation(
    this.preferences,
    this.network, {
    this.discoveryAvailable = false,
    this.onlineAccount,
  }) {
    preferences.navigationChanges.addListener(_changed);
    network?.addListener(_changed);
    onlineAccount?.addListener(_changed);
    _value = _read();
  }

  final LibraryState preferences;
  final NetworkStatus? network;
  final bool discoveryAvailable;
  final ValueListenable<String?>? onlineAccount;
  late ({
    bool localReader,
    bool cachedShelf,
    bool combinedShelf,
    bool accountReady,
  })
  _value;

  ({bool localReader, bool cachedShelf, bool combinedShelf, bool accountReady})
  _read() => (
    localReader: preferences.localReaderMode,
    cachedShelf: preferences.adaptWhenOffline && (network?.offline ?? false),
    combinedShelf: preferences.combinedShelf,
    accountReady: onlineAccount == null || onlineAccount!.value != null,
  );

  bool get cachedShelf => _value.cachedShelf;
  bool get localReader => _value.localReader;
  bool get combinedShelf => _value.combinedShelf;
  bool get readableShelfOnly =>
      !discoveryAvailable || !_value.accountReady || cachedShelf || localReader;
  List<int> get tabs {
    if (localReader) return combinedShelf ? const [1, 3] : const [2, 3];
    return [if (!readableShelfOnly) 0, 1, if (!combinedShelf) 2, 3];
  }

  int destination(int current) => tabs.contains(current)
      ? current
      : localReader && !combinedShelf
      ? 2
      : 1;

  void _changed() {
    final next = _read();
    if (next == _value) return;
    _value = next;
    notifyListeners();
  }

  @override
  void dispose() {
    preferences.navigationChanges.removeListener(_changed);
    network?.removeListener(_changed);
    onlineAccount?.removeListener(_changed);
    super.dispose();
  }
}
