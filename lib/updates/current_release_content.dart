import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _discovery = '从「我的 → 设置 → 机翻机器人账号」登录后，底栏显示「发现」。可浏览官网收藏、成为小说家吧和 Kakuyomu 榜单。';
const _shelfCover = '调整立体书架的封面卸载时机，已显示的封面会多保留一小段滑动距离，减少来回拖动时的闪烁。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_shelfCover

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
    _shelfCover,
    _androidInstall,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
