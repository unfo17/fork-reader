# Reading

基于 `mikufoxxx/Wenku8_Flutter` 的 `master`，基线提交为
`ebcd7f1891b54a92fc045c372974d70ec829f10a`（0.5.6+2277）。

## 修改

- 在「我的 → 设置 → 机翻机器人账号」登录后显示原版「发现」的书架、列表、宫格、展示设置和搜索，书目来自 [机翻机器人](https://n.novelia.cc)。发现页可以切换网络小说、文库小说、账号收藏和官网支持的两个网络来源榜单。文库可按官网分类筛选。搜索支持综合、标签和来源 ID。
- 网络小说在现有阅读器里逐章加载，优先显示官网已有的中文机翻。详情里的「下载 EPUB」把官网生成的文件导入本地书库。文库译本按卷提供，选择「下载并阅读」可以直接用 Readium 打开该卷。下载选项支持 Sakura、GPT、有道的启用和优先顺序，也支持并列译文及中日排序。
- 书架沿用本地合并模式。关闭「合并书架」可显示独立本地页，开启「本地阅读模式」时隐藏线上发现。
- 新导入 EPUB 使用 `flutter_readium 0.3.3` 的 `loadPublication`，由 Readium 解析元数据、资源清单、正文顺序、封面和多级目录；原 EPUB 由 Readium Navigator 渲染；提取的文字只作为原搜索、书签和听书模块的辅助索引。
- 支持普通文件、内存数据及系统文件选择器授权的文件描述符。描述符输入只为原生解析生成临时 EPUB，解析完成后清理，不改变原文件。
- TXT 继续使用原 TXT 章节解析。Android 支持 EPUB、TXT、ZIP 以及文档转换。PDF、Kindle、FB2、DOCX、DOC、RTF、HTML 和 Markdown 转为 EPUB 阅读，保留原书。转换后的内容和版式取决于源格式。旧书库维护、目录升级及封面重建保留历史解析器，以兼容已有阅读坐标；此版本没有迁移已有书籍。

## 平台

Readium EPUB 导入支持 Android / iOS；HarmonyOS 暂无此插件实现，会明确提示不支持。
Android 最低 API 24、compileSdk 36，AGP 8.13.2、Kotlin 2.3.21；
iOS 最低 15.0，Podfile 已添加 Readium pod 源，插件指定 Swift toolkit 3.9.x。
选择 0.3.3 是为兼容现有 AGP 8 工程，避免引入要求 AGP 9 / API 37 的新版插件。
Android 阅读 Activity 使用 AudioServiceFragmentActivity 承载 Readium Fragment，同时保留音频服务。iOS 导入路径保留，当前预览 APK 的控件适配仅在 Android 验证。

## 验证

```sh
flutter pub get
dart run tools/verify_readium.dart
flutter analyze
```

`verify_readium.dart` 检查元数据、作者、正文顺序、封面关系、目录层级、
中文及空格编码、外部目录过滤，以及外部正文和不安全资源路径拒绝。

上游公开源码缺失的本地导入、扫描、批量管理、基础小组件和自定义 SSML 模块已在预览分支补齐。
声音增强和自动分卷合并暂时关闭，小组件与阅读报告采用基础样式。缺失的报告插画不再列入打包资源。
详见 `RELEASE_PREVIEW.md`。

### 在其他设备上续读

两台 Android 设备连接同一 Wi-Fi，在「我的 → 设置 → 局域网续读」启用。选中发现的另一台设备，核对两端的六位数字并分别确认连接。配对后在阅读页打开「在其他设备上续读」，选择要接收的设备。接收端已拥有同版本的书时只传位置，缺书时一并传送原书和目录。

续读使用作者在原项目 0.4.7 提交发布的发现、配对、书籍传输和增量同步实现。本分支为转交 EPUB 增加了可选的 Readium 定位。Android 使用原版 DNS-SD 插件，其他移动平台可使用原版的手动配对入口。[上游原始提交](https://github.com/mikufoxxx/Wenku8_Flutter/commit/1d2263782f454a8b419894c7d9c58b41137a6cf1)

已在 Flutter 3.47.9 / Dart 3.13.7 下完成依赖解析、完整 Flutter 资源打包、
18 项 Readium 适配检查及 5 项导入集成测试。新增的 GLSL 前向差分计算同时兼容 SkSL，
避免上游着色器的 GPU 导数函数阻止资源打包。
APK 由 `.github/workflows/preview-apk.yml` 编译、校验签名，并发布到 GitHub 预览 Release。

菜单与设置的验收步骤、模块边界见 [设置维护与验收](docs/SETTINGS_AUDIT.md)。

## 原阅读控件与 Readium 正文（预览版 3）

`ReaderPage` 继续使用原来的 Flutter 顶栏、底栏、目录、阅读设置、搜索、书签编辑器与听书面板；`ReadiumReaderBridge` 只替换正文引擎，不再另建一套阅读页面。独立 EPUB 的包解析、正文布局和渲染均由 Readium 处理，直接加载原书 XHTML、CSS、内嵌字体和图片。原书样式默认保留。

原控件的章节跳转、进度拖动、点击区域、音量键、自动滚动/翻页、字号、行距、四边留白、纸色、自选字体、背景图、搜索、书签定位、批注及听书跟随通过适配层驱动 Readium。精确续读与新书签保存 Readium locator；旧段落坐标在有文字索引时转换为文本定位。TXT 与手动合订本保留原阅读路径。Readium 的翻页动画与旧 Flutter 自绘动效不完全相同。

`third_party/flutter_readium` 基于 BSD-3-Clause 的 0.3.3，只增加原应用点击回调、每个正文资源的阅读偏好恢复、批注边框样式，以及窄范围的原生控制接口。Android 使用 Readium Kotlin Toolkit 3.4.0，使用 Android API 37 编译。自选字体与背景只读应用私有文件，通过样式送到 Readium，原 EPUB 文件不被改写。

样式样书：`python3 tools/create_readium_style_fixture.py`，包含外部 CSS、颜色、右对齐、边框、表格、不同字号和 ruby 注音。

## APK 固定签名

Release 构建必须提供 `android/key.properties` 和固定 keystore，缺少时直接失败，不回退 debug 签名。CI 从仓库 Secrets 恢复密钥，并用 `READIUM_SIGNING_SHA256` 固定证书指纹；私钥和密码不得进入 Git。推送只生成供验证的 artifact，验证后再发布 Release。

前两版使用了各自构建机器的临时 debug 密钥，私钥没有保留，无法用新密钥覆盖安装。这两版需要先通过应用内备份导出数据，再迁移到固定签名版；从固定签名版开始保持包名、证书一致，并递增 versionCode。

## 全屏页面与翻页效果（预览版 4）

Readium 的平台视图覆盖整个阅读页面，外部不再加正文留白。安全区、阅读边距与页脚空间进入原生文档内部排版，页面背景提升到根画布，保留书内独立色块。

`ReadiumPageSurface` 在翻页期间保留前后两张 Readium 页面图像，并复用 `ReaderTurnScope`、`ReaderSheetMotion` 和 `ReaderSpineTurn` 的动画。段落接续的分段取自当前 Readium DOM 的可见块边界，不另行分页或渲染文字。翻页结束即释放图像。

Android 点击与分页拖动通过 Readium `InputListener` 接入原控件，书内链接、脚注和选区优先由 Readium 处理。

## 开源许可

应用内「我的 → 关于Reading → 开源许可与字体授权」提供 Readium、字体和其他组件的许可。项目的上游许可差异及组件来源见 [第三方许可](docs/THIRD_PARTY.md)。
