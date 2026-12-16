import 'package:flutter/material.dart';

/// 「天泉连接」深色科技极简设计规范
class TianQuanTheme {
  static const Color bgCanvas = Color(0xFF090E1A);
  static const Color bgSurface = Color(0xFF111827);
  static const Color bgElevated = Color(0xFF162033);
  static const Color borderSubtle = Color(0xFF1F2B3F);

  static const Color accentEmerald = Color(0xFF10B981);
  static const Color accentCyan = Color(0xFF06B6D4);
  static const Color accentAmber = Color(0xFFF59E0B);
  static const Color accentDanger = Color(0xFFEF4444);

  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  static ThemeData buildDarkTheme() {
    const colorScheme = ColorScheme.dark(
      primary: accentEmerald,
      secondary: accentCyan,
      surface: bgSurface,
      error: accentDanger,
      onPrimary: Color(0xFF031510),
      onSecondary: Color(0xFF041418),
      onSurface: textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: bgCanvas,
      cardTheme: CardThemeData(
        color: bgSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderSubtle, width: 1),
        ),
      ),
      dividerColor: borderSubtle,
      snackBarTheme: SnackBarThemeData(
        backgroundColor: bgElevated,
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bgSurface,
        indicatorColor: accentEmerald.withValues(alpha: 0.16),
        height: 62,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? accentEmerald : textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? accentEmerald : textSecondary,
          );
        }),
      ),
    );
  }

  /// 根据延迟毫秒数返回直观信号颜色
  static Color delayColor(int? delayMs) {
    if (delayMs == null || delayMs <= 0) return textMuted;
    if (delayMs < 150) return accentEmerald;
    if (delayMs < 350) return accentAmber;
    return accentDanger;
  }
}
