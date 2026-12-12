import 'dart:typed_data';
import 'legacy_cover.dart';
import 'source_extension_http.dart';

/// Optional image-provider boundary for the public, local-reading build.
abstract final class LegacyTransport {
  static Future<Uint8List> Function(String) illustrationReader = (url) async =>
      fetchSourceBytes(sourceHttps(url), 16 * 1024 * 1024);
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
