import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _readerMenu = '阅读菜单直接覆盖 EPUB 书页，打开和关闭时保持封面、插图和正文的位置。';
const _readerMargins = 'EPUB 分页统一使用阅读设置中的上下边距和设备安全区。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_readerMenu
- $_readerMargins

$_androidInstall
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _readerMenu,
  _readerMargins,
];
const currentReleaseSections = [
  ReleaseSection('欢迎使用$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
  ]),
  ReleaseSection('本次更新', [_readerMenu, _readerMargins, _androidInstall]),
];
