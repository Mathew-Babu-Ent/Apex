import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/app_config.dart';
import '../theme/app_colors.dart';

/// Minimalist, high-precision desktop bootstrap screen for Apex Financial OS.
/// Features a razor-sharp geometric delta emblem, authentic micro-loader, and clean typography.
class ApexSplashScreen extends StatelessWidget {
  final String statusText;

  const ApexSplashScreen({
    super.key,
    this.statusText = 'Loading workspace...',
  });

  @override
  Widget build(BuildContext context) {
    final version = AppConfig.defaultAppVersion;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A), // Clean deep slate
      body: SizedBox.expand(
        child: Stack(
          alignment: Alignment.center,
          children: [
          // Center clean brand core
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Geometric Architectural Apex Delta Mark
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF334155), width: 1.2),
                ),
                child: Center(
                  child: CustomPaint(
                    size: const Size(28, 28),
                    painter: _ApexDeltaPainter(),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Razor-sharp Typography: "A P E X"
              Text(
                'A P E X',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 6.0,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),

              // Architectural Subtitle
              Text(
                'COMMERCIAL FINANCIAL OS',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.0,
                  color: const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 32),

              // Minimalist 2px Micro Progress Bar
              SizedBox(
                width: 180,
                height: 2.5,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: const LinearProgressIndicator(
                    backgroundColor: Color(0xFF1E293B),
                    valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryAccent),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Genuine Authentic Status
              Text(
                statusText,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2,
                  color: const Color(0xFF94A3B8),
                ),
              ),
            ],
          ),

          // Bottom Version Tag
          Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF10B981),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'v$version • Bahrain Commercial Suite',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.3,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

/// Razor-sharp geometric Delta (Apex) vector mark
class _ApexDeltaPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.primaryAccent
      ..style = PaintingStyle.fill;

    final path = Path()
      ..moveTo(size.width * 0.5, 2.0)
      ..lineTo(size.width - 2.0, size.height - 2.0)
      ..lineTo(size.width * 0.5, size.height * 0.72)
      ..lineTo(2.0, size.height - 2.0)
      ..close();

    canvas.drawPath(path, paint);

    // Inner geometric facet
    final facetPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..style = PaintingStyle.fill;

    final facetPath = Path()
      ..moveTo(size.width * 0.5, 2.0)
      ..lineTo(size.width - 2.0, size.height - 2.0)
      ..lineTo(size.width * 0.5, size.height * 0.72)
      ..close();

    canvas.drawPath(facetPath, facetPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
