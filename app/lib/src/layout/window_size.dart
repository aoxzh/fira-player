// Android 16 / Material 3 Expressive 窗口尺寸分级（宽度 5 档 + 高度 3 档）。
// 保留全部历史公开标识符（WindowWidthClass / WindowSizeContext）向后兼容。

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
  bool operator >(WindowWidthClass other) => index > other.index;
  bool operator <=(WindowWidthClass other) => index <= other.index;
  bool operator <(WindowWidthClass other) => index < other.index;
}

/// 高度档位：<480（横屏小屏/分屏）、480–899（常规）、>=900 dp（大平板/桌面）。
enum WindowHeightClass {
  compact,
  medium,
  expanded;

  static WindowHeightClass fromHeight(double height) {
    if (height < 480) return compact;
    if (height < 900) return medium;
    return expanded;
  }

  bool operator >=(WindowHeightClass other) => index >= other.index;
  bool operator >(WindowHeightClass other) => index > other.index;
  bool operator <=(WindowHeightClass other) => index <= other.index;
  bool operator <(WindowHeightClass other) => index < other.index;
}

extension WindowSizeContext on BuildContext {
  WindowWidthClass get widthClass =>
      WindowWidthClass.fromWidth(MediaQuery.sizeOf(this).width);

  WindowHeightClass get heightClass =>
      WindowHeightClass.fromHeight(MediaQuery.sizeOf(this).height);
}
