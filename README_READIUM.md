# Reading · Readium 集成说明

[使用指南](README.md) · [早期移植与签名记录](https://github.com/unfo17/fork-reader/blob/94c17ee/README_READIUM.md)

Android 正式版使用 Readium Kotlin Toolkit 3.4.0。EPUB 由 Readium Navigator 渲染，搜索、书签和听书使用辅助索引。在线书源通过独立扩展安装，详见[书源开发指南](https://github.com/unfo17/reading-sources/blob/main/AUTHORING.md)。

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
