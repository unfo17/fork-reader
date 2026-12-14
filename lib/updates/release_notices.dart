const appDisplayName = 'Reading';

const currentReleaseSourcePolicy =
    '安装书源后，在「我的 → 设置 → 账户管理」登录支持账户的书源，可通过「发现」浏览相应书目，也可在「书架」右上角导入自己的书籍。EPUB 由 Readium 解析和渲染，安装包不附带书籍。';

const projectFreeNotice =
    '$appDisplayName 是基于 Wenku8 Flutter 的免费阅读器。安装和更新请使用 [项目的 GitHub Releases](https://github.com/unfo17/fork-reader/releases) 或应用内更新。';

const projectRightsNotice = '书籍、封面和插图的权利归各自权利人所有，请阅读、下载或导入你有权使用的内容。';

const autoNovelDisclaimer =
    '$appDisplayName 是独立维护的第三方阅读器。「发现」的书目、正文和机翻译文由你安装的书源所连接的站点提供，安装包不附带书籍。作品、封面和插图的权利归各自权利人所有。机翻译文可能有错译或遗漏。请遵守来源站点的使用规则，仅访问、下载和使用你有权使用的内容。';

const projectDataNotice =
    '本地书籍、阅读进度和书签保存在设备上。书源仓库会在打开应用时检查扩展更新。浏览、搜索、阅读和下载会向所选书源发送相应请求，封面和插图可能由其他站点提供。网页登录由网站管理会话，应用保存账户显示名。请仅安装可信书源并在登录前核对域名。启用局域网续读后，已配对设备会加密同步阅读记录。你也可以传送选中的本地书籍。检查更新时会连接项目发布服务。启用 GitHub 云同步后，书架、封面缩略图、阅读历史、进度、统计和阅读纪念等会保存到个人私有仓库，不另加密。拥有仓库读取权限的人可查看同步内容。启用 S3 同步后会连接你配置的存储。选用 Edge 在线朗读时，待合成文本会发送到语音服务。';

const projectLicenseNotice =
    '上游仓库根目录 LICENSE 为 GPL v2 文本，上游文档也引用了 GPL v3 声明。两份原文均保留，项目许可版本有待上游明确。Readium 和其他第三方组件保留各自的许可和署名。';

const projectImportantNotices =
    '''**本地阅读**

$currentReleaseSourcePolicy

$projectFreeNotice

$projectRightsNotice

**免责声明**

$autoNovelDisclaimer

**数据与联网**

$projectDataNotice

按需下载字体时会连接字体下载服务。可在「我的」导出备份。''';
