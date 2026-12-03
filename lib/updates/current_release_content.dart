import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _appearance = '阅读菜单「外观」的分类切换与弹层高度同步过渡，子选项遵循「减少动态效果」。';
const _preview = '调整滑块时预览跟随数值变化，按住不动时保留菜单。';
const _paper = '「跟随外观」的色样与应用的亮暗模式和系统配色一致。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_appearance
- $_preview
- $_paper

$_androidInstall
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _appearance,
  _preview,
  _paper,
];
const currentReleaseSections = [
  ReleaseSection('欢迎使用$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
  ]),
  ReleaseSection('本次更新', [_appearance, _preview, _paper, _androidInstall]),
];
