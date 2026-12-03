import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _appearance = '「外观」的字体、段落、屏幕和主题复用「操作」的弹层展开效果。';
const _catalogue = '目录按原书层级显示。收起当前章节所在分组后，阅读标记显示在可见的上一级。';
const _locate = '「定位当前章节」按钮的颜色和玻璃样式跟随阅读页的日间与夜间配色。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_appearance
- $_catalogue
- $_locate

$_androidInstall
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _appearance,
  _catalogue,
  _locate,
];
const currentReleaseSections = [
  ReleaseSection('欢迎使用$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
  ]),
  ReleaseSection('本次更新', [_appearance, _catalogue, _locate, _androidInstall]),
];
