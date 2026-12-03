import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _reread = '图书详情新增「从头阅读」，书架和统计页识别已保存的读完记录。';
const _catalogue = '目录可定位当前章节，并自动展开所在分组。';
const _search = '整书查找加粗命中文字，输入新关键词时清除旧结果。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_reread
- $_catalogue
- $_search

$_androidInstall
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _reread,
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
  ReleaseSection('本次更新', [_reread, _catalogue, _search, _androidInstall]),
];
