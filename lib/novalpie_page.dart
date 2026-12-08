import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'archive_feature_ui.dart';

enum NovalPieDestination {
  login('/login'),
  search('/search'),
  library('/');

  const NovalPieDestination(this.path);

  final String path;
  Uri get url => Uri.https('novalpie.cc', path);
}

Future<void> openNovalPie(
  BuildContext context,
  NovalPieDestination destination,
) async {
  final url = destination.url;
  // A browser tab keeps the site's own authentication and verification flow.
  if (!kIsWeb) {
    try {
      if (await supportsLaunchMode(LaunchMode.inAppBrowserView) &&
          await launchUrl(url, mode: LaunchMode.inAppBrowserView)) {
        return;
      }
    } catch (_) {
      // Opening the system browser remains available on this platform.
    }
  }
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } catch (_) {
    // The device might not have an available browser.
  }
  if (context.mounted) showNovelFeedback(context, '无法打开 NovalPie 官网');
}

class NovalPieAccountPage extends StatelessWidget {
  const NovalPieAccountPage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    padding: featurePadding(context),
    children: [
      const AppText('使用 NovalPie 官网登录，账号会话由浏览器管理。'),
      const SizedBox(height: 16),
      FeatureEntry(
        key: const ValueKey('novalpie-login'),
        title: '登录或注册',
        subtitle: 'novalpie.cc',
        icon: CupertinoIcons.person_crop_circle,
        onTap: () => openNovalPie(context, NovalPieDestination.login),
      ),
      const SizedBox(height: 14),
      FeatureEntry(
        key: const ValueKey('novalpie-search'),
        title: '搜索与阅读',
        icon: CupertinoIcons.search,
        onTap: () => openNovalPie(context, NovalPieDestination.search),
      ),
      const SizedBox(height: 14),
      FeatureEntry(
        key: const ValueKey('novalpie-library'),
        title: '收藏与阅读历史',
        icon: CupertinoIcons.bookmark,
        onTap: () => openNovalPie(context, NovalPieDestination.library),
      ),
    ],
  );
}
