// 底部导航目的地：单一真源，壳与各屏据此渲染 label/icon 并映射索引。
import 'package:flutter/material.dart';

enum AppDestination { home, colorize, auto, gallery, logs }

extension AppDestinationX on AppDestination {
  String get label => switch (this) {
        AppDestination.home => 'Home',
        AppDestination.colorize => 'Hints',
        AppDestination.auto => 'Auto',
        AppDestination.gallery => 'Gallery',
        AppDestination.logs => 'Logs',
      };

  IconData get icon => switch (this) {
        AppDestination.home => Icons.home_outlined,
        AppDestination.colorize => Icons.brush_outlined,
        AppDestination.auto => Icons.auto_fix_high,
        AppDestination.gallery => Icons.photo_library_outlined,
        AppDestination.logs => Icons.receipt_long_outlined,
      };
}
