import 'dart:async';
import 'package:flutter/material.dart';
import '../config/app_config.dart';

/// Ultra-modern, professional animated splash & loading screen for Apex Financial OS.
/// Features a glowing geometric emblem, animated status ticker, and explicit version indicator.
class ApexSplashScreen extends StatefulWidget {
  final String statusText;

  const ApexSplashScreen({
    super.key,
    this.statusText = 'Initializing Apex Workspace...',
  });

  @override
  State<ApexSplashScreen> createState() => _ApexSplashScreenState();
}

class _ApexSplashScreenState extends State<ApexSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _glowAnimation;
  late final Animation<double> _scaleAnimation;

  final List<String> _loadingSteps = [
    'Securing Financial Enclave...',
    'Connecting Lakebase Ledger...',
    'Verifying Bahrain VAT Parameters (10%)...',
    'Loading Moving Average Engine (AVCO)...',
    'Initializing Multi-Register Terminal...',
  ];
  int _currentStepIdx = 0;
  Timer? _tickerTimer;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);

    _glowAnimation = Tween<double>(begin: 0.35, end: 0.95).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _scaleAnimation = Tween<double>(begin: 0.97, end: 1.03).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _tickerTimer = Timer.periodic(const Duration(milliseconds: 700), (t) {
      if (mounted) {
        setState(() {
          _currentStepIdx = (_currentStepIdx + 1) % _loadingSteps.length;
        });
      }
    });
  }

  @override
  void dispose() {
    _tickerTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final version = AppConfig.defaultAppVersion;

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0.0, -0.15),
            radius: 1.1,
            colors: [
              Color(0xFF1E293B), // Slate 800
              Color(0xFF0F172A), // Slate 900
              Color(0xFF070B14), // Deep Void Navy
            ],
            stops: [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Center animated brand core
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, child) {
                    return Transform.scale(
                      scale: _scaleAnimation.value,
                      child: Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF0F172A),
                          border: Border.all(
                            color: const Color(0xFF6366F1).withValues(alpha: _glowAnimation.value),
                            width: 2.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF6366F1).withValues(alpha: _glowAnimation.value * 0.45),
                              blurRadius: 36,
                              spreadRadius: 8,
                            ),
                            BoxShadow(
                              color: const Color(0xFF06B6D4).withValues(alpha: _glowAnimation.value * 0.25),
                              blurRadius: 20,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.auto_awesome,
                            size: 44,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 28),

                // Stylized Typography: "A P E X"
                ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    colors: [Colors.white, Color(0xFFE2E8F0), Color(0xFF94A3B8)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ).createShader(bounds),
                  child: const Text(
                    'A P E X',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 8.0,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // Enterprise Bahrain Subtitle
                const Text(
                  'BAHRAIN FINANCIAL & INVENTORY SUITE',
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2.5,
                    color: Color(0xFF94A3B8),
                  ),
                ),
                const SizedBox(height: 36),

                // Sleek Gradient Progress Indicator
                SizedBox(
                  width: 220,
                  height: 3.5,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: const LinearProgressIndicator(
                      backgroundColor: Color(0xFF1E293B),
                      valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF6366F1)),
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // Cycling Animated Security/Ledger Status Ticker
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: Text(
                    _loadingSteps[_currentStepIdx],
                    key: ValueKey<int>(_currentStepIdx),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.5,
                      color: Color(0xFFCBD5E1),
                    ),
                  ),
                ),
              ],
            ),

            // Bottom Version & Compliance Badge
            Positioned(
              bottom: 24,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B).withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFF334155).withValues(alpha: 0.6),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF10B981), // Emerald pulse dot
                        boxShadow: [
                          BoxShadow(
                            color: Color(0xFF10B981),
                            blurRadius: 6,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'v$version • Bahrain Enterprise Edition',
                      style: const TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: Color(0xFF94A3B8),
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
