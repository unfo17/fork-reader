import 'release_notices.dart';

class ReleaseSection {
  const ReleaseSection(this.title, this.items);
  final String title;
  final List<String> items;
}

const _predictiveBack = 'Android 14 及以上使用手势导航时，从屏幕边缘返回可预览上一页，滑回边缘可取消。';
const _readerBack = '阅读页、目录和设置弹层支持预测性返回，退出阅读时自动保存进度。';
const _androidInstall = '已安装本仓库固定签名版的 Android 用户可以直接覆盖更新，书籍和阅读记录会保留。';

const publicReleaseNotes =
    '''
### $appDisplayName · Android 预览

- $_predictiveBack
- $_readerBack

$_androidInstall
''';
const currentReleaseNotes = publicReleaseNotes;
const currentReleaseSummary = [
  currentReleaseSourcePolicy,
  _predictiveBack,
  _readerBack,
];
const currentReleaseSections = [
  ReleaseSection('欢迎使用$appDisplayName', [
    currentReleaseSourcePolicy,
    projectFreeNotice,
    projectRightsNotice,
    projectDataNotice,
  ]),
  ReleaseSection('本次更新', [_predictiveBack, _readerBack, _androidInstall]),
];
