// 自适应窗口断点（复用自 moonmusic）。

import 'package:material_ui/material_ui.dart';

/// 宽度档位：<600、600–839、840–1199、1200–1599、>=1600 dp。
enum WindowWidthClass {
  compact,
  medium,
  expanded,
  large,
  extraLarge;

  static WindowWidthClass fromWidth(double width) {
    if (width < 600) return compact;
    if (width < 840) return medium;
    if (width < 1200) return expanded;
    if (width < 1600) return large;
    return extraLarge;
  }

  bool operator >=(WindowWidthClass other) => index >= other.index;
  bool operator <(WindowWidthClass other) => index < other.index;
}

extension WindowSizeContext on BuildContext {
  WindowWidthClass get widthClass =>
      WindowWidthClass.fromWidth(MediaQuery.sizeOf(this).width);
}
