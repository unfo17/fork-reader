import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';

import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

Future<List<String>> loadReleaseItems(String version) async {
  try {
    final changelog = await rootBundle.loadString('CHANGELOG.md');
    final sections = changelog.split(RegExp(r'^## ', multiLine: true)).skip(1);
    for (final section in sections) {
      final lines = section.split('\n');
      if (lines.first.trim().split(RegExp(r'\s+')).first != version) continue;
      return lines
          .skip(1)
          .where((line) => line.startsWith('- '))
          .map((line) => line.substring(2).trim())
          .toList(growable: false);
    }
  } on FlutterError {
    // A build without a bundled changelog can still show project information.
  }
  return const [];
}

List<ReleaseSection> installedReleaseSections(List<String> items) => [
  if (items.isNotEmpty) ReleaseSection('本次更新', items),
  const ReleaseSection('关于$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
