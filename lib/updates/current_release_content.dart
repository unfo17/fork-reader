import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _discovery = '恢复「发现」，可浏览和搜索机翻机器人书目、在线阅读网络小说，以及将官网提供的 EPUB 下载到本地书库。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_discovery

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
    _discovery,
    _androidInstall,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
