import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);

  final String title;
  final List<String> items;
}

const publicReleaseNotes = '''
### 首发更新

- 恢复首次打开提示的原版标题、说明顺序和维护提示。
- 支持旧版 Reading 覆盖升级。
- EPUB 改用 Readium 解析和渲染，默认使用书籍自带的排版和字体设置。
- 新增 ZIP 批量导入，支持将 Kindle、PDF、FB2、Word、RTF、HTML 和 Markdown 转为 EPUB。
- 合并书架与本地书籍入口，保留立体书架、列表和宫格视图。
- 支持展开和收起 EPUB 多级目录，新增当前章节定位。
- 适配段落接续和仿真翻页，修复呼出阅读菜单时正文移位的问题。
- 修复 EPUB 书内跳转、网页外链和脚注显示问题。
- 修复搜索页键盘弹出或收起时封面刷新，以及立体书架滑动时封面闪烁的问题。
''';
const currentReleaseNotes = publicReleaseNotes;

const _freeNotice = '**本项目完全免费，请勿购买所谓付费版、激活码或解锁服务。**';
const _upstreamLink =
    '[原项目 · Wenku8 Flutter](https://github.com/mikufoxxx/Wenku8_Flutter)';
const _projectNotice =
    'Reading 是基于 Wenku8 Flutter 独立维护的第三方阅读器，并非轻小说文库（Wenku8）官方应用。';
const _rightsNotice =
    '小说、封面和插图归各自权利人所有。请仅使用有权访问的内容，遵守来源网站规则，不得绕过访问限制、破解 DRM，或未经许可传播、出售内容。';
const _readingNotice = '**本地书籍由用户自行导入，安装包不附带小说文件。**';
const _maintenanceNotice = '项目以稳定维护为主。';
const _androidInstall = '**Android**：直接覆盖更新，不要先卸载旧版。';
const _backup = '升级、整理存储或同步前，请先备份重要书籍和阅读记录。';

final _firstReleaseItems = currentReleaseNotes
    .split('\n')
    .where((line) => line.startsWith('- '))
    .map((line) => line.substring(2))
    .toList(growable: false);

final currentReleaseSummary = _firstReleaseItems
    .take(3)
    .toList(growable: false);

final currentReleaseSections = [
  const ReleaseSection('重要说明 · 请务必阅读', [
    _freeNotice,
    _upstreamLink,
    _projectNotice,
    _rightsNotice,
    _readingNotice,
    currentReleaseSourcePolicy,
  ]),
  ReleaseSection('本次更新与后续维护', [
    ..._firstReleaseItems,
    _maintenanceNotice,
    _androidInstall,
    _backup,
  ]),
];
