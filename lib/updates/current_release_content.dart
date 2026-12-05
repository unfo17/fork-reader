import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _discovery = '从「我的 → 设置 → 机翻机器人账号」登录后，底栏显示「发现」。可浏览官网收藏、成为小说家吧和 Kakuyomu 榜单。';
const _rollback = '应用已完整回滚到预览版 68。此安装包使用更高的构建号，支持覆盖安装预览版 69 和 70。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_rollback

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
    _rollback,
    _androidInstall,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
