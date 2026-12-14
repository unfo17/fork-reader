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

class _GithubSyncPageState extends State<GithubSyncPage>
    with WidgetsBindingObserver {
  bool checking = false, recheckOnResume = false;
  bool authorizing = false;
  final _openedSetupPages = <Uri>{};
  GithubSession? authorizedSession;
  String? code, error;
  int ticket = 0;
  GithubReadingSync get sync => widget.sync;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && recheckOnResume) {
      recheckOnResume = false;
      checkInstallation();
    }
  }

  @override
  void dispose() {
    ticket++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void cancel() {
    setState(() {
      ticket++;
      authorizing = false;
      authorizedSession = null;
      code = error = null;
      checking = recheckOnResume = false;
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

  Future<void> signIn() async {
    if (authorizing || sync.busy) return;
    final generation = ++ticket;
    bool active() => mounted && generation == ticket;
    setState(() {
      error = null;
      _openedSetupPages.clear();
      authorizing = true;
      checking = recheckOnResume = false;
    });
    try {
      final id = await ReadingGithubApp.clientId();
      if (!active()) return;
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
      setState(() {
        authorizedSession = value;
        authorizing = false;
        code = error = null;
      });
      await checkInstallation();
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

  Future<void> openSetup(Uri uri) async {
    final generation = ticket;
    recheckOnResume = true;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Also support phones with no browser configured.
    }
    if (!mounted || generation != ticket) return;
    recheckOnResume = false;
    setState(() => error = '请在浏览器打开 $uri');
  }

  Future<void> checkInstallation() async {
    final session = authorizedSession;
    if (checking || session == null || sync.busy) return;
    final generation = ticket;
    setState(() {
      checking = true;
      error = null;
    });
    Uri? nextPage;
    try {
      final current = await session.renewIfNeeded();
      if (!mounted || generation != ticket) return;
      authorizedSession = current;
      await sync.connect(
        current,
        active: () => mounted && generation == ticket,
      );
      if (!mounted || generation != ticket) return;
      if (sync.login != null) {
        cancel();
        return;
      }
      final setup = sync.setupRequired;
      // First-time installation and approval of changed permissions are
      // distinct. Backing out of either page must never cause a redirect loop.
      if (setup != null && _openedSetupPages.add(setup.url)) {
        nextPage = setup.url;
      }
    } catch (e) {
      if (mounted && generation == ticket) {
        error = e is FormatException ? e.message : '无法检查仓库，请检查网络后重试';
      }
    } finally {
      if (mounted && generation == ticket) setState(() => checking = false);
    }
    if (nextPage != null && mounted && generation == ticket) {
      await openSetup(nextPage);
    }
  }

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

  List<Widget> get installationForm {
    final setup = sync.setupRequired;
    return [
      if (setup != null)
        GlassPillButton(
          icon: CupertinoIcons.lock_shield,
          label: setup.installationId == null
              ? '安装 Reading Sync'
              : '检查 GitHub 授权',
          onPressed: () => openSetup(setup.url),
        ),
      GlassTextButton(
        onPressed: checkInstallation,
        child: const AppText('重新检查授权'),
      ),
      if (setup != null &&
          (setup.creationDenied || setup.installationId == null))
        GlassTextButton(
          onPressed: () => openSetup(
            Uri.https('github.com', '/new', {
              'name': GithubSyncStore.repo,
              'visibility': 'private',
            }),
          ),
          child: const AppText('手动创建私有仓库'),
        ),
    ];
  }

  List<Widget> get accountControls {
    if (sync.login != null)
      return [
        hint(
          sync.longLived
              ? '长期授权 · 手机直连 GitHub，无需定期续期。'
              : '短期授权 · 手机直连 GitHub，按需自动续期。',
        ),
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
    if (authorizedSession != null) {
      return [
        if (checking)
          hint('正在检查或创建 Reading-Sync 私有仓库…')
        else
          ...installationForm,
        GlassTextButton(
          onPressed: sync.busy ? null : cancel,
          child: const AppText('返回登录'),
        ),
      ];
    }
    return [
      hint(
        '登录时会复制一次性验证码并打开 GitHub。首次使用请按提示安装 Reading Sync。授权后若没有 Reading-Sync，将自动创建私有仓库。仅授权此仓库后开始同步。',
      ),
      GlassPillButton(
        icon: CupertinoIcons.person_crop_circle,
        label: '登录 GitHub',
        onPressed: sync.busy ? null : signIn,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: '云同步',
    code: 'LIBRARY / CLOUD',
    child: ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final feedback =
            error ??
            (authorizing || (checking && sync.login == null)
                ? null
                : sync.message);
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
                if (sync.login == null && !authorizing && !checking)
                  hint('同步记录不额外加密。拥有仓库读取权限的人可查看阅读历史和批注。旧版加密记录不会导入。'),
                if (feedback != null && authorizedSession != null)
                  hint(feedback),
                ...accountControls,
                if (feedback != null && authorizedSession == null)
                  hint(feedback),
              ]),
              const SizedBox(height: 26),
              const ArchiveSection(title: '同步范围', code: 'SYNC / DATA'),
              const SizedBox(height: 14),
              panel([
                hint('同步书架、分类、书籍信息、封面缩略图、官网收藏快照、进度、书签批注、阅读历史、统计和阅读纪念。'),
                hint('移出在线书架、清除历史也会同步。原书、缓存正文、原图和书源登录凭据留在本机。'),
              ]),
            ],
          ),
        );
      },
    ),
  );
}
