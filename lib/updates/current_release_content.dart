import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);

  final String title;
  final List<String> items;
}

const publicReleaseNotes = '''
### 首发更新

- 恢复安装后首次打开时的两页提示。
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
    projectFreeNotice,
    'Reading 是独立维护的第三方阅读器，安装包不附带书籍。',
    projectRightsNotice,
    '升级、整理存储或同步前，请先备份重要书籍和阅读记录。',
  ]),
  ReleaseSection('本次更新', _firstReleaseItems),
];
