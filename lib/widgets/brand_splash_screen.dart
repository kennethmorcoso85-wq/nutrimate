import 'package:flutter/material.dart';

import '../utils/app_colors.dart';

class BrandSplashScreen extends StatefulWidget {
  const BrandSplashScreen({super.key, this.error, this.onRetry});

  final String? error;
  final VoidCallback? onRetry;

  @override
  State<BrandSplashScreen> createState() => _BrandSplashScreenState();
}

class _BrandSplashScreenState extends State<BrandSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breathingController;
  late final Animation<double> _breathing;

  @override
  void initState() {
    super.initState();
    _breathingController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (widget.error == null) _breathingController.repeat(reverse: true);
    _breathing = Tween<double>(begin: 0.985, end: 1.015).animate(
      CurvedAnimation(parent: _breathingController, curve: Curves.easeInOut),
    );
  }

  @override
  void didUpdateWidget(covariant BrandSplashScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.error == null) {
      _breathingController.repeat(reverse: true);
    } else {
      _breathingController.stop();
    }
  }

  @override
  void dispose() {
    _breathingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasError = widget.error != null;

    return Scaffold(
      backgroundColor: AppColors.navy,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF173B78), AppColors.navy, Color(0xFF0A214D)],
          ),
        ),
        child: Stack(
          children: [
            Positioned(top: -150, right: -120, child: _ambientCircle(330)),
            Positioned(bottom: -180, left: -150, child: _ambientCircle(380)),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final logoWidth = (constraints.maxWidth * 0.72)
                      .clamp(0.0, 270.0)
                      .toDouble();
                  return Center(
                    child: SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 32,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              TweenAnimationBuilder<double>(
                                tween: Tween(begin: 0.0, end: 1),
                                duration: const Duration(milliseconds: 700),
                                curve: Curves.easeOutCubic,
                                builder: (context, entranceScale, child) =>
                                    AnimatedBuilder(
                                      animation: _breathing,
                                      child: child,
                                      builder: (context, child) => Opacity(
                                        opacity: entranceScale,
                                        child: Transform.scale(
                                          scale:
                                              (0.92 + 0.08 * entranceScale) *
                                              _breathing.value,
                                          child: child,
                                        ),
                                      ),
                                    ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFB81E),
                                    borderRadius: BorderRadius.circular(22),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.2,
                                        ),
                                        blurRadius: 28,
                                        offset: const Offset(0, 14),
                                      ),
                                    ],
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Image.asset(
                                    'assets/images/nutrimate_logo.png',
                                    width: logoWidth,
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.high,
                                    semanticLabel: 'NutriMate',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 42),
                              if (hasError) ...[
                                const Icon(
                                  Icons.cloud_off_outlined,
                                  color: Colors.white,
                                  size: 30,
                                  semanticLabel: 'Connection error',
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  widget.error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    height: 1.5,
                                  ),
                                ),
                                const SizedBox(height: 20),
                                FilledButton(
                                  onPressed: widget.onRetry,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: AppColors.navy,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 26,
                                      vertical: 13,
                                    ),
                                  ),
                                  child: const Text('Retry connection'),
                                ),
                              ] else ...[
                                const SizedBox(
                                  width: 25,
                                  height: 25,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Color(0xFFFFB81E),
                                    backgroundColor: Color(0x33FFFFFF),
                                    semanticsLabel: 'Loading',
                                  ),
                                ),
                                const SizedBox(height: 18),
                                const Text(
                                  'Preparing your NutriMate experience...',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Color(0xFFDCE7F8),
                                    fontSize: 14,
                                    letterSpacing: 0.15,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ambientCircle(double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white.withValues(alpha: 0.035)),
      gradient: RadialGradient(
        colors: [
          Colors.white.withValues(alpha: 0.045),
          Colors.white.withValues(alpha: 0),
        ],
      ),
    ),
  );
}
