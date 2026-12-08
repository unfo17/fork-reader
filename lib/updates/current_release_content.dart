import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _discovery = '从「我的 → 设置 → 机翻机器人账号」登录后，底栏显示「发现」。可浏览官网收藏、成为小说家吧和 Kakuyomu 榜单。';
const _searchKeyboard = '修复搜索页在键盘弹出或收起时封面重新加载的问题。';
const _shelfCovers = '减少立体书架来回滑动时的封面闪烁。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 正式版

- $currentReleaseSourcePolicy
- $_searchKeyboard
- $_shelfCovers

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
    '发布 Reading 首个 Android 正式版。',
    _searchKeyboard,
    _shelfCovers,
    _androidInstall,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
