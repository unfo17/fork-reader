# Reading · Readium 集成说明

[使用指南](README.md) · [早期移植与签名记录](https://github.com/unfo17/fork-reader/blob/94c17ee/README_READIUM.md)

Android 正式版使用 Readium Kotlin Toolkit 3.4.0。EPUB 由 Readium Navigator 渲染，搜索、书签和听书使用辅助索引。在线书源通过独立扩展安装，详见[书源开发指南](https://github.com/unfo17/reading-sources/blob/main/AUTHORING.md)。

## Android 本地阅读

- EPUB 由 Readium 打开。TXT 走文本分章与排版流程。ZIP 会拆分其中支持的图书，嵌套 ZIP 不会递归导入。
- MOBI、AZW、AZW3、PRC、PDF、FB2、DOC、DOCX、RTF、HTML、HTM、XHTML、MD、Markdown 先在本机转换为 EPUB。转换会重排内容，复杂样式和 PDF 的版面可能变化。加密或限制提取内容的文档不在支持范围内。
- 从 Preview 5 起，阅读器会在显示缺少文档头的章节时补全结构，兼容已有转换结果，原文件与 WK 编号保持不变。

## 跨设备同步（1.0.2 Preview 2 起）

在 Android 版打开「我的 → 设置 → 数据与存储 → 云同步」。首次连接会双向合并，请先备份重要数据。每个 GitHub 账号使用本人名下的 `Reading-Sync` 私有仓库。

- **登录 GitHub**。从 1.0.2 Preview 3 起，点击「登录 GitHub」会自动复制一次性验证码并打开 GitHub。粘贴验证码，确认授权后返回 Reading。输入同步密码后，应用会自动创建或使用个人私有仓库。GitHub 签发的短期令牌会在同步前按需续期。此方式申请 `repo` 权限，包含其他私有仓库的读写权限。
- **只授权同步仓库**。先在 GitHub 新建 `Reading-Sync` 私有仓库并初始化 README。创建细粒度个人访问令牌，仅选择这个仓库，授予 Contents 读写权限，在「高级选项」内填写。不要把令牌发到聊天、Issue 或代码仓库。
- **自行构建**。维护者可[注册 GitHub OAuth 应用](https://github.com/settings/applications/new)并勾选 Enable Device Flow，构建时传入 `--dart-define=READING_GITHUB_CLIENT_ID=公开的应用ID`。不要在应用或仓库中存放 Client Secret。旧版和未内置 ID 的构建仍支持手动填写 Client ID。
- **同步密码**。每台设备使用相同的独立密码，在本机加密后上传。请自行保管，无法通过 GitHub 找回。断开连接会清除本机保存的授权和加密密钥，保留已导入的书架数据和私有仓库。如需撤销授权，请同时在 GitHub 设置中撤销令牌或应用权限。

同步包括书架、图书信息、阅读位置、书签批注、分类和官网收藏快照。移出在线书架会同步，不会操作官网收藏。不会上传原书、离线正文、原尺寸封面、正文插图或书源登录凭据。

从 1.0.2 Preview 5 起，还可同步阅读历史、每日及分书时长、时段、阅读会话和阅读纪念。先升级所有设备，再从保有记录的设备开始同步。旧版写入快照时可能丢失新增字段。报告在本机根据合并后的记录生成。历史的隐藏与恢复独立于阅读位置，清空历史保留进度和统计。同步不会把读过但未收藏的书加入书架。纪念弹窗偏好、触摸坐标和设备设置留在本机。

本地书缺少原文件时，书架和立体书架会提供「未导入」与「未导入优先」。仅在原文件指纹、章节布局匹配后恢复精确的阅读位置。

从 1.0.2 Preview 4 起，本地书封面和已缓存的在线封面会生成最长 480 像素的缩略图，分批加密保存。升级后，先在有封面的设备上同步一次，再同步其他设备，即使没有原书或书源插件也能看到缩略图。本机有原图时优先显示原图。

换设备后，缺少书源的在线书可从详情页安装插件并重新登录。缺少原书的本地图书可以自行导入相同文件，或在同一局域网内配对两台设备，保持 Reading 在前台，点「续读」向持有原书的设备发送请求。对方确认后才会传输文件。

## 验证

```sh
flutter pub get
dart run tools/verify_readium.dart
flutter analyze
```

`verify_readium.dart` 检查元数据、作者、正文顺序、封面关系、目录层级、
中文及空格编码、外部目录过滤，以及外部正文和不安全资源路径拒绝。

### 在其他设备上续读

两台 Android 设备连接同一 Wi-Fi，在「我的 → 设置 → 局域网续读」启用。选中发现的另一台设备，核对两端的六位数字并分别确认连接。配对后在阅读页打开「在其他设备上续读」，选择要接收的设备。接收端已拥有同版本的书时只传位置，缺书时一并传送原书和目录。

续读使用作者在原项目 0.4.7 提交发布的发现、配对、书籍传输和增量同步实现。本分支为转交 EPUB 增加了可选的 Readium 定位。Android 使用原版 DNS-SD 插件，其他移动平台可使用原版的手动配对入口。[上游原始提交](https://github.com/mikufoxxx/Wenku8_Flutter/commit/1d2263782f454a8b419894c7d9c58b41137a6cf1)

## 开源许可

应用内「我的 → 关于Reading → 开源许可与字体授权」提供 Readium、字体和其他组件的许可。项目的上游许可差异及组件来源见 [第三方许可](docs/THIRD_PARTY.md)。
