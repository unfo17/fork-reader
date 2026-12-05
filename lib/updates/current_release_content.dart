import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _discovery = '从「我的 → 设置 → 机翻机器人账号」登录后，底栏显示「发现」。可浏览官网收藏、成为小说家吧和 Kakuyomu 榜单。';
const _buttons = '调整窄按钮的圆角和标签换行。';
const _shelf = '立体书架换书时保留仍在画面中的封面，循环交接时也会提前准备封面。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_buttons
- $_shelf

$_androidInstall

### 免责声明

$autoNovelDisclaimer
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _discovery,
];
const currentReleaseSections = [
  ReleaseSection('欢迎使用$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
  ]),
  ReleaseSection('本次更新', [
    _buttons,
    _shelf,
    _androidInstall,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
