import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const loackerRed = Color(0xFFC81020);
const loackerInk = Color(0xFF192134);
const loackerPaper = Color(0xFFFFFCFA);

class LoackerLogo extends StatelessWidget {
  const LoackerLogo({super.key, this.width = 130});

  final double width;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/loacker/logo_white.png',
    width: width,
    fit: BoxFit.contain,
    semanticLabel: 'Loacker',
  );
}

/// Separate artwork layers keep the brand full bleed at any phone aspect ratio.
class LoackerLandscape extends StatelessWidget {
  const LoackerLandscape({super.key, this.fit = BoxFit.cover});
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback:
        (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.white, Colors.white],
          stops: [0, .08, 1],
        ).createShader(bounds),
    child: Image.asset(
      'assets/loacker/mountains.png',
      fit: fit,
      alignment: Alignment.bottomCenter,
      excludeFromSemantics: true,
    ),
  );
}

class LoackerWaves extends StatelessWidget {
  const LoackerWaves({super.key, this.cream = false});

  final bool cream;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _BrandWavesPainter(cream: cream),
    size: Size.infinite,
  );
}

class _BrandWavesPainter extends CustomPainter {
  const _BrandWavesPainter({required this.cream});

  final bool cream;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final back =
        Path()
          ..moveTo(0, h * .48)
          ..cubicTo(w * .27, -h * .1, w * .6, h * .94, w, h * .08)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(back, Paint()..color = const Color(0xFFF9D3A8));
    final front =
        Path()
          ..moveTo(0, cream ? h * .72 : h * .18)
          ..cubicTo(w * .38, h * 1.1, w * .63, h * .97, w, h * .4)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(
      front,
      Paint()..color = cream ? const Color(0xFFF6E1C4) : loackerRed,
    );
    if (!cream) {
      canvas.drawPath(
        Path()
          ..moveTo(0, h * .18)
          ..cubicTo(w * .38, h * 1.1, w * .63, h * .97, w, h * .4),
        Paint()
          ..color = const Color(0xFFFFDEA5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_BrandWavesPainter oldDelegate) =>
      oldDelegate.cream != cream;
}

class LoackerSplash extends StatelessWidget {
  const LoackerSplash({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: const Color(0xFFAC0917),
    ),
    child: Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          colors: [Color(0xFFA90615), Color(0xFFE51A24), Color(0xFFA70513)],
            stops: [0, .46, 1],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final w = bounds.maxWidth;
            final h = bounds.maxHeight;
            final wide = w > h * 1.2;
            final logoWidth = math.min(
              w * (wide ? .36 : .8),
              h * (wide ? 1.1 : .51),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: h * (wide ? .18 : .19),
                  left: wide ? w * .06 : (w - logoWidth) / 2,
                  width: logoWidth,
                  child: LoackerLogo(width: logoWidth),
                ),
                Positioned(
                  top: h * (wide ? .10 : .355),
                  left: wide ? w * .5 : 0,
                  right: 0,
                  height: h * (wide ? .6 : .27),
                  child: const LoackerLandscape(),
                ),
                Positioned(
                  top: h * (wide ? .46 : .515),
                  left: w * (wide ? .52 : .035),
                  right: w * .035,
                  height: h * (wide ? .4 : .225),
                  child: Image.asset(
                    'assets/loacker/wafers.png',
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
                Positioned(
                  top: h * (wide ? .58 : .79),
                  left: 0,
                  right: wide ? w * .5 : 0,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.person_outline, color: Colors.white, size: 24),
                      SizedBox(width: 10),
                      Text(
                        'Promoter App',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: h * .91,
                  left: (w * (wide ? .5 : 1) - 80) / 2,
                  width: 80,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: const LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: Color(0x55FFFFFF),
                      color: Colors.white,
                    ),
                  ),
                ),
                Positioned(
                  bottom: -1,
                  left: 0,
                  right: 0,
                  height: h * .08,
                  child: const LoackerWaves(),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class LoackerLoginLayout extends StatelessWidget {
  const LoackerLoginLayout({super.key, required this.form});
  final Widget form;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final wide =
          bounds.maxWidth > bounds.maxHeight * 1.2 && bounds.maxWidth >= 600;
      final compact = bounds.maxHeight < 620;
      final headerHeight = (bounds.maxHeight * (compact ? .26 : .30)).clamp(
        92.0,
        290.0,
      );
      final horizontalPadding = (bounds.maxWidth * .06).clamp(18.0, 36.0);
      final footerHeight = (bounds.maxHeight * .14).clamp(32.0, 145.0);
      final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Promoter Login',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 21 : 23,
              fontWeight: FontWeight.w700,
              color: loackerInk,
              letterSpacing: -.4,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter your credentials to continue',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Color(0xFF626578)),
          ),
          SizedBox(height: compact ? 16 : 24),
          form,
        ],
      );
      Widget header(double height, {bool side = false}) => SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFA90615), Color(0xFFE51A24)],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                top: height * .10,
                left: 0,
                right: 0,
                child: Center(
                  child: LoackerLogo(
                    width: math.min(
                      side ? 205 : math.min(bounds.maxWidth * .53, height),
                      240,
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: height * .61,
                child: const LoackerLandscape(fit: BoxFit.fill),
              ),
            ],
          ),
        ),
      );
      if (wide) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  header(bounds.maxHeight, side: true),
                  Positioned(
                    bottom: 14,
                    left: 12,
                    right: 12,
                    height: bounds.maxHeight * .32,
                    child: Image.asset(
                      'assets/loacker/wafers.png',
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 6,
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: bounds.maxHeight),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 6,
                      ),
                      child: title,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }
      return SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bounds.maxHeight),
          child: IntrinsicHeight(
            child: Column(
              children: [
                // The white panel overlaps only the artwork, never the form.
                SizedBox(
                  height: headerHeight,
                  child: Stack(
                    children: [
                      Positioned.fill(child: header(headerHeight)),
                      Positioned(
                        bottom: -1,
                        left: 0,
                        right: 0,
                        height: 22,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: loackerPaper,
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(28),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    compact ? 8 : 16,
                    horizontalPadding,
                    0,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 410),
                      child: title,
                    ),
                  ),
                ),
                if (!keyboardOpen) ...[
                  const Spacer(),
                  SizedBox(
                    height: footerHeight,
                    width: double.infinity,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: LoackerWaves(cream: true),
                        ),
                        Positioned(
                          right: bounds.maxWidth * .015,
                          bottom: 0,
                          width: math.min(bounds.maxWidth * .64, 280),
                          height: footerHeight,
                          child: Image.asset(
                            'assets/loacker/wafers.png',
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomRight,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else
                  const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      );
    },
  );
}
