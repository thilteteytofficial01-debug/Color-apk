import 'package:flutter/material.dart';
import '../app_settings.dart';
import '../app_theme.dart';
import '../onnx/weights.dart';
import '../theme/glass.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});
  final SettingsController controller;

  static const _license =
      'Model weights are licensed under CC BY-NC-SA 4.0 (separate download, non-commercial use only). See docs/licensing in the repository.';

  static const _sourceHint = {
    DownloadSource.auto: 'Primary first, auto-fallback to mirror on failure',
    DownloadSource.primary: 'Direct download from primary host (may be blocked on restricted networks)',
    DownloadSource.mirror: 'Download directly from mirror host',
  };
  static const _sourceLabel = {
    DownloadSource.auto: 'Auto (Recommended)',
    DownloadSource.primary: 'Primary Only',
    DownloadSource.mirror: 'Mirror Only',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.settings;
        return Scaffold(
          appBar: const GlassAppBar(title: 'Settings'),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              Text('Theme Mode', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<AppThemeMode>(
                segments: const [
                  ButtonSegment(
                      value: AppThemeMode.system,
                      icon: Icon(Icons.brightness_auto_outlined),
                      label: Text('System')),
                  ButtonSegment(
                      value: AppThemeMode.light,
                      icon: Icon(Icons.light_mode_outlined),
                      label: Text('Light')),
                  ButtonSegment(
                      value: AppThemeMode.dark,
                      icon: Icon(Icons.dark_mode_outlined),
                      label: Text('Dark')),
                ],
                selected: {s.themeMode},
                onSelectionChanged: (sel) =>
                    controller.update(s.copyWith(themeMode: sel.first)),
              ),
              const SizedBox(height: 20),
              Text('Color Theme', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final p in ThemePreset.values)
                    _PresetChip(
                      preset: p,
                      selected: s.themePreset == p,
                      onTap: () =>
                          controller.update(s.copyWith(themePreset: p)),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              Text('Background Style', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<BackgroundStyle>(
                segments: const [
                  ButtonSegment(
                      value: BackgroundStyle.monet,
                      icon: Icon(Icons.blur_on),
                      label: Text('Monet Flow')),
                  ButtonSegment(
                      value: BackgroundStyle.plain,
                      icon: Icon(Icons.crop_square_outlined),
                      label: Text('Plain')),
                ],
                selected: {s.backgroundStyle},
                onSelectionChanged: (sel) =>
                    controller.update(s.copyWith(backgroundStyle: sel.first)),
              ),
              const SizedBox(height: 8),
              Text('Monet Flow = animated 3-orb canvas (adapts to wallpaper when Color Theme is Dynamic, '
                  'warm paper otherwise); Plain = solid background to save GPU and battery.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 24),
              Text('Colorization Model', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<ColorModel>(
                segments: [
                  for (final m in ColorModel.values)
                    ButtonSegment(
                        value: m,
                        icon: const Icon(Icons.palette_outlined),
                        label: Text(m.label)),
                ],
                selected: {s.colorModel},
                onSelectionChanged: (sel) =>
                    controller.update(s.copyWith(colorModel: sel.first)),
              ),
              const SizedBox(height: 8),
              Text(s.colorModel.description,
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 24),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Line Art Cleanup'),
                subtitle: const Text('Optional MangaLineExtraction weights must be placed manually in the models directory '
                    'as manga_line_extraction.onnx; '
                    'falls back to original line art if missing or invalid.'),
                value: s.lineClean,
                onChanged: (value) => controller
                    .update(controller.settings.copyWith(lineClean: value)),
              ),
              const SizedBox(height: 24),
              Text('Model Download Source', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              RadioGroup<DownloadSource>(
                groupValue: s.downloadSource,
                onChanged: (v) {
                  if (v != null) {
                    controller.update(s.copyWith(downloadSource: v));
                  }
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final src in DownloadSource.values)
                      RadioListTile<DownloadSource>(
                        value: src,
                        title: Text(_sourceLabel[src]!),
                        subtitle: Text(_sourceHint[src]!),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Text('Inference Backend (Auto Mode)', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<InferenceBackend>(
                segments: const [
                  ButtonSegment(
                      value: InferenceBackend.auto,
                      icon: Icon(Icons.auto_awesome_outlined),
                      label: Text('Auto')),
                  ButtonSegment(
                      value: InferenceBackend.ort,
                      icon: Icon(Icons.grid_on_outlined),
                      label: Text('ORT')),
                  ButtonSegment(
                      value: InferenceBackend.mnn,
                      icon: Icon(Icons.memory_outlined),
                      label: Text('MNN')),
                ],
                selected: {s.inferenceBackend},
                onSelectionChanged: (sel) =>
                    controller.update(s.copyWith(inferenceBackend: sel.first)),
              ),
              const SizedBox(height: 8),
              Text(
                  'Auto = uses MNN if MNN weights are downloaded (mmap loading, steadier on low RAM), otherwise ONNX '
                  'Runtime. Selecting MNN requires downloading MNN weights on the Auto tab first; '
                  'changes take effect next time you open Auto.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 24),
              Text('About', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Text(_license, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        );
      },
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip(
      {required this.preset, required this.selected, required this.onTap});
  final ThemePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDynamic = preset == ThemePreset.dynamic;
    final preview = kPresetPreview[preset];
    return Tooltip(
      message: themePresetLabel(preset),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDynamic ? scheme.surfaceContainerHighest : preview,
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
              width: 3,
            ),
          ),
          child: isDynamic
              ? Icon(Icons.auto_awesome, color: scheme.primary, size: 22)
              : (selected
                  ? const Icon(Icons.check, color: Colors.white, size: 22)
                  : null),
        ),
      ),
    );
  }
}
