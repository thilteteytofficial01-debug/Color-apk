// 首页：hero + 四张直达功能卡 + 关于/许可，作为壳层导航各目的地的对齐入口。
import 'package:flutter/material.dart';
import '../app_settings.dart';
import '../shell/destinations.dart';
import '../shell/screen_chrome.dart';
import '../theme/glass.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen(
      {super.key, required this.controller, required this.onNavigate});
  final SettingsController controller;
  final ValueChanged<AppDestination> onNavigate;

  static const _license =
      'Model weights are licensed under CC BY-NC-SA 4.0 (separate download, non-commercial use only). See docs/licensing in the repository.';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: screenAppBar(context, title: 'Home', controller: controller),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Manga Colorizer',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w500, color: scheme.primary)),
          const SizedBox(height: 4),
          const Text('Manga Colorizer · On-Device Hints & Auto'),
          const SizedBox(height: 20),
          // 2×2 网格：同列同宽、childAspectRatio 固定故同高，四卡尺寸完全一致。
          GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.0,
            children: [
              _card(context, AppDestination.colorize, 'Colorize (Hints)', 'Tap to place color hints'),
              _card(context, AppDestination.auto, 'Auto', 'One-tap on-device ONNX'),
              _card(context, AppDestination.gallery, 'Gallery', 'Browse saved results'),
              _card(context, AppDestination.logs, 'Logs', 'View runtime logs'),
            ],
          ),
          const SizedBox(height: 24),
          Text('About', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Text(_license, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _card(
      BuildContext context, AppDestination dest, String title, String sub) {
    return GlassCard(
      onTap: () => onNavigate(dest),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(dest.icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 10),
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(sub, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
