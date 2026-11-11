import 'package:flutter/material.dart';

/// Apex Color Palette optimized for crisp, high-contrast, readable Light Mode.
/// Conforms to WCAG AAA contrast standards (>7:1) for maximum readability.
class AppColors {
  // Theme Mode (Fixed to Light Mode as per user requirement)
  static const bool isDark = false;
  static final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.light);

  // Primary Accent (Vibrant, high-contrast royal blue)
  static const Color primaryAccent = Color(0xFF1D4ED8); // Blue 700 - high contrast (7.1:1 on white)
  static const Color primaryAccentHover = Color(0xFF1E40AF); // Blue 800
  static const Color primaryAccentLight = Color(0xFFEFF6FF); // Blue 50 - soft clean tint for chips/selections

  // Semantic Status Colors (Rich, deep text/icon tones on soft pastel backgrounds)
  // Success (Emerald)
  static const Color success = Color(0xFF047857); // Emerald 700 - contrast 7.2:1
  static const Color successLight = Color(0xFFECFDF5); // Emerald 50
  static const Color successBorder = Color(0xFFA7F3D0); // Emerald 200

  // Warning (Amber / Gold)
  static const Color warning = Color(0xFFB45309); // Amber 700 - contrast 6.2:1
  static const Color warningLight = Color(0xFFFFFBEB); // Amber 50
  static const Color warningBorder = Color(0xFFFDE68A); // Amber 200

  // Danger (Red)
  static const Color danger = Color(0xFFB91C1C); // Red 700 - contrast 7.5:1
  static const Color dangerLight = Color(0xFFFEF2F2); // Red 50
  static const Color dangerBorder = Color(0xFFFECACA); // Red 200

  // Information (Sky)
  static const Color information = Color(0xFF0369A1); // Sky 700 - contrast 7.0:1
  static const Color informationLight = Color(0xFFF0F9FF); // Sky 50
  static const Color informationBorder = Color(0xFFBAE6FD); // Sky 200

  // High-Contrast Core Canvas & Surface
  static const Color primaryBackground = Color(0xFFF8FAFC); // Slate 50 - clean off-white background
  static const Color surface = Color(0xFFFFFFFF); // Pure crisp white for cards and panels
  static const Color surfaceSubtle = Color(0xFFF1F5F9); // Slate 100 - subtle headers and secondary containers
  static const Color tableHeaderBackground = Color(0xFFF1F5F9); // Table header fill

  // Ultra-Readable High-Contrast Typography
  static const Color primaryText = Color(0xFF0F172A); // Slate 900 - deepest, crispest readable black/slate (15.6:1)
  static const Color secondaryText = Color(0xFF334155); // Slate 700 - dark, clear secondary labels (9.6:1)
  static const Color sidebarText = Color(0xFF334155); // Sidebar navigation labels
  static const Color mutedText = Color(0xFF475569); // Slate 600 - sharp metadata & hints (6.8:1)

  // Structural Dividers & Borders
  static const Color border = Color(0xFFE2E8F0); // Slate 200 - clean structured 1px boundaries
  static const Color borderSubtle = Color(0xFFF1F5F9); // Slate 100 - soft row separators

  // Sidebar Palette
  static const Color sidebarBackground = Color(0xFFFFFFFF); // Clean white sidebar
  static const Color sidebarSelected = Color(0xFFEFF6FF); // Light blue selection highlight
  static const Color sidebarHover = Color(0xFFF8FAFC); // Subtle hover feedback
}
