import 'package:flutter/material.dart';

import '../app/theme.dart';

/// Camera-X1 product display for the Home dashboard.
///
/// Blends into [AppColors.background] so the product sits on the page
/// rather than inside a separate preview panel.
class CameraImageCard extends StatelessWidget {
  const CameraImageCard({super.key});

  static const String assetPath = 'assets/images/camera_x1.png';

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 150,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ColoredBox(
          // Same as page scaffold — no competing card fill
          color: AppColors.background,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Product — soft edge fade into page background
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) {
                    return LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: const [
                        Color(0x00000000),
                        Color(0xFF000000),
                        Color(0xFF000000),
                        Color(0x00000000),
                      ],
                      stops: const [0.0, 0.08, 0.92, 1.0],
                    ).createShader(bounds);
                  },
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) {
                      return LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: const [
                          Color(0x00000000),
                          Color(0xFF000000),
                          Color(0xFF000000),
                          Color(0x00000000),
                        ],
                        stops: const [0.0, 0.1, 0.9, 1.0],
                      ).createShader(bounds);
                    },
                    child: Transform.scale(
                      scale: 1.12,
                      child: Image.asset(
                        assetPath,
                        fit: BoxFit.contain,
                        alignment: Alignment.center,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
