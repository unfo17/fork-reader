import 'package:flutter/cupertino.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';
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

  bool advanced = projectClientId.isEmpty;

  Widget hint(String text) => AppText(
    text,
    style: TextStyle(
      fontSize: 13,
      height: 1.65,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );

  Widget panel(List<Widget> content) => ContentPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, item) in content.indexed) ...[
          if (index > 0) const SizedBox(height: 12),
          item,
        ],
      ],
    ),
  );

  Widget field(
    TextEditingController controller,
    String label, {
    bool secret = true,
  }) => TextField(
    controller: controller,
    enabled: !sync.busy,
    obscureText: secret,
    enableSuggestions: false,
    autocorrect: false,
    decoration: InputDecoration(labelText: label),
  );

  List<Widget> get passwordForm => [
    field(password, '同步密码（至少 10 位）'),
    hint(
      '请设置独立的同步密码。Reading 在本机用它生成密钥，加密后再上传。换设备需用同一密码解密，GitHub 无法帮你找回。首次同步会合并两端数据。',
    ),
    GlassPillButton(
      icon: CupertinoIcons.lock_shield,
      label: '连接并同步',
      onPressed: sync.busy ? null : connect,
      loading: sync.busy,
    ),
  ];

  Widget get manualLogin => panel([
    field(client, '自定义 Client ID（需启用 Device Flow）', secret: false),
    GlassTextButton(
      onPressed: sync.busy ? null : () => signIn(custom: true),
      child: const AppText('使用自定义应用登录'),
    ),
    const ArchiveSection(title: '个人仓库令牌', code: 'GITHUB / TOKEN'),
    hint('先创建 Reading-Sync 私有仓库并初始化 README，再生成仅授权此仓库、Contents 可读写的细粒度令牌。'),
    Wrap(
      spacing: 10,
      children: [
        GlassTextButton(
          compact: true,
          onPressed: () => launchUrl(
            Uri.parse(
              'https://github.com/new?name=Reading-Sync&visibility=private',
            ),
          ),
          child: const AppText('创建仓库'),
        ),
        GlassTextButton(
          compact: true,
          onPressed: () => launchUrl(
            Uri.parse('https://github.com/settings/personal-access-tokens/new'),
          ),
          child: const AppText('配置令牌'),
        ),
      ],
    ),
    field(token, '仓库令牌'),
    ...passwordForm,
  ]);

  List<Widget> get accountControls {
    if (sync.login != null)
      return [
        Row(
          children: [
            const Expanded(
              child: AppText(
                '自动同步',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            AppControls.toggle(
              context,
              value: sync.automatic,
              onChanged: sync.busy ? null : sync.setAutomatic,
            ),
          ],
        ),
        hint('书架、阅读进度、批注或统计变化后自动同步，连续操作会合并。打开应用或回到前台时检查其他设备的改动。'),
        if (sync.last > 0)
          hint(
            '上次同步  ${DateTime.fromMillisecondsSinceEpoch(sync.last).toString().substring(0, 16)}',
          ),
        GlassPillButton(
          icon: CupertinoIcons.arrow_2_circlepath,
          label: '立即同步',
          onPressed: sync.busy ? null : sync.sync,
          loading: sync.busy,
        ),
        GlassTextButton(
          onPressed: sync.busy ? null : sync.disconnect,
          child: const AppText('断开连接，保留仓库与已导入数据'),
        ),
      ];
    if (authorizing)
      return [
        if (code != null) ...[
          hint('在 GitHub 粘贴验证码并确认授权，完成后返回 Reading。'),
          SelectableText(
            code!,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          GlassPillButton(
            icon: CupertinoIcons.doc_on_clipboard,
            label: '重新复制并打开 GitHub',
            onPressed: openGithub,
          ),
        ] else
          hint('正在获取 GitHub 验证码…'),
        GlassTextButton(onPressed: cancel, child: const AppText('取消登录')),
      ];
    if (authorizedSession != null)
      return [
        hint('GitHub 已授权。连接时将自动创建或使用你的 Reading-Sync 私有仓库。'),
        ...passwordForm,
        GlassTextButton(
          onPressed: sync.busy ? null : cancel,
          child: const AppText('返回登录'),
        ),
      ];
    return [
      if (projectClientId.isNotEmpty) ...[
        hint(
          '登录时会复制一次性验证码并打开 GitHub。授权范围包含其他私有仓库的读写权限（repo）。仅授权同步仓库可在高级选项中使用令牌。',
        ),
        GlassPillButton(
          icon: CupertinoIcons.person_crop_circle,
          label: '登录 GitHub',
          onPressed: sync.busy ? null : () => signIn(),
        ),
      ] else
        hint('当前构建未配置 GitHub 登录，请使用自定义应用或仓库令牌。'),
    ];
  }

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: '云同步',
    code: 'LIBRARY / CLOUD',
    child: ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final showAdvanced =
            sync.login == null && !authorizing && authorizedSession == null;
        final feedback = error ?? sync.message;
        return SingleChildScrollView(
          padding: featurePadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              panel([
                Row(
                  children: [
                    const ArchiveIcon(CupertinoIcons.cloud, size: 21),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppText(
                        sync.login == null
                            ? 'GitHub · Reading-Sync'
                            : '${sync.login} / Reading-Sync',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                ...accountControls,
                if (feedback != null && !(showAdvanced && advanced))
                  hint(feedback),
              ]),
              if (showAdvanced) ...[
                const SizedBox(height: 14),
                ContentPanel(
                  onTap: sync.busy
                      ? null
                      : () => setState(() => advanced = !advanced),
                  child: Row(
                    children: [
                      const ArchiveIcon(
                        CupertinoIcons.slider_horizontal_3,
                        size: 21,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: AppText(
                          '高级选项',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      ArchiveIcon(
                        advanced
                            ? CupertinoIcons.chevron_up
                            : CupertinoIcons.chevron_down,
                        size: 14,
                      ),
                    ],
                  ),
                ),
                if (advanced) ...[
                  const SizedBox(height: 14),
                  manualLogin,
                  if (feedback != null) hint(feedback),
                ],
              ],
              const SizedBox(height: 26),
              const ArchiveSection(title: '同步范围', code: 'SYNC / DATA'),
              const SizedBox(height: 14),
              panel([
                hint('加密同步书架、分类、书籍信息、封面缩略图、官网收藏快照、进度、书签批注、阅读历史、统计和阅读纪念。'),
                hint('移出在线书架、清除历史也会同步。原书、缓存正文、原图和书源登录凭据留在本机。'),
              ]),
            ],
          ),
        );
      },
    ),
  );
}
