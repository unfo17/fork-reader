import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _discovery = '从「我的 → 设置 → 机翻机器人账号」登录后，底栏显示「发现」。可浏览官网收藏、成为小说家吧和 Kakuyomu 榜单。';
const _epub = '无法逐章缓存的图书可从详情右上角的云下载按钮获取 EPUB。官网操作按钮使用同一布局，登录表单避开标题栏。';
const _epubLinks = '修复 EPUB 书内目录跳转和网页外链。识别到的脚注改为点按弹出。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_discovery
- $_epub
- $_epubLinks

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
    _epub,
    _epubLinks,
    _androidInstall,
    '**免责声明**  $autoNovelDisclaimer',
  ]),
];
