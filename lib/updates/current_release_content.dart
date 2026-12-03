import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _readingProgress = '图书详情恢复旧版进度卡片，书架和统计页沿用原来的读完判定。';
const _catalogue = '目录可定位当前章节，并自动展开所在分组。';
const _search = '整书查找恢复普通文字预览，输入新关键词时清除旧结果。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_readingProgress
- $_catalogue
- $_search

$_androidInstall
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _readingProgress,
  _catalogue,
  _search,
];
const currentReleaseSections = [
  ReleaseSection('欢迎使用$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
  ]),
  ReleaseSection('本次更新', [
    _readingProgress,
    _catalogue,
    _search,
    _androidInstall,
  ]),
];
