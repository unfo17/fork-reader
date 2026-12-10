import 'dart:typed_data';
import 'legacy_cover.dart';
import 'online_component.dart';

/// Optional image-provider boundary for the public, local-reading build.
abstract final class LegacyTransport {
  static Future<Uint8List> Function(String) illustrationReader = (_) =>
      unavailableOnline();
  static Future<void> setUpdatePriority(bool enabled) async {}
  static Future<Uint8List> illustration(
    String url, {
    bool cacheForViewing = true,
  }) {
    final host = Uri.tryParse(url)?.host;
    return host == 'novalpie.cc' || host == 'images.novelpia.com'
        ? LegacyCover.novalPieImage(url)
        : illustrationReader(url);
  }
}
