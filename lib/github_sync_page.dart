import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'github_reading_sync.dart';
import 'github_sync_store.dart';

class GithubSyncPage extends StatefulWidget {
  const GithubSyncPage(this.sync, {super.key});
  final GithubReadingSync sync;
  @override
  State<GithubSyncPage> createState() => _GithubSyncPageState();
}

class _GithubSyncPageState extends State<GithubSyncPage> {
  final client = TextEditingController(),
      token = TextEditingController(),
      password = TextEditingController();
  bool device = true, create = false, authorizing = false;
  String? code, error;
  int ticket = 0;
  GithubReadingSync get sync => widget.sync;
  @override
  void initState() {
    super.initState();
    client.text =
        sync.lan.preferences.getString('githubReading.clientId') ?? '';
  }

  @override
  void dispose() {
    ticket++;
    client.dispose();
    token.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    if (password.text.length < 10 ||
        (device ? client : token).text.trim().isEmpty) {
      setState(() => error = '请填写授权信息，并设置至少 10 位的同步密码');
      return;
    }
    final generation = ++ticket;
    setState(() {
      error = null;
      authorizing = true;
    });
    try {
      if (device)
        await sync.lan.preferences.setString(
          'githubReading.clientId',
          client.text.trim(),
        );
      if (!mounted || ticket != generation) return;
      final value = device
          ? await GithubSyncStore.authorize(
              client.text.trim(),
              (v) => setState(() => code = v),
              () => mounted && generation == ticket,
            )
          : token.text.trim();
      if (!mounted || generation != ticket) return;
      setState(() => code = null);
      await sync.connect(value, password.text, create);
      if (mounted) {
        password.clear();
        token.clear();
      }
    } catch (e) {
      if (mounted && ticket == generation)
        setState(
          () =>
              error = e is FormatException ? e.message : '无法完成 GitHub 授权，请检查网络',
        );
    } finally {
      if (mounted && ticket == generation)
        setState(() {
          authorizing = false;
          code = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('云同步')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: sync,
        builder: (context, _) {
          final locked = sync.busy || authorizing;
          return ListView(
            padding: const EdgeInsets.all(22),
            children: [
              Text(
                sync.login == null
                    ? 'GitHub · Reading-Sync'
                    : '${sync.login} / Reading-Sync',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                '使用个人私有仓库同步书架、书籍信息、官网收藏快照、进度、书签批注和分类。不上传原书、缓存正文、图片或书源登录凭据。',
              ),
              const SizedBox(height: 20),
              if (sync.login == null) ...[
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('网页登录')),
                    ButtonSegment(value: false, label: Text('仓库令牌')),
                  ],
                  selected: {device},
                  onSelectionChanged: locked
                      ? null
                      : (v) => setState(() {
                          device = v.single;
                          create = false;
                          error = null;
                        }),
                ),
                const SizedBox(height: 16),
                if (device) ...[
                  const Text(
                    '填写已启用 Device Flow 的 GitHub OAuth App 的公开 Client ID。此方式申请 repo 权限，可访问其他私有仓库。只授权单个仓库请选择「仓库令牌」。',
                  ),
                  TextField(
                    enabled: !locked,
                    controller: client,
                    decoration: const InputDecoration(labelText: 'Client ID'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('不存在时创建私有仓库'),
                    value: create,
                    onChanged: locked
                        ? null
                        : (v) => setState(() => create = v),
                  ),
                ] else ...[
                  const Text(
                    '请先创建 Reading-Sync 私有仓库并初始化 README，再生成仅授权此仓库、Contents 可读写的细粒度令牌。',
                  ),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.parse(
                            'https://github.com/new?name=Reading-Sync&visibility=private',
                          ),
                        ),
                        child: const Text('创建仓库'),
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.parse(
                            'https://github.com/settings/personal-access-tokens/new',
                          ),
                        ),
                        child: const Text('配置令牌'),
                      ),
                    ],
                  ),
                  TextField(
                    controller: token,
                    enabled: !locked,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: '个人仓库令牌'),
                  ),
                ],
                TextField(
                  controller: password,
                  enabled: !locked,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: '同步密码（至少 10 位）'),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '使用独立密码在本机加密。所有设备须使用相同密码，遗失后无法恢复。连接后立即双向合并，书架移除操作也会同步，不会删除本地文件。',
                  ),
                ),
                if (code != null) ...[
                  SelectableText(
                    code!,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  FilledButton(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: code!));
                      await launchUrl(
                        Uri.parse('https://github.com/login/device'),
                        mode: LaunchMode.externalApplication,
                      );
                    },
                    child: const Text('复制验证码并前往 GitHub'),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      ticket++;
                      authorizing = false;
                      code = null;
                    }),
                    child: const Text('取消授权'),
                  ),
                ] else
                  FilledButton(
                    onPressed: locked ? null : connect,
                    child: const Text('连接并同步'),
                  ),
              ] else ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动同步'),
                  subtitle: const Text('打开应用、回到前台及使用期间每 5 分钟检查'),
                  value: sync.automatic,
                  onChanged: locked ? null : sync.setAutomatic,
                ),
                if (sync.last > 0)
                  Text(
                    '上次同步  ${DateTime.fromMillisecondsSinceEpoch(sync.last).toString().substring(0, 16)}',
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: locked ? null : sync.sync,
                  child: const Text('立即同步'),
                ),
                TextButton(
                  onPressed: locked ? null : sync.disconnect,
                  child: const Text('断开连接，保留仓库与已导入数据'),
                ),
              ],
              if (locked) const LinearProgressIndicator(),
              if (error != null || sync.message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error ?? sync.message!),
                ),
            ],
          );
        },
      ),
    ),
  );
}
