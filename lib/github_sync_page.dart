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
  // Only the public OAuth application identifier belongs in the APK.
  static const projectClientId = String.fromEnvironment(
    'READING_GITHUB_CLIENT_ID',
    defaultValue: 'Ov23liLmzk9mQ4XhJ2fN',
  );
  bool authorizing = false;
  GithubSession? authorizedSession;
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

  void cancel() {
    setState(() {
      ticket++;
      authorizing = false;
      authorizedSession = null;
      code = error = null;
      password.clear();
      token.clear();
    });
  }

  Future<void> openGithub() async {
    final generation = ticket;
    final value = code;
    if (value == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!mounted || ticket != generation || code != value) return;
      if (await launchUrl(
        Uri.parse('https://github.com/login/device'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // The code can also be entered manually on another device.
    }
    if (mounted && ticket == generation && code == value) {
      setState(() => error = '请在浏览器打开 github.com/login/device 并输入上方验证码');
    }
  }

  Future<void> signIn({bool custom = false}) async {
    if (authorizing || sync.busy) return;
    final id = custom ? client.text.trim() : projectClientId;
    if (id.isEmpty) {
      setState(() => error = '请输入自定义应用的 Client ID');
      return;
    }
    final generation = ++ticket;
    bool active() => mounted && generation == ticket;
    setState(() {
      error = null;
      authorizing = true;
      token.clear();
      password.clear();
    });
    try {
      final value = await GithubSyncStore.authorize(
        id,
        (v) async {
          setState(() => code = v);
          await openGithub();
        },
        active,
        canPoll: () {
          final state = WidgetsBinding.instance.lifecycleState;
          return state == null || state == AppLifecycleState.resumed;
        },
      );
      if (!active()) return;
      if (custom) {
        await sync.lan.preferences.setString('githubReading.clientId', id);
      }
      if (!active()) return;
      setState(() {
        authorizedSession = value;
        error = null;
      });
    } catch (e) {
      if (active()) {
        setState(
          () => error = e is FormatException
              ? e.message
              : '无法完成 GitHub 授权，请检查网络后重试',
        );
      }
    } finally {
      if (active()) {
        setState(() {
          authorizing = false;
          code = null;
        });
      }
    }
  }

  Future<void> connect() async {
    if (sync.busy) return;
    final session = authorizedSession ?? GithubSession(token.text.trim());
    if (session.token.isEmpty || password.text.length < 10) {
      setState(
        () => error = session.token.isEmpty ? '请填写仓库令牌' : '同步密码至少需要 10 位',
      );
      return;
    }
    setState(() => error = null);
    await sync.connect(
      session,
      password.text,
      create: authorizedSession != null,
    );
    if (mounted && sync.login != null) cancel();
  }

  List<Widget> passwordForm(bool locked) => [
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
        '首次使用请设置独立密码，换设备时输入原同步密码。密码仅用于本机加密，遗失后无法找回。同步会合并书架和阅读记录，移出书架的操作也会同步，保留本地文件。',
      ),
    ),
    FilledButton(
      onPressed: locked ? null : connect,
      child: const Text('连接并同步'),
    ),
  ];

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
                '使用个人私有仓库加密同步书架、书籍信息、封面缩略图、官网收藏快照、进度、书签批注和分类。不上传原书、缓存正文、原尺寸封面、插图或书源登录凭据。',
              ),
              const SizedBox(height: 20),
              if (sync.login == null) ...[
                if (authorizing) ...[
                  if (code != null) ...[
                    const Text('在 GitHub 粘贴验证码并确认授权，完成后返回 Reading。'),
                    SelectableText(
                      code!,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    FilledButton(
                      onPressed: openGithub,
                      child: const Text('重新复制并打开 GitHub'),
                    ),
                  ] else
                    const Text('正在获取 GitHub 验证码…'),
                  TextButton(onPressed: cancel, child: const Text('取消登录')),
                ] else if (authorizedSession != null) ...[
                  const Text('GitHub 已授权。连接时将自动创建或使用你的 Reading-Sync 私有仓库。'),
                  ...passwordForm(locked),
                  TextButton(
                    onPressed: locked ? null : cancel,
                    child: const Text('返回登录'),
                  ),
                ] else ...[
                  const Text(
                    '登录时会复制一次性验证码并打开 GitHub。授权范围包含其他私有仓库的读写权限（repo）。如需仅授权同步仓库，可在高级选项中使用仓库令牌。',
                  ),
                  const SizedBox(height: 16),
                  if (projectClientId.isNotEmpty)
                    FilledButton(
                      onPressed: locked ? null : () => signIn(),
                      child: const Text('登录 GitHub'),
                    )
                  else
                    const Text('当前构建未配置 GitHub 登录，请使用自定义应用或仓库令牌。'),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: projectClientId.isEmpty,
                    title: const Text('高级选项'),
                    children: [
                      TextField(
                        enabled: !locked,
                        controller: client,
                        decoration: const InputDecoration(
                          labelText: '自定义 Client ID（需启用 Device Flow）',
                        ),
                      ),
                      TextButton(
                        onPressed: locked ? null : () => signIn(custom: true),
                        child: const Text('使用自定义应用登录'),
                      ),
                      const Divider(),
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
                      ...passwordForm(locked),
                    ],
                  ),
                ],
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
