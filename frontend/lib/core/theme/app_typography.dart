import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_colors.dart';

/// Apex Typography Hierarchy optimized for crystal-clear readability in Light Mode.
/// Uses Plus Jakarta Sans geometric sans-serif with tabular numerals for consistent financial alignments.
class AppTypography {
  static TextStyle get brandLogo => GoogleFonts.plusJakartaSans(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        letterSpacing: 3.0,
        color: AppColors.primaryText,
      );

  static TextStyle get pageHeading => GoogleFonts.plusJakartaSans(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        color: AppColors.primaryText,
        letterSpacing: -0.6,
      );

  static TextStyle get sectionHeading => GoogleFonts.plusJakartaSans(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: AppColors.primaryText,
        letterSpacing: -0.3,
      );

  static TextStyle get cardHeading => GoogleFonts.plusJakartaSans(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: AppColors.primaryText,
        letterSpacing: -0.2,
      );

  static TextStyle get body => GoogleFonts.plusJakartaSans(
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
        color: AppColors.primaryText,
        height: 1.45,
      );

  static TextStyle get bodyMedium => GoogleFonts.plusJakartaSans(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: AppColors.primaryText,
      );

  static TextStyle get bodySecondary => GoogleFonts.plusJakartaSans(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: AppColors.secondaryText,
        height: 1.4,
      );

  static TextStyle get navItem => GoogleFonts.plusJakartaSans(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: AppColors.secondaryText,
      );

  static TextStyle get tableHeader => GoogleFonts.plusJakartaSans(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: AppColors.secondaryText,
        letterSpacing: 0.3,
      );

  static TextStyle get tableCell => GoogleFonts.plusJakartaSans(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: AppColors.primaryText,
      );

  static TextStyle get metadata => GoogleFonts.plusJakartaSans(
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        color: AppColors.mutedText,
      );

  /// Tabular numerals for monetary figures to prevent jitter and maintain clean columns
  static TextStyle get financialMetricLarge => GoogleFonts.plusJakartaSans(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: AppColors.primaryText,
        letterSpacing: -0.5,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle get financialMetricMedium => GoogleFonts.plusJakartaSans(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: AppColors.primaryText,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle get financialTableAmount => GoogleFonts.plusJakartaSans(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: AppColors.primaryText,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle get buttonText => GoogleFonts.plusJakartaSans(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      );
}
