# Reading · Readium 集成说明

[使用指南](README.md) · [早期移植与签名记录](https://github.com/unfo17/fork-reader/blob/94c17ee/README_READIUM.md)

Android 正式版使用 Readium Kotlin Toolkit 3.4.0。EPUB 由 Readium Navigator 渲染，搜索、书签和听书使用辅助索引。在线书源通过独立扩展安装，详见[书源开发指南](https://github.com/unfo17/reading-sources/blob/main/AUTHORING.md)。

## Android 本地阅读

- EPUB 由 Readium 打开。TXT 走文本分章与排版流程。ZIP 会拆分其中支持的图书，嵌套 ZIP 不会递归导入。
- MOBI、AZW、AZW3、PRC、PDF、FB2、DOC、DOCX、RTF、HTML、HTM、XHTML、MD、Markdown 先在本机转换为 EPUB。转换会重排内容，复杂样式和 PDF 的版面可能变化。加密或限制提取内容的文档不在支持范围内。
- 从 Preview 5 起，阅读器会在显示缺少文档头的章节时补全结构，兼容已有转换结果，原文件与 WK 编号保持不变。

## 跨设备同步（1.0.2 Preview 2 起）

在 Android 版打开「我的 → 设置 → 数据与存储 → 云同步」。首次连接会双向合并，请先备份重要数据。每个 GitHub 账号使用本人名下的 `Reading-Sync` 私有仓库。

从 1.0.2 Preview 10 起，云同步仅使用 GitHub App 授权，无需同步密码。同步记录不另加密，任何拥有仓库读取权限的人都可查看记录。新版使用独立的 `reading-v3/` 目录，不读取或迁移旧加密数据。升级后请先在保留阅读记录的设备上重新登录，再连接其他设备。请在 [GitHub 授权设置](https://github.com/settings/applications)撤销之前的 OAuth App 授权，使用过个人访问令牌的用户也可以在 GitHub 删除旧令牌。

1. 点击「登录 GitHub」，粘贴 Reading 复制的一次性验证码，确认应用与账号后返回 Reading。
2. 从 Preview 13 起，如果尚未安装 [Reading Sync by unfo17](https://github.com/apps/reading-sync-by-unfo17/installations/new)，登录后会自动打开 GitHub 安装页。选择个人账号并确认安装。之前安装过的用户可能需要批准新增的建仓权限。
3. 返回 Reading 后会继续同一次登录。没有 `Reading-Sync` 时会在本人账号下创建并初始化私有仓库。已有同名仓库会先检查归属、可见性和写入权限。若 GitHub 打开仓库授权设置，选择 **Only select repositories**，只勾选 `Reading-Sync`，保存后回到 Reading。若安装页要求先选择已有仓库，可用「手动创建私有仓库」新建 `Reading-Sync` 并选择 **Private**。后台同步不会重建已删除的仓库。
4. 验证通过后自动合并书架和阅读记录。断开连接会清除本机保存的授权，保留已导入的数据和私有仓库。可在 [GitHub App 设置](https://github.com/settings/installations)卸载应用。

从 Preview 12 起，登录、授权续期和同步都由手机直连 GitHub。云同步页会显示当前授权类型。长期授权无需定期续期，旧版的短期授权仍会按需续期。GitHub App 开启长期授权后，已有用户可以先完成一次同步，再断开连接并重新登录获取新的授权。授权凭据加密保存在本机。设备遗失时，请及时在 [GitHub 授权设置](https://github.com/settings/apps/authorizations)中撤销授权。

自行构建时，维护者可[注册公开 GitHub App](https://github.com/settings/apps/new)，启用 Device Flow，关闭 Webhook 和安装时的网页授权，仓库权限开启 Contents 读写并保留默认的 Metadata 只读。自动建仓还需开启 Repository creation 读写，无需授予 Administration 权限。构建参数为 `--dart-define=READING_GITHUB_APP_SLUG=应用路径名` 和 `--dart-define=READING_GITHUB_APP_OWNER=发布者数字ID`。客户端通过 GitHub 核对发布者并获取公开 Client ID，使用设备码授权，不请求强制过期的作用域。用户令牌的有效期由 GitHub App 的设置决定。若 GitHub 提供关闭令牌过期的选项，可在应用注册设置中关闭。无需部署中转服务或在 APK 放置私钥、Client Secret。

从 1.0.2 Preview 7 起，启用自动同步后，连续编辑会合并，停止操作约 10 秒后同步。持续编辑最多等待 90 秒，退到后台时尝试立即提交待同步的操作。应用启动和回到前台时会检查其他设备的变化，空闲时不再每 5 分钟轮询。

同步包括书架、图书信息、阅读位置、书签批注、分类和官网收藏快照。移出在线书架会同步，不会操作官网收藏。不会上传原书、离线正文、原尺寸封面、正文插图或书源登录凭据。

新版将小型记录保存为 JSON。记录超过 640000 字节时，应用会分片压缩，复用已上传的相同分片。所有分片上传成功后才更新索引。网络中断或版本冲突时最多再尝试两次。记录上限为压缩前 64 MiB，超过时会停止上传，保留原有云端版本。旧版无法读取分片格式，使用云同步前请更新所有设备。

相同文件按 WK 编号及文件指纹匹配。对于重新打包或修订的版本，若原书缺失、书名和作者一致、目录顺序或上次阅读的章节名唯一匹配，可在详情页确认使用本机版本，从对应章节开头阅读。不同版本保留各自的进度与批注。该功能需要有原书的设备先同步一次。

从 1.0.2 Preview 5 起，还可同步阅读历史、每日及分书时长、时段、阅读会话和阅读纪念。先升级所有设备，再从保有记录的设备开始同步。报告在本机根据合并后的记录生成。历史的隐藏与恢复独立于阅读位置，清空历史保留进度和统计。同步不会把读过但未收藏的书加入书架。纪念弹窗偏好、触摸坐标和设备设置留在本机。

本地书缺少原文件时，书架和立体书架会提供「未导入」与「未导入优先」。仅在原文件指纹、章节布局匹配后恢复精确的阅读位置。

从 1.0.2 Preview 4 起，本地书封面和已缓存的在线封面会生成最长 480 像素的缩略图，分批保存。升级后，先在有封面的设备上同步一次，再同步其他设备，即使没有原书或书源插件也能看到缩略图。本机有原图时优先显示原图。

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
