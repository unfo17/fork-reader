# 自定义书源

从「我的 → 设置 → 书源扩展」添加仓库的 `index.json` 网址。在仓库里选择要安装的书源。安装后可在「发现」的书源扩展入口浏览和搜索，也可从「已安装」打开书源。卸载扩展会保留书签、阅读记录和已下载章节。

机翻机器人和 NovalPie 安装后，可在「我的 → 设置 → 账户管理」登录。Reading 打开时会检查已添加的仓库，「书源扩展」会标出可更新的书源。打开仓库并点「更新」，即可使用新的登录、阅读和下载规则。[Reading 书源仓库](https://github.com/unfo17/reading-sources)

## 复制一个可运行的示例

[示例仓库](./source-extension-example/index.json)提供一部自编短篇。可直接添加它的 [HTTPS 索引](https://raw.githubusercontent.com/unfo17/fork-reader/codex/reader-catalogue-search/docs/source-extension-example/index.json)。

1. 复制 `source-extension-example` 目录，放到支持公开 HTTPS 的静态站点。
2. 在 `source.json` 和 `index.json` 填写同一套 `id`、`name` 和 `version`。每个扩展对应一个书源。给不同的书源使用不同的反向域名 ID。
3. 修改 `source.json` 后运行 `shasum -a 256 source.json`，将摘要填到索引对应条目的 `sha256`。发布新版本时增加两处 `version`，再更新摘要。
4. 在应用中添加新的 `index.json` 网址，点击安装。

## 书源描述

`source.json` 使用 UTF-8。共有两种格式。

### JSON 图书接口

- `format` 为 `json`。`catalog` 指向返回 `{"books":[...]}` 的列表。每条书籍需要 `title` 与 `url`，可附加 `author`、`summary`、`genre`、`cover` 和 `complete`。
- 书籍详情由条目的 `url` 返回，包含同样的书籍字段和 `chapters` 数组。每章包含 `title` 与 `url`。
- 章节地址返回 `{"paragraphs":["第一段","第二段"]}`。应用会同时显示章节标题。搜索在图书列表中匹配标题、作者、分类和简介。
- `catalog` 默认相对于描述文件。列表中的图书链接、详情中的章节地址和封面都可使用相对链接。

### HTML 网页

使用 CSS 选择器识别服务器直接返回的内容。例如：

```json
{
  "schema": 1,
  "id": "org.example.library",
  "name": "示例网页书库",
  "version": 1,
  "format": "html",
  "baseUrl": "https://novels.example.org/",
  "catalog": "/novels/",
  "search": "/search?q={query}",
  "selectors": {
    "books": ".book",
    "bookLink": "a.title",
    "author": ".author",
    "summary": ".summary",
    "cover": "img.cover",
    "chapters": "#chapters li",
    "chapterLink": "a",
    "content": "article.novel-text"
  }
}
```

`books` 匹配列表条目，`bookLink` 在条目内提取标题与链接。`chapters` 匹配目录行，`chapterLink` 在行内定位章节链接。若目录选择器直接匹配链接，应用会直接读取该链接。`content` 匹配正文容器。填写 `search` 后，`{query}` 会自动编码为搜索关键词。省略 `search` 时在当前书源列表中搜索。正文提取段落文字。可填写 `selectors.title` 指定详情页书名，省略时优先读取 `h1`。当正文使用 `<br>` 分段时，可设置 `preserveLineBreaks: true`。开启 `includeImages` 可提取正文图片，开启 `allowExternalCovers` 可加载站外公开 HTTPS 封面。

## 发布与兼容

- 仓库索引及描述文件必须使用同一 HTTPS 站点。书源可通过 `baseUrl` 声明另一个 HTTPS 站点，安装前会显示该域名。目录、书籍、正文和封面应保持在此站点。
- 第一版支持公开的 JSON 接口和静态 HTML，适合自建站点及有权限使用的图书接口。插件使用声明式配置，兼容描述格式由 Reading 的 `schema` 字段标识。
- 保持书源 ID 和书籍、章节地址稳定，可继续使用已保存的阅读位置。第三方书源的界面与系统更新相互独立。

### 官网账户

Reading 官方仓库的 HTML 扩展可声明 `webAccount`。其中 `login`、`profile`、`logout` 为同源路径，`account` 是个人资料页中用户名的 CSS 选择器。未登录时此元素应为空。Android 和 iOS 通过官网 WebView 登录，账户管理保存显示名称，已登录的书目和正文请求使用网站会话。未声明此字段的 HTML 扩展仍可直接在发现页使用。
