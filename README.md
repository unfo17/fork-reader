# Reading

**Android 阅读器 · 本地书库 · Readium EPUB 排版 · 可选书源扩展**

[下载最新版 APK](https://github.com/unfo17/fork-reader/releases/latest) · [更新记录](https://github.com/unfo17/fork-reader/releases) · [书源仓库](https://github.com/unfo17/reading-sources) · [English](README_EN.md)

Reading 可以直接导入本地图书，无需注册或安装书源。想在线追更时，可以按需添加书源，把章节缓存到本机，离线继续阅读。

## 安装与更新

正式版面向 **Android 7.0 及以上的 ARM64 设备**。在发行页的 Assets 中下载以 `arm64-v8a.apk` 结尾的文件。已有 Reading 的用户可直接覆盖安装。

当前正式版为 [1.0.1](https://github.com/unfo17/fork-reader/releases/tag/v1.0.1%2B2444)。从 1.0.2 Preview 7 起，新安装默认开启自动检查更新，在「关于」中可关闭。预览版计划默认关闭，拒绝邀请后只提示正式版更新。手动打开再关闭计划可重新获得一次邀请。书源扩展单独更新，应用启动时会检查已添加的仓库。

## 从一本书开始

1. 在本地书库选择「导入」，选中 EPUB、TXT 或包含多本书的 ZIP。PDF、Kindle、FB2、Word、RTF、HTML 和 Markdown 等文档会先转换为 EPUB，排版可能与原文件有差异。
2. 打开图书详情，点击「开始阅读」。已有记录的图书可以选择「继续阅读」或「从头开始」。
3. 轻点阅读页中央打开菜单。在「外观」中调整字体、段落、屏幕和主题。默认只修改当前书，开启「应用全部」后同步到其他书籍。

| 想做什么 | 操作 |
| --- | --- |
| 整理书库 | 切换立体书架、列表或宫格。点击图书旁的更多按钮可移动分类、配置或删除书籍。 |
| 浏览长篇 EPUB | 通过多级目录或书内链接跳转，点击脚注查看文字和图片。长按上一章或下一章可直达书首或书尾。 |
| 换设备继续读 | 两台 Android 设备连接同一 Wi-Fi，在设置中启用「局域网续读」并配对，再从阅读菜单选择「在其他设备上续读」。 |
| 管理离线章节 | 在「设置 → 数据与存储 → 离线阅读 → 缓存任务」查看进度、取消或继续任务。 |

## 添加在线书源

1. 打开「我的 → 设置 → 书源扩展」，点击「添加 Reading 书源仓库」。也可以手动添加可信仓库。
2. 选择需要的扩展，核对访问域名和功能后安装。Reading 仓库提供机翻机器人、NovalPie 和 ESJ Zone。
3. 在「发现」切换书源。需要登录时，前往「设置 → 账户管理」。如果看不到「发现」，请检查是否已安装书源、是否开启了本地阅读模式。

搜索方式、个人收藏、作品评论、本章评论和 EPUB 下载等功能由各书源提供。遇到栏目或正文加载异常时，可先刷新仓库、更新扩展，再检查登录状态。

**手动添加仓库时可复制以下地址**

```text
https://github.com/unfo17/reading-sources
```

## 源码与反馈

- [1.0.1 正式版源码](https://github.com/unfo17/fork-reader/tree/v1.0.1%2B2444) · [当前开发分支](https://github.com/unfo17/fork-reader/tree/codex/reader-catalogue-search) · [书源开发指南](https://github.com/unfo17/reading-sources/blob/main/AUTHORING.md)
- [反馈应用问题](https://github.com/unfo17/fork-reader/issues)时，请附上应用版本、Android 版本和复现步骤。书源问题请注明扩展名称及版本，切勿上传密码、Cookie 或登录凭据。

Reading 基于 [Wenku8 Flutter](https://github.com/mikufoxxx/Wenku8_Flutter) 开发，使用 [Readium](https://github.com/readium/kotlin-toolkit) 解析和渲染 EPUB。感谢原作者和开源社区。

应用免费，不附带小说文件。第三方网站自行管理内容、账号、积分和下载权限。请仅访问和保存有权使用的内容。

[许可文本](LICENSE) · [正式版版权与许可声明](https://github.com/unfo17/fork-reader/blob/v1.0.1%2B2444/NOTICE) · [第三方组件](https://github.com/unfo17/fork-reader/blob/v1.0.1%2B2444/docs/THIRD_PARTY.md)
